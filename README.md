# Zippto Night Owl — portfolio project

This repository analyzes Zippto's 8-week midnight–4 AM delivery experiment.

## Files
- `report.pdf` — final written report, 12 answers, data quality, unit economics, experiment readout, CFO memo and AI judgment.
- `report.md` — editable Markdown version of the report.
- `answer_queries.sql` — DuckDB query pack for all 12 questions and additional experiment checks.
- `src/analysis.py` — reproducible pandas cleaning and unit-economics pipeline.
- `src/experiment.py` — user-level experiment metrics, confidence intervals, significance, randomisation checks and weekly novelty trend.
- `dashboard.py` — Streamlit dashboard with filters and order drill-down.
- `data/zippto_night_owl_v1.1.zip` — original dataset supplied with the case.
- `CFO_memo.md`, `AI_judgment.md` — standalone versions of the final sections.

## Run locally
```bash
python -m venv .venv
# Windows: .venv\\Scripts\\activate
# macOS/Linux: source .venv/bin/activate
pip install -r requirements.txt
python src/analysis.py
python src/experiment.py
streamlit run dashboard.py
```

The dashboard opens locally. To publish it, push this repository to a **public GitHub repo** and deploy `dashboard.py` using Streamlit Community Cloud. Add the repo URL and deployed dashboard URL to your submission form.

## Definitions
- Night = 00:00–03:59 IST.
- Since launch = 28 Sep 2026 00:00 IST onward.
- Delivered orders only for operational metrics; refunds are negative rows linked to their parent order and are not separate orders.
- Cost-sheet net revenue = 22% × (GMV − discount) + delivery fee.
- Night store cost includes all enabled-store nights in the post-launch window, including zero-order store-nights.

## Reproducibility note
The report uses the source data as provided, de-duplicates by `order_id` (preferring `app` over `legacy_pos` when both exist), converts UTC `Z` timestamps to IST, normalizes city aliases, excludes test orders and aggregates refund rows by parent order ID.
