-- 06_serve_examples.sql : serving-layer counts + examples for the video and report (read-only, rerunnable)
-- Run after 05_serve.sql:
--   docker exec -i de-postgres psql -U postgres -d ai_jobs -f /project/sql/06_serve_examples.sql > query_outputs_serve.txt

\set ON_ERROR_STOP on
\pset pager off
\pset border 2

\echo '================================================================'
\echo ' S1. ROW COUNTS THROUGH THE PIPELINE: raw -> clean -> serve'
\echo '================================================================'
SELECT 'raw.layoffs'                         AS stage_table, 'CSV line'         AS grain, count(*) AS n_rows FROM raw.layoffs
UNION ALL
SELECT 'clean.layoffs',                       'layoff event',    count(*) FROM clean.layoffs
UNION ALL
SELECT 'clean.layoffs_rejected',              'rejected event',  count(*) FROM clean.layoffs_rejected
UNION ALL
SELECT 'clean.layoffs, 2025-2026',            'layoff event',    count(*) FROM clean.layoffs
 WHERE layoff_date BETWEEN DATE '2025-01-01' AND DATE '2026-12-31'
UNION ALL
SELECT 'serve.layoff_companies_2025_26',      'company',         count(*) FROM serve.layoff_companies_2025_26;

\echo ' S2. Every in-window clean record is counted exactly once in serve'
SELECT sum(n_layoff_records)                          AS records_counted_in_serve,
       sum(cardinality(source_row_ids))               AS lineage_row_ids,
       count(*)                                       AS companies,
       count(DISTINCT company_key)                    AS distinct_keys
FROM serve.layoff_companies_2025_26;

\echo '================================================================'
\echo ' S3. GRAIN CHANGE: Amazon = 14 event rows in clean -> 1 row in serve'
\echo '================================================================'
SELECT row_id, company, layoff_date, total_laid_off, location, same_day_reports
FROM clean.layoffs
WHERE company_key = 'amazon' AND layoff_date >= DATE '2025-01-01'
ORDER BY layoff_date;
SELECT company_key, company, stage, stage_group, first_layoff_date, last_layoff_date,
       n_layoff_records, n_layoff_dates, total_laid_off_reported, has_same_day_reports
FROM serve.layoff_companies_2025_26 WHERE company_key = 'amazon';

\echo '================================================================'
\echo ' S4. SPELLING VARIANTS MERGED BY company_key (spellings kept for checking)'
\echo '================================================================'
SELECT company_key, company AS display_name, company_spellings, n_layoff_records, n_layoff_dates,
       has_same_day_reports
FROM serve.layoff_companies_2025_26
WHERE cardinality(company_spellings) > 1
ORDER BY company_key;

\echo '================================================================'
\echo ' S5. QUALITY FLAGS IN THE SERVING TABLE'
\echo '================================================================'
SELECT count(*) FILTER (WHERE stage_changed)                    AS stage_changed,
       count(*) FILTER (WHERE has_same_day_reports)             AS same_day_reports,
       count(*) FILTER (WHERE total_laid_off_reported IS NULL)  AS no_headcount_reported,
       count(*) FILTER (WHERE shut_down)                        AS shut_down,
       count(*) FILTER (WHERE stage IS NULL)                    AS stage_unknown
FROM serve.layoff_companies_2025_26;
\echo ' S5a. The one company whose stage changed: latest value kept, flagged'
SELECT l.company, l.layoff_date, l.stage AS stage_at_event, s.stage AS stage_in_serve, s.stage_changed
FROM clean.layoffs l JOIN serve.layoff_companies_2025_26 s USING (company_key)
WHERE s.stage_changed AND l.layoff_date >= DATE '2025-01-01'
ORDER BY l.layoff_date;

\echo '================================================================'
\echo ' S6. SUMMARY VIEWS (feed the charts in figures/)'
\echo '================================================================'
SELECT * FROM serve.v_layoffs_by_stage_group_2025_26
ORDER BY array_position(ARRAY['Early (Seed-Series B)', 'Growth (Series C+)', 'Public (Post-IPO)',
                              'Acquired / Subsidiary', 'Private Equity', 'Unknown'], stage_group);
SELECT * FROM serve.v_layoffs_by_industry_2025_26
ORDER BY n_companies DESC, industry
LIMIT 10;
