"""Charts of 2025-2026 layoffs by funding stage and industry (Layoffs serving layer).

Reads the summary views built by sql/05_serve.sql from the running de-postgres
container (via `docker exec ... psql --csv`, so no database driver is needed) and
writes PNGs to figures/ for the slides and the report.

Run after sql/05_serve.sql:
    python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
    .venv/bin/python analysis/layoffs_charts.py
"""

import csv
import io
import subprocess
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402

CONTAINER = "de-postgres"
DB = "ai_jobs"
OUT = Path(__file__).resolve().parent.parent / "figures"

# Single-series charts: one hue, text in neutral inks, recessive axes.
BAR = "#257de0"
TEXT = "#191919"
TEXT_2 = "#666666"
GRID = "#e6e6e6"

# Funding stages in maturity order (ordinal), not sorted by size.
STAGE_ORDER = [
    "Early (Seed-Series B)",
    "Growth (Series C+)",
    "Public (Post-IPO)",
    "Acquired / Subsidiary",
    "Private Equity",
    "Unknown",
]
TOP_INDUSTRIES = 10


def query(sql: str) -> list[dict]:
    """Run a query in the Postgres container and return rows as dicts."""
    res = subprocess.run(
        ["docker", "exec", CONTAINER, "psql", "-U", "postgres", "-d", DB,
         "--csv", "-v", "ON_ERROR_STOP=1", "-c", sql],
        check=True, capture_output=True, text=True,
    )
    return list(csv.DictReader(io.StringIO(res.stdout)))


def style(ax, xlabel: str) -> None:
    ax.set_xlabel(xlabel, color=TEXT_2, fontsize=10)
    ax.tick_params(axis="x", colors=TEXT_2, labelsize=9, length=0)
    ax.tick_params(axis="y", colors=TEXT, labelsize=10, length=0)
    ax.grid(axis="x", color=GRID, linewidth=0.8)
    ax.set_axisbelow(True)
    for side in ("top", "right", "left"):
        ax.spines[side].set_visible(False)
    ax.spines["bottom"].set_color(GRID)


def label_bars(ax, bars, texts, xmax: float) -> None:
    """Value at the bar tip, in text ink (never the bar color)."""
    for bar, text in zip(bars, texts):
        ax.text(bar.get_width() + xmax * 0.015, bar.get_y() + bar.get_height() / 2,
                text, va="center", ha="left", fontsize=9.5, color=TEXT)


def footnote(fig, text: str) -> None:
    fig.text(0.01, 0.015, text, fontsize=8, color=TEXT_2, ha="left", va="bottom")


def stage_chart(totals: dict) -> Path:
    rows = {r["stage_group"]: r for r in query(
        "SELECT * FROM serve.v_layoffs_by_stage_group_2025_26")}
    missing = set(rows) - set(STAGE_ORDER)
    if missing:
        raise SystemExit(f"Unexpected stage groups: {missing}")
    labels = [s for s in STAGE_ORDER if s in rows][::-1]  # top-to-bottom order
    companies = [int(rows[s]["n_companies"]) for s in labels]
    people = [int(rows[s]["total_laid_off_reported"] or 0) for s in labels]
    n_co, n_people = totals["companies"], totals["people"]

    pub = rows["Public (Post-IPO)"]
    pub_co = int(pub["n_companies"]) / n_co
    pub_people = int(pub["total_laid_off_reported"]) / n_people

    fig, (ax1, ax2) = plt.subplots(1, 2, figsize=(11, 4.6), sharey=True,
                                   gridspec_kw={"wspace": 0.35})
    b1 = ax1.barh(labels, companies, height=0.55, color=BAR)
    label_bars(ax1, b1, [f"{c} ({c / n_co:.0%})" for c in companies], max(companies))
    ax1.set_xlim(0, max(companies) * 1.3)
    ax1.set_title("Companies with a layoff", loc="left", fontsize=11, color=TEXT)
    style(ax1, "Companies")

    b2 = ax2.barh(labels, [p / 1000 for p in people], height=0.55, color=BAR)
    label_bars(ax2, b2, [f"{p:,} ({p / n_people:.0%})" for p in people], max(people) / 1000)
    ax2.set_xlim(0, max(people) / 1000 * 1.45)
    ax2.set_title("Employees laid off (reported)", loc="left", fontsize=11, color=TEXT)
    style(ax2, "Employees laid off (thousands)")

    fig.suptitle(
        f"Public companies were {pub_co:.0%} of companies with layoffs, "
        f"but {pub_people:.0%} of employees laid off",
        x=0.01, ha="left", fontsize=13, color=TEXT, fontweight="bold")
    fig.text(0.01, 0.905, f"Layoffs dated 2025-01-01 to {totals['last_date']}, "
             f"by funding stage at the latest layoff (n = {n_co} companies)",
             fontsize=10, color=TEXT_2, ha="left")
    footnote(fig, "Source: Layoffs.fyi via Kaggle (swaptr); table serve.layoff_companies_2025_26. "
             f"Employee counts are lower bounds: {totals['no_count']} companies reported no count.")
    fig.subplots_adjust(left=0.17, right=0.97, top=0.78, bottom=0.2)
    path = OUT / "layoffs_by_stage_2025_26.png"
    fig.savefig(path, dpi=200, facecolor="white")
    plt.close(fig)
    return path


def industry_chart(totals: dict) -> Path:
    rows = query("SELECT industry, n_companies FROM serve.v_layoffs_by_industry_2025_26 "
                 "ORDER BY n_companies DESC, industry")
    top = rows[:TOP_INDUSTRIES]
    rest = rows[TOP_INDUSTRIES:]
    n_co = totals["companies"]
    labels = [r["industry"] for r in top]
    counts = [int(r["n_companies"]) for r in top]
    rest_count = sum(int(r["n_companies"]) for r in rest)
    rest_missing = sum(int(r["n_companies"]) for r in rest if r["industry"] == "(missing)")
    labels, counts = labels[::-1], counts[::-1]

    # The remainder is reported in the subtitle, not drawn: one 199-company bar
    # would compress the scale and hide the differences between industries.
    fig, ax = plt.subplots(figsize=(9.5, 5.8))
    bars = ax.barh(labels, counts, height=0.55, color=BAR)
    label_bars(ax, bars, [f"{c} ({c / n_co:.0%})" for c in counts], max(counts))
    ax.set_xlim(0, max(counts) * 1.25)
    style(ax, "Companies with a layoff")

    fig.suptitle(f"Layoffs were spread across industries: none had more than "
                 f"{max(counts) / n_co:.0%} of companies",
                 x=0.01, ha="left", fontsize=13, color=TEXT, fontweight="bold")
    n_industries = sum(1 for r in rows if r["industry"] != "(missing)")
    fig.text(0.01, 0.86, f"Top {TOP_INDUSTRIES} of {n_industries} industries, layoffs dated 2025-01-01 to "
             f"{totals['last_date']} (n = {n_co} companies).\nThe remaining industries account for "
             f"{rest_count - rest_missing} companies ({(rest_count - rest_missing) / n_co:.0%}).",
             fontsize=9.5, color=TEXT_2, ha="left", linespacing=1.4)
    footnote(fig, "Source: Layoffs.fyi via Kaggle (swaptr). \"Other\" is a category in the source data, "
             f"not missing values; {rest_missing} company has no industry.")
    fig.subplots_adjust(left=0.17, right=0.96, top=0.8, bottom=0.14)
    path = OUT / "layoffs_by_industry_2025_26.png"
    fig.savefig(path, dpi=200, facecolor="white")
    plt.close(fig)
    return path


def main() -> None:
    OUT.mkdir(exist_ok=True)
    t = query("SELECT count(*) AS companies, sum(total_laid_off_reported) AS people, "
              "count(*) FILTER (WHERE total_laid_off_reported IS NULL) AS no_count, "
              "max(last_layoff_date) AS last_date FROM serve.layoff_companies_2025_26")[0]
    totals = {"companies": int(t["companies"]), "people": int(t["people"]),
              "no_count": int(t["no_count"]), "last_date": t["last_date"]}
    for path in (stage_chart(totals), industry_chart(totals)):
        print(f"wrote {path}")


if __name__ == "__main__":
    main()
