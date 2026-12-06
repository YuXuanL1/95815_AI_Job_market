-- 05_serve.sql : SERVING layer for the Layoffs dataset (rerunnable, all-or-nothing)
-- Input : clean.layoffs (one row per layoff event)
-- Output: serve.layoff_companies_2025_26        one row per company with a layoff in 2025-2026
--         serve.v_layoffs_by_stage_group_2025_26 company/event counts per funding-stage group
--         serve.v_layoffs_by_industry_2025_26    company/event counts per industry
-- Purpose: Question 3 asks about COMPANIES, but clean.layoffs has one row per EVENT, so
--          joining it directly to job postings would repeat a company once per layoff.
--          This table is the company-level side of the Hacker News join (on company_key).
-- Window : layoff_date 2025-01-01 .. 2026-12-31 (the data ends 2026-11-11).
-- Checks (fail loudly): every in-window clean row is counted exactly once, and
--          there is exactly one row per company_key.
-- Run: docker exec -i de-postgres psql -U postgres -d ai_jobs -f /project/sql/05_serve.sql

\set ON_ERROR_STOP on
BEGIN;

CREATE SCHEMA IF NOT EXISTS serve;

DROP VIEW  IF EXISTS serve.v_layoffs_by_stage_group_2025_26;
DROP VIEW  IF EXISTS serve.v_layoffs_by_industry_2025_26;
DROP TABLE IF EXISTS serve.layoff_companies_2025_26;

-- ---------------------------------------------------------------------------
-- One row per company_key.
-- company_key = lower-case alphanumerics of the name (built in 03_clean.sql), so
-- spelling variants of one company merge (TikTok/Tiktok, The Gist/theGist).
-- Known collision &Open/Open (both 'open') falls outside the window, so it does not
-- affect this table.
--
-- has_same_day_reports is set at company_key level, so it also catches two spellings
-- reported on one day (The Gist / theGist), which clean.same_day_reports does not.
--
-- Attributes that can change between events take the value from the MOST RECENT
-- event that has one (ties: lowest row_id, i.e. first in the source file). In the
-- window only Electronic Arts changes stage (Post-IPO -> Acquired); stage_changed
-- flags such cases.
-- ---------------------------------------------------------------------------
CREATE TABLE serve.layoff_companies_2025_26 (
    company_key              text    PRIMARY KEY,  -- join key for the Hacker News postings
    company                  text    NOT NULL,     -- display name (most frequent spelling; tie: latest)
    company_spellings        text[]  NOT NULL,     -- every spelling seen, for match checking
    industry                 text,                 -- latest non-NULL
    stage                    text,                 -- latest non-NULL; NULL = unknown
    stage_group              text    NOT NULL,     -- coarser stage, for small samples (see below)
    stage_changed            boolean NOT NULL,     -- stage differs between this company's events
    country                  text,                 -- latest non-NULL (HQ country)
    first_layoff_date        date    NOT NULL,
    last_layoff_date         date    NOT NULL,     -- compare HN posting dates against this
    n_layoff_records         integer NOT NULL,     -- clean rows in the window
    n_layoff_dates           integer NOT NULL,     -- distinct layoff dates in the window
    total_laid_off_reported  integer,              -- sum of reported counts; NULL if none reported
    n_records_without_count  integer NOT NULL,     -- records with no total_laid_off (sum is a lower bound)
    max_percentage_laid_off  numeric(5,4),
    shut_down                boolean NOT NULL,     -- any event with percentage_laid_off = 1
    has_same_day_reports     boolean NOT NULL,     -- >1 record on one date (any spelling): sum may overcount
    source_row_ids           bigint[] NOT NULL,    -- lineage to clean.layoffs / raw.layoffs row_id
    CONSTRAINT chk_dates  CHECK (first_layoff_date <= last_layoff_date),
    CONSTRAINT chk_counts CHECK (n_layoff_dates BETWEEN 1 AND n_layoff_records)
);

WITH win AS (
    SELECT * FROM clean.layoffs
    WHERE layoff_date BETWEEN DATE '2025-01-01' AND DATE '2026-12-31'
),
spelling AS (   -- most frequent spelling per company_key; tie -> most recent
    SELECT DISTINCT ON (company_key) company_key, company AS display_name
    FROM win
    GROUP BY company_key, company
    ORDER BY company_key, count(*) DESC, max(layoff_date) DESC, company
)
INSERT INTO serve.layoff_companies_2025_26
SELECT
    w.company_key,
    min(s.display_name),
    array_agg(DISTINCT company),
    (array_agg(industry ORDER BY layoff_date DESC, row_id) FILTER (WHERE industry IS NOT NULL))[1],
    (array_agg(stage    ORDER BY layoff_date DESC, row_id) FILTER (WHERE stage    IS NOT NULL))[1],
    'placeholder',                                   -- filled in below from the chosen stage
    count(DISTINCT stage) > 1,
    (array_agg(country  ORDER BY layoff_date DESC, row_id) FILTER (WHERE country  IS NOT NULL))[1],
    min(layoff_date),
    max(layoff_date),
    count(*),
    count(DISTINCT layoff_date),
    sum(total_laid_off),
    count(*) FILTER (WHERE total_laid_off IS NULL),
    max(percentage_laid_off),
    coalesce(bool_or(percentage_laid_off = 1), false),
    count(*) > count(DISTINCT layoff_date),
    array_agg(row_id ORDER BY row_id)
FROM win w
JOIN spelling s USING (company_key)
GROUP BY w.company_key;

-- Stage groups: individual stages are too small to compare (e.g. Series H has 1
-- company), so they are grouped by company maturity. The original stage is kept.
UPDATE serve.layoff_companies_2025_26
SET stage_group = CASE
        WHEN stage IS NULL                                  THEN 'Unknown'
        WHEN stage IN ('Seed', 'Series A', 'Series B')      THEN 'Early (Seed-Series B)'
        WHEN stage ~ '^Series [C-Z]$'                       THEN 'Growth (Series C+)'
        WHEN stage = 'Post-IPO'                             THEN 'Public (Post-IPO)'
        WHEN stage IN ('Acquired', 'Subsidiary')            THEN 'Acquired / Subsidiary'
        WHEN stage = 'Private Equity'                       THEN 'Private Equity'
        ELSE 'Other'
    END;

-- ---------------------------------------------------------------------------
-- Checks: fail and roll back if the company table does not reconcile with clean.
-- ---------------------------------------------------------------------------
DO $$
DECLARE n_clean bigint; n_keys bigint; n_rows bigint; n_counted bigint; n_ids bigint; n_other bigint;
BEGIN
    SELECT count(*), count(DISTINCT company_key) INTO n_clean, n_keys
    FROM clean.layoffs WHERE layoff_date BETWEEN DATE '2025-01-01' AND DATE '2026-12-31';
    SELECT count(*), sum(n_layoff_records), sum(cardinality(source_row_ids)),
           count(*) FILTER (WHERE stage_group = 'Other')
      INTO n_rows, n_counted, n_ids, n_other
    FROM serve.layoff_companies_2025_26;

    IF n_rows <> n_keys THEN
        RAISE EXCEPTION 'Expected % companies, built %', n_keys, n_rows;
    END IF;
    IF n_counted <> n_clean OR n_ids <> n_clean THEN
        RAISE EXCEPTION 'Records not reconciled: clean % vs counted % / lineage ids %', n_clean, n_counted, n_ids;
    END IF;
    IF n_other <> 0 THEN
        RAISE EXCEPTION '% companies have a stage not covered by stage_group; extend the CASE', n_other;
    END IF;
    RAISE NOTICE 'Serving table: % companies from % clean layoff records (2025-2026)', n_rows, n_clean;
END $$;

CREATE INDEX layoff_companies_last_date_idx ON serve.layoff_companies_2025_26 (last_layoff_date);

-- ---------------------------------------------------------------------------
-- Summary views for charts and for the industry / stage comparison in Q3.
-- n_* columns are shown so small groups are visible.
-- ---------------------------------------------------------------------------
CREATE VIEW serve.v_layoffs_by_stage_group_2025_26 AS
SELECT stage_group,
       count(*)                       AS n_companies,
       sum(n_layoff_records)          AS n_layoff_records,
       sum(total_laid_off_reported)   AS total_laid_off_reported,
       count(*) FILTER (WHERE total_laid_off_reported IS NULL) AS n_companies_without_count,
       count(*) FILTER (WHERE shut_down)                       AS n_shut_down
FROM serve.layoff_companies_2025_26
GROUP BY stage_group;

CREATE VIEW serve.v_layoffs_by_industry_2025_26 AS
SELECT coalesce(industry, '(missing)') AS industry,
       count(*)                       AS n_companies,
       sum(n_layoff_records)          AS n_layoff_records,
       sum(total_laid_off_reported)   AS total_laid_off_reported,
       count(*) FILTER (WHERE total_laid_off_reported IS NULL) AS n_companies_without_count,
       count(*) FILTER (WHERE shut_down)                       AS n_shut_down
FROM serve.layoff_companies_2025_26
GROUP BY 1;

COMMIT;
