# AI Job Market — 95-815 Data Engineering Project (Team 2)

**Problem statement:** we help AI job seekers understand which skills, pay levels and employers define today's AI job market, including how layoff activity relates to current AI hiring.

| Dataset | Source | Storage |
|---|---|---|
| Layoffs Dataset | Kaggle (swaptr), from Layoffs.fyi, CSV | PostgreSQL |

This repository contains the **Layoffs** pipeline (raw → clean → serve). The other two pipelines live in
[95815_AI_Job_Market_Salaries](https://github.com/tina1899/95815_AI_Job_Market_Salaries) and
[95815_AI_Job_market_HackerNews](https://github.com/nivider777/95815_AI_Job_market_HackerNews).

**Handover for the Question 3 join:** join Hacker News postings to `serve.layoff_companies_2025_26`
on `company_key` and compare posting dates with `last_layoff_date`. The event-level table
`clean.layoffs` repeats a company once per layoff, and its date column is `layoff_date`.

## Repository layout

```
sql/01_raw.sql                  create raw/clean schemas, load layoffs.csv into raw.layoffs (all TEXT)
sql/02_profile.sql              data-quality profile of raw.layoffs (read-only)
sql/03_clean.sql                build clean.layoffs + clean.layoffs_rejected (one transaction)
sql/04_verify_and_examples.sql  final counts + before/after examples
sql/05_serve.sql                build serve.layoff_companies_2025_26 (one row per company with a
                                2025-2026 layoff) + stage-group / industry summary views
sql/06_serve_examples.sql       serving-layer counts + examples (read-only) -> query_outputs_serve.txt
analysis/layoffs_charts.py      charts from the serving views -> figures/*.png
figures/                        layoffs_by_stage_2025_26.png, layoffs_by_industry_2025_26.png
quality_log.md                  every quality issue and how it was handled
query_outputs.txt               output of 04_verify_and_examples.sql
query_outputs_serve.txt         output of 06_serve_examples.sql
pdf_section.md                  final report section (Layoffs), updated for Milestone 3
video_notes.md                  final walkthrough video script for the Layoffs segment (scenes + commands)
```

## Get the data

The raw CSV is **not** in this repository (see `.gitignore`). Download `layoffs.csv` from
https://www.kaggle.com/datasets/swaptr/layoffs-2022 and put it in the repository root.
The pipeline expects 4,675 data rows; `01_raw.sql` stops with an error if the count differs.
A newer download will have a different row count, so update the check in `01_raw.sql` if you use one.

## Run

Requires Docker. Choose a password in your own shell, so it is never stored in a file:

```bash
export PGPASSWORD='choose-a-password'
docker run -d --name de-postgres -e POSTGRES_PASSWORD="$PGPASSWORD" -e POSTGRES_DB=ai_jobs \
  -p 127.0.0.1:5432:5432 -v de_pgdata:/var/lib/postgresql/data -v "$PWD":/project:ro postgres:16
```

Run the scripts in order (each can be rerun):

```bash
for f in 01_raw 02_profile 03_clean 04_verify_and_examples 05_serve 06_serve_examples; do
  docker exec -i de-postgres psql -U postgres -d ai_jobs -f /project/sql/$f.sql
done
```

Then draw the charts (reads the serving views from the same container):

```bash
python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
.venv/bin/python analysis/layoffs_charts.py
```

Expected result: raw 4,675 = clean 4,673 + rejected 2; serving table 569 companies from 740 clean
records dated 2025-2026. Both checks raise an error and roll back if they fail.

## Secrets

Never commit passwords or API keys. Keep them in environment variables or a local `.env` file; `.env` is git-ignored.
