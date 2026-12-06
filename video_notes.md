# Final walkthrough video — Layoffs segment (script for James)

**Length:** about 3.5 minutes (~520 words of narration at a normal pace).
**Covers:** the Layoffs data at every stage (raw → clean → serve), its quality issues, the scripts running, and the findings. It ends where your HN–Layoffs join segment starts.
**Rubric:** C1 (data at each stage: structure, samples, quality issues) and C2 (working system: tables, query results, scripts running).

Each scene lists **what to show** and the **narration**. Narration in quotes is meant to be read as written; adjust the wording freely.

---

## Before recording (one-time setup, ~5 minutes)

1. Clone the repository and put the data in its root folder:
   ```bash
   git clone https://github.com/YuXuanL1/95815_AI_Job_market.git
   cd 95815_AI_Job_market
   ```
   Download `layoffs.csv` from https://www.kaggle.com/datasets/swaptr/layoffs-2022 into this folder.
   The scripts expect the **4,675-row snapshot** (retrieved 2026-11-22); ask Yu-Hsuan for that file if Kaggle now serves a newer one, otherwise `01_raw.sql` stops with a row-count error.
2. Start PostgreSQL (needs Docker; choose any password in your own shell):
   ```bash
   export PGPASSWORD='choose-a-password'
   docker run -d --name de-postgres -e POSTGRES_PASSWORD="$PGPASSWORD" -e POSTGRES_DB=ai_jobs \
     -p 127.0.0.1:5432:5432 -v de_pgdata:/var/lib/postgresql/data -v "$PWD":/project:ro postgres:16
   ```
3. Do a dry run of all scripts once, so the recording only shows the clean output:
   ```bash
   for f in 01_raw 03_clean 05_serve; do
     docker exec -i de-postgres psql -U postgres -d ai_jobs -f /project/sql/$f.sql
   done
   ```
4. **Record this segment before you create your join views.** `01_raw` and `03_clean` drop and rebuild their tables; if a join view already depends on `clean.layoffs` or `serve.layoff_companies_2025_26`, the rebuild fails. Alternatively, rebuild your join views after recording.
5. Open in your editor: `layoffs.csv`, `sql/01_raw.sql`, `sql/03_clean.sql`, `sql/05_serve.sql`, `quality_log.md`, `query_outputs.txt`, `query_outputs_serve.txt`.

Commands in the scenes below are run from the repository folder. Use a large terminal font.

---

## Scene 1 — Source (≈15 s)

**Show:** the Kaggle page (https://www.kaggle.com/datasets/swaptr/layoffs-2022), then https://layoffs.fyi.

> "Our second dataset is the Layoffs dataset from Kaggle, compiled from Layoffs.fyi, which tracks layoffs reported by outlets like Bloomberg and TechCrunch. It gives us the layoff side of our third question: which companies laid people off in 2025 and 2026, and their industry and funding stage."

## Scene 2 — Raw data and ingestion (≈40 s)

**Show:** `layoffs.csv` in the editor — header and first rows (Qualcomm, Innoviz). Point at `1500.0`, `11/11/2026` and the empty `percentage_laid_off`.

> "The raw file has 4,675 layoff events and 11 columns. Notice the counts are stored as decimals like 1500.0, dates are month/day/year text, and many fields are empty."

**Show:** `sql/01_raw.sql` — the `CREATE TABLE` with every column `text`, then the `COPY` command and the row-count check. Then run it:
```bash
docker exec -i de-postgres psql -U postgres -d ai_jobs -f /project/sql/01_raw.sql
```
Point at the line `NOTICE: raw.layoffs loaded: 4675 rows (matches CSV)`.

> "We load the file into PostgreSQL with every column stored as text and no constraints, so no source record can be rejected or changed on load. The file is mounted read-only, and the script fails if the loaded row count doesn't match the CSV — here it matches: 4,675 rows."

## Scene 3 — Quality issues (≈40 s)

**Show:** `quality_log.md`, scroll the table slowly (43 entries).

> "We profiled every column and logged 43 issues, each with how many rows it affects and what we did about it."

**Show:** `query_outputs.txt`, sections **V3**, **E2**, **E7** and **E10** (search for the labels).

> "The biggest problem is missing size data: about 35 percent of rows have no headcount, and we kept those as missing rather than guessing. Percentages carry floating-point artifacts like 0.35000000000000003. Thirty-one rows have a location that contradicts their country, and 23 companies appear under more than one spelling, like TikTok and Tiktok."

## Scene 4 — Clean layer (≈40 s)

**Show:** run the clean script:
```bash
docker exec -i de-postgres psql -U postgres -d ai_jobs -f /project/sql/03_clean.sql
```
Point at `NOTICE: Reconciled: raw 4675 = clean 4673 + rejected 2`.

> "The clean script runs as one transaction. It converts the text into dates, integers and decimals, turns the placeholder 'Unknown' into a real missing value, and removes two events that were entered twice. Every raw row ends up either in the clean table or in a rejected table with its reason, and the script checks that they add back up to 4,675."

**Show:** the table definition:
```bash
docker exec de-postgres psql -U postgres -d ai_jobs -c '\d clean.layoffs'
```

> "The clean table has proper types, a primary key and check constraints. Conflicts we can't resolve, like the location–country mismatches, are flagged instead of being 'fixed'."

## Scene 5 — Serving layer (≈60 s)

**Show:** run the serve script:
```bash
docker exec -i de-postgres psql -U postgres -d ai_jobs -f /project/sql/05_serve.sql
```
Point at `NOTICE: Serving table: 569 companies from 740 clean layoff records (2025-2026)`.

> "The clean table has one row per layoff event, but our question is about companies. If we joined events directly to job postings, a company like Amazon would be counted fourteen times. So the serving step builds one row per company for layoffs in 2025 and 2026."

**Show:** `query_outputs_serve.txt`, section **S3** (Amazon: 14 rows, then 1 row).

> "Here are Amazon's 14 layoff events in the clean table, and the single Amazon row in the serving table: its first and last layoff date, funding stage, number of events, and total reported headcount. The last layoff date is what the join with Hacker News uses, to check whether a company posted jobs after it laid people off."

**Show:** sections **S1**, **S4** and **S5**.

> "The counts reconcile through the whole pipeline: 4,675 raw rows, 4,673 clean, 740 in our window, 569 companies — and the script fails if any in-window record is lost or counted twice. Spelling variants merge on a normalized company key, and we keep every spelling so matches can be checked. Building this table also exposed a new issue: two spellings of 'The Gist' reported on the same day, so we flag possible double counts at the company level."

## Scene 6 — Findings (≈30 s)

**Show:** run the chart script, then open the two images in `figures/`:
```bash
python3 -m venv .venv && .venv/bin/pip install -q -r requirements.txt
.venv/bin/python analysis/layoffs_charts.py
open figures/layoffs_by_stage_2025_26.png figures/layoffs_by_industry_2025_26.png
```
(On Windows, open the PNGs from the file explorer instead of `open`.)

> "The charts read straight from the serving views. Public companies are 29 percent of the companies with layoffs, but 82 percent of the employees laid off. Early-stage companies lay off few people, but about half of them shut down entirely. And layoffs are spread across industries — no industry has more than 11 percent of companies. Next, we join this company table with the Hacker News job postings."

*(Your join segment continues from here.)*

---

## Key numbers (all from executed queries; for checking the narration)

| Metric | Value | Where |
|---|---|---|
| Raw rows / columns | 4,675 / 11 | S1, `01_raw` NOTICE |
| Clean / rejected | 4,673 / 2 | S1, `03_clean` NOTICE |
| 2025–2026 records / companies | 740 / 569 | S1, S2, `05_serve` NOTICE |
| `total_laid_off` missing | 1,627 (34.8%) | V3 |
| Location–country conflicts (flagged) | 31 | E7 |
| Company spelling-variant groups | 23 (2 in the 2025–26 window) | E10, S4 |
| Amazon events → serving rows | 14 → 1 | S3 |
| Companies with possible same-day double counts | 5 | S5 |
| Companies with no headcount in the window | 192 | S5 |
| Public (Post-IPO): share of companies / of employees laid off | 29% / 82% | S6 |
| Early stage: companies / shut down | 105 / 52 | S6 |
| Largest industry share (Finance) | 11% (63 companies) | S6 |
