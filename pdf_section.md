# Dataset 2: Layoffs Dataset (Layoffs.fyi via Kaggle)

### Source
- **Provider:** Kaggle dataset by user *swaptr*, built from Layoffs.fyi (maintained by Roger Lee). Layoffs.fyi compiles tech-layoff reports from outlets such as Bloomberg, TechCrunch and The New York Times.
- **URL:** https://www.kaggle.com/datasets/swaptr/layoffs-2022 ; original source https://layoffs.fyi
- **License:** [Database: Open Database, Contents: © Original Authors](https://opendatacommons.org/licenses/odbl/1-0/)
- **Retrieved:** 2026-11-22, as one CSV file, `layoffs.csv` (0.8 MB). This snapshot is used for all results; Layoffs.fyi keeps adding records, so a newer download will have more rows.

### Size and Structure
- **4,675 records** (one row per reported layoff event) × **11 columns**: `company`, `location` (headquarters city; non-U.S. cities carry the suffix ", Non-U.S."), `total_laid_off`, `date`, `percentage_laid_off` (share of the workforce, 0–1), `industry` (30 categories), `source` (news URL), `stage` (funding stage, e.g. Seed, Series B, Post-IPO), `funds_raised` (USD millions), `country` (67 values), `date_added`.
- All 4,675 rows parse into exactly 11 fields. Layoff dates run from 2020-03-11 to 2026-11-11.

### Relevance to Our Questions
This dataset supplies the layoff side of **Question 3**: among companies that announced layoffs between 2025 and 2026, which are still advertising AI-related roles, and how does this differ by industry and funding stage?
- It identifies the companies: **740 layoff events from 569 companies** dated 2025-01-01 to 2026-11-11.
- It supplies each company's `industry` and `stage`, the two grouping variables in Question 3.
- It is joined to the Hacker News postings on a normalized company name (`company_key`), using the company-level serving table described below.

### Pipeline: raw → clean → serve
All steps are numbered SQL scripts that can be rerun (`01_raw` → `05_serve`) in PostgreSQL 16. Each critical check raises an error and rolls back its transaction, so a failed step never leaves partial tables.

| Stage | Table | Grain | Rows |
|---|---|---|---|
| Raw | `raw.layoffs` | one row per CSV line, every column `TEXT` | 4,675 |
| Clean | `clean.layoffs` (+ `clean.layoffs_rejected`) | one row per layoff event, typed | 4,673 (+ 2) |
| Serve | `serve.layoff_companies_2025_26` | one row per company with a 2025–2026 layoff | 569 |

- **Raw:** `layoffs.csv` is loaded with a server-side `COPY` from a read-only mount, so the source file cannot be changed. The table has no keys, checks or NOT NULL constraints, so no source record can be rejected or altered on load; we add only a surrogate `row_id` (file order) and an `ingested_at` timestamp. The script fails if the loaded row count differs from the CSV.
- **Clean:** types, constraints and de-duplication (see *Cleaning* below). `clean.layoffs` has a primary key, NOT NULL on `company` and `layoff_date`, and CHECK constraints (share between 0 and 1, count > 0). Every excluded record is kept in `clean.layoffs_rejected` with its reason. Check: raw = clean + rejected.
- **Serve (new in M3):** `clean.layoffs` has one row per *event*, but Question 3 asks about *companies*. Joining events directly to job postings would repeat a company once per layoff (Amazon has 14 records in the window) and inflate the counts. The serving table therefore aggregates the window to one row per `company_key`:
  - `last_layoff_date`, so the join can test whether a posting came *after* the company's last layoff;
  - `industry`, `stage` and `country`, taken from the most recent event that has a value. Only one company changes stage within the window (Electronic Arts, Post-IPO → Acquired); `stage_changed` flags it;
  - `stage_group`: the 15 funding stages grouped into 6 by company maturity (Early: Seed–Series B; Growth: Series C+; Public: Post-IPO; Acquired/Subsidiary; Private Equity; Unknown). Individual stages are too small to compare (Series H has one company); the original `stage` is kept;
  - layoff measures and quality flags: number of events, total reported laid off, records without a count, `shut_down` (any event with 100% laid off), `has_same_day_reports`;
  - `company_spellings` (every spelling merged into the key) and `source_row_ids` (lineage back to the raw rows), so each match can be checked by hand.
  - Checks: exactly one row per `company_key` (569), and every one of the 740 in-window clean records is counted exactly once.
  - Two summary views, by stage group and by industry, feed the charts.

### Storage and Justification
- **PostgreSQL:** the data is tabular with a fixed, known schema, so relational storage fits. Type conversion, validation, de-duplication and aggregation all run in SQL inside the database, and the serving table can be joined directly with the flattened Hacker News tables in the same database.
- **Separate schemas** (`raw`, `clean`, `serve`) keep untouched source data, cleaned event data and analysis-ready company data apart, so every serving row can be traced back to its raw rows.

### Data Quality
We profiled every column (full log: `quality_log.md`, 43 entries with counts and handling). The most important issues:
- **Missing size information:** `total_laid_off` is missing in 1,627 rows (34.8%) and `percentage_laid_off` in 1,758 (37.6%); 763 rows have neither. In the 2025–2026 window, **192 of 569 companies** never reported a headcount.
- **Placeholders:** `stage` = "Unknown" in 782 rows (plus 8 blank); `industry` = "Other" in 320 rows.
- **Text-encoded types:** dates are `M/D/YYYY` text; counts are float text (`1500.0`); 38 percentages carry floating-point artifacts (`0.35000000000000003`).
- **Inconsistent values:** `UAE` vs `United Arab Emirates`; 31 rows whose location contradicts their country (e.g. "Tel Aviv, Non-U.S." with country United States); stray spaces in 16 company names and 3 sources; 23 companies under more than one spelling (`HubSpot`/`Hubspot`, `TikTok`/`Tiktok`).
- **Duplicates:** no exact duplicates; 2 events entered twice from different articles (Beyond Meat, Cazoo); 21 company–date groups (44 rows) are near duplicates — either separate cuts at different sites or conflicting reports of one event.
- **Found at the serving stage:** two spellings of one company reported on the same day (`The Gist` / `theGist`), which the clean-stage flag missed because it compared names, not keys. The serving flag now works on `company_key` and marks 5 companies whose summed headcount may double-count.
- **No date problems:** no dates failed to parse and none are in the future; 36 records have a `date_added` earlier than the layoff date (kept and documented).

### Cleaning
All cleaning runs in SQL (`03_clean.sql`) as a single transaction:
- **Types:** parsed text into `DATE`, `INTEGER`, `NUMERIC(5,4)` and `NUMERIC(12,1)` with a strict date parser that rejects impossible dates (e.g. 2/30/2023); rounded percentages to 4 decimals.
- **Placeholders and text:** converted stage "Unknown" to NULL; trimmed text; standardized `UAE`; split `location` into `location_city` and a "Non-U.S." flag.
- **Duplicates:** removed the 2 repeated events, keeping the first row in file order; the copy goes to the rejected table with `duplicate_of_row_id`.
- **Flags instead of guesses:** location–country conflicts and same-day multiple reports are flagged, not "fixed", because the correct value cannot be determined.
- **No imputation:** missing values stay NULL; NULL counts match between raw and clean for every column.
- **Matching key:** `company_key` = lower-case letters and digits of the name, so spelling variants merge (`TikTok`/`Tiktok`). The one known collision (`&Open`/`Open`) falls outside the 2025–2026 window.

**Row counts:** raw 4,675 → clean 4,673 + rejected 2 → serve 569 companies from 740 in-window records. All 740 in-window records passed cleaning; none were rejected.

### Findings from the Layoffs Data (2025–2026)
- **Large public companies drive the headcount.** Post-IPO companies are 29% of companies with layoffs (164 of 569) but account for **82% of reported employees laid off** (217,848 of 266,777). *(Figure: `layoffs_by_stage_2025_26.png`)*
- **Small companies more often close entirely.** Early-stage companies (Seed–Series B) are 18% of companies (105) but only 2% of reported headcount (5,716); 52 of them laid off 100% of staff, 62% of the 84 shutdowns in the window.
- **Layoffs are spread across industries.** No industry holds more than 11% of companies: Finance 63, Consumer 59, Other 48, Security 34. The AI industry itself has 23 companies with layoffs (4%). *(Figure: `layoffs_by_industry_2025_26.png`)*
- **Repeat layoffs are common among large firms.** 94 companies had more than one layoff record in the window; Amazon has the most (14 records on 13 dates).

**What this means for Question 3:** layoffs in 2025–2026 are concentrated, by headcount, in a few large public companies — the same companies most likely to keep hiring and posting jobs — while early-stage layoffs are often closures that cannot be followed by new hiring. The join with Hacker News postings therefore has to be read by stage group, not as one overall rate.

### Limitations
- **Location:** `location` is the company's headquarters, not where employees were laid off.
- **Counts are lower bounds:** about a third of events have no headcount, and some report only a percentage or a shutdown. Headcount shares above use reported counts only.
- **No reason field:** we cannot separate AI-driven restructuring from other causes.
- **Coverage:** skewed toward tech companies and English-language media; 2,941 of the 4,675 rows are U.S. companies.
- **Unverified sources:** source URLs were not checked; at least one points to an unrelated article.
- **`funds_raised`** is in USD millions (consistent across known private companies, e.g. Stripe 2,300 = $2.3B), but for public companies it mixes pre-IPO funding (Amazon 108) and later totals (Amazon 8,100), so we do not use it in the analysis.
- **Name-based matching:** `company_key` merges spelling variants but not legal-name or suffix variants (`Ada` vs `Ada Health`, `Meta` vs `Meta Platforms, Inc.`); those are resolved in the Hacker News join.

### Changes since Milestone 2
- Added the **serving stage** (`05_serve.sql`): company-level table, stage groups and summary views.
- Moved the same-day duplicate flag to the company key, which found one more likely double report (The Gist).
- Confirmed the `funds_raised` unit and documented why it is not used.
- Added the charts (`analysis/layoffs_charts.py`) and updated the README (run order, Hacker News instead of the dropped Adzuna source).

**Code:** https://github.com/YuXuanL1/95815_AI_Job_market
