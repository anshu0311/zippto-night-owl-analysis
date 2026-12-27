# Zippto Night Owl — Data Analyst Case Study

**Analysis window:** 28 Sep–22 Nov 2026 (8 weeks since launch)  
**Timezone:** IST  
**Population:** cleaned, delivered orders unless the metric explicitly uses assigned users.

## Executive decision

**Do not scale midnight–4 AM delivery in its current cost structure, and do not make free delivery the default.** The night service is materially contribution-negative after allocating all night-enabled store costs, including store-nights with zero orders. The free-delivery experiment increases night-order frequency, but it does not improve overall customer conversion or AOV, and it further reduces contribution margin.

A narrower follow-up is justified: test denser operating windows / fewer enabled stores, minimum basket thresholds, and targeted incentives rather than a blanket fee waiver. Reassess only after store-night utilization and per-order economics improve.

## 1. Answers to the 12 business questions

| # | Answer | Query used |
|---|---|---|
| 1 | **316,981 delivered orders** after cleaning, all 16 weeks. | `SELECT COUNT(*) FROM delivered_orders;` |
| 2 | Net GMV since launch: **Bengaluru ₹9,534,485.35**; **Mumbai ₹8,651,365.70**; **Hyderabad ₹5,109,788.25**; **Gurugram ₹5,062,052.38**. | `SELECT city, SUM(gmv + refund_gmv) AS net_gmv FROM since_launch GROUP BY city ORDER BY net_gmv DESC;` |
| 3 | Night orders are **16.91%** of delivered orders since launch (**8,769 / 51,866**). | `SELECT 100.0 * COUNT(*) FILTER (WHERE hour_ist BETWEEN 0 AND 3) / COUNT(*) FROM since_launch;` |
| 4 | Average GMV/order: **night ₹474.36**; **day ₹575.10**. | `SELECT hour_band, AVG(gmv) FROM since_launch GROUP BY hour_band;` |
| 5 | On-time: **night 79.67%**; **day 67.00%**. | `SELECT hour_band, AVG(CASE WHEN delivered_minutes <= promised_minutes THEN 1.0 ELSE 0 END) FROM since_launch GROUP BY hour_band;` |
| 6 | Contribution margin/order: **night –₹186.33**; **day +₹97.09**. Night store costs allocated across all 16 night-enabled stores × 56 nights, including zero-order store-nights. | See Q6 query in `answer_queries.sql`; net revenue = 22% × (GMV − discount) + delivery fee. |
| 7 | **Hyderabad** has the most negative night contribution margin: **–₹281.42/order**. | See the complete Q7 city-cost CTE in `answer_queries.sql`. |
| 8 | Night repeat rate: **39.27%** of night-ordering customers placed 2+ night orders (**2,237 / 5,697**). | `SELECT AVG(CASE WHEN night_orders >= 2 THEN 1.0 ELSE 0 END) FROM (SELECT customer_id, COUNT(*) AS night_orders FROM night_orders GROUP BY customer_id);` |
| 9 | Refunded GMV / GMV: **night 2.61%**; **day 1.93%**. | `SELECT hour_band, -SUM(refund_gmv) / SUM(gmv) FROM since_launch GROUP BY hour_band;` |
| 10 | **3,702 duplicate order rows removed** (one canonical row retained per `order_id`). | `SELECT COUNT(*) - COUNT(DISTINCT order_id) FROM raw_orders;` |
| 11 | **102,224 raw rows** had UTC-stamped timestamps (`Z` suffix); converted to IST by adding 5h 30m. | `SELECT COUNT(*) FROM raw_orders WHERE ends_with(created_at, 'Z');` |
| 12 | Night orders per assigned user: **free delivery 0.2222**; **control 0.1952**; **+13.81% lift**. | See the complete Q12 assigned-user CTE and treatment-lift calculation in `answer_queries.sql`. |

## 2. Data quality and cleaning (M1)

| Issue | Before | Fix | After / impact |
|---|---:|---|---:|
| Raw order rows | 340,249 | Source priority: retain `app` row when duplicate order IDs exist; otherwise retain first row. | 336,547 unique order IDs; **3,702 rows removed** |
| Test orders | 917 raw; 900 after de-duplication | Remove `is_test = TRUE`. | 335,647 non-test rows |
| City spellings | 102,359 raw rows used non-canonical spellings / whitespace | Trim and map aliases to Bengaluru, Mumbai, Gurugram, Hyderabad. | 4 canonical cities; 101,201 affected rows after de-duplication |
| Mixed timestamps | 102,224 raw `Z`-stamped UTC rows; 238,025 naive IST rows | Parse `Z` values as UTC and add 05:30; treat naive values as IST. | All timestamps represented in IST before hour-band logic |
| Refund rows | 10,128 raw; 10,005 after de-duplication | Keep negative `REFUNDED` rows separate; strip `-R` and aggregate against parent order. | 10,005 refund rows linked to parent delivered orders; do not count as orders |
| Non-delivered statuses | 8,793 cancelled raw; 8,661 after de-duplication and test removal | Exclude cancelled and refund rows from delivered-order denominator. | 316,981 delivered orders |
| Delivered orders | 321,328 raw status rows | De-duplicate and remove tests. | **316,981 delivered orders** |

City aliases fixed: `Bombay`, `mumbai` → Mumbai; `bengaluru `, `Bangalore`, `BLR` → Bengaluru; `Gurgaon`, `gurugram` → Gurugram; `hyderabad `, `Hyd` → Hyderabad.

The UTC conversion is material: the night window is defined in IST, so classifying by the raw UTC hour would misclassify orders around midnight.

## 3. Unit economics (M2)

The cost sheet defines net revenue as **22% × (GMV − discount) + delivery fee**. Per-order variable costs are rider cost by hour and ₹7 packaging. Night store cost is ₹2,300 per night-enabled store per night. There are 4 enabled stores in each of 4 cities and 56 calendar nights in the post-launch window: **16 × 56 × ₹2,300 = ₹20,60,800**. This includes store-nights with no orders.

| Metric | Day | Night |
|---|---:|---:|
| Delivered orders | 43,097 | 8,769 |
| GMV | ₹2,47,84,912.86 | ₹41,59,657.31 |
| Net revenue | ₹59,86,775.42 | ₹9,96,868.53 |
| Rider cost | ₹15,00,642.00 | ₹5,08,602.00 |
| Packaging | ₹3,01,679.00 | ₹61,383.00 |
| Night store cost | ₹0 | ₹20,60,800.00 |
| Total contribution | ₹41,84,454.42 | –₹16,33,916.47 |
| **Contribution / order** | **+₹97.09** | **–₹186.33** |

**Conclusion:** night orders are not margin-positive under the supplied cost allocation. They would need approximately ₹186.33 more contribution per night order just to break even at the observed mix and store footprint.

### Night contribution margin by city

| City | Night orders | Store-night cost | CM / night order |
|---|---:|---:|---:|
| Bengaluru | 2,935 | ₹5,15,200 | –₹127.11 |
| Mumbai | 2,693 | ₹5,15,200 | –₹142.09 |
| Gurugram | 1,592 | ₹5,15,200 | –₹277.81 |
| Hyderabad | 1,549 | ₹5,15,200 | **–₹281.42** |

Hyderabad is worst on a per-order basis, narrowly below Gurugram. All four cities are negative after full store-night allocation.

## 4. Experiment readout (M4)

**Assignment:** 21,098 free-delivery users and 20,902 control users. City mix is balanced (chi-square p = 0.492). Signup-date mean differs by about 3 days (p = 0.0088), a statistically detectable but small imbalance; an OLS adjustment for city and signup date gives a similar frequency effect: **+0.0271 night orders/user** (95% CI +0.0156 to +0.0385; p < 0.001).

| Metric | Control | Free delivery | Effect / significance |
|---|---:|---:|---|
| Night orders / assigned user | 0.1952 | 0.2222 | **+13.81% lift**; difference +0.0270 (95% CI +0.0155 to +0.0384), p < 0.001 |
| Night conversion (≥1 night order) | 13.17% | 13.96% | +0.79 percentage points (95% CI +0.14 to +1.45 pp), p = 0.0177 |
| Any delivered-order conversion | 62.16% | 62.34% | +0.19 pp (95% CI –0.74 to +1.11 pp), p = 0.695 |
| AOV among night orders (pooled order AOV) | ₹476.42 | ₹472.57 | No meaningful evidence of change; customer-level mean AOV difference –₹5.72 (95% CI –₹16.04 to +₹4.60), p = 0.277 |
| CM / night order, incl. allocated store cost | –₹172.56 | –₹198.31 | Free delivery is worse; user-clustered difference –₹26.21 (95% CI –₹28.47 to –₹23.94), p < 0.001 |
| CM / assigned user | –₹33.69 | –₹44.07 | Difference –₹10.37 (95% CI –₹12.56 to –₹8.19), p < 0.001 |

The treatment increases night usage, but does not improve overall conversion or AOV. The delivery-fee waiver reduces pre-store contribution per order, and after allocating fixed store costs the free-delivery arm is even more negative.

### Novelty / weekly trend

Weekly free-delivery lift in night orders per assigned user: **+44.7%, +28.8%, +6.6%, +16.6%, +12.6%, +7.1%, +9.1%, –11.2%** from launch week through the final week. The effect is strongest in the first two weeks, then settles into a smaller positive range and turns negative in the final week. This is consistent with a substantial novelty component; it is not evidence of a stable long-run habit effect.

## 5. CFO memo (M6)

**To:** CFO, Zippto  
**Subject:** Midnight–4 AM delivery — scale decision  
**Decision:** Do not scale the current night operation or blanket free-delivery offer. Keep the service in a constrained test while redesigning its cost base.

**Evidence**
1. Night contribution is **–₹186.33/order**, versus **+₹97.09/order** for day orders. The ₹20.61 lakh store-night allocation across 16 stores and 56 nights is the dominant fixed-cost burden.
2. Night orders are only **16.91%** of delivered orders since launch. AOV is lower at **₹474.36** versus **₹575.10** by day, and night refund rate is higher (**2.61% vs 1.93%**).
3. Free delivery raises night orders per assigned user by **13.81%**, but overall customer conversion and AOV do not significantly improve. The free-delivery arm has worse contribution per night order (**–₹198.31 vs –₹172.56**).

**Risks / caveats**
- Eight weeks is a short observation window; weekly treatment lift fades and turns negative in the final week.
- Signup-date balance differs slightly between experiment groups; adjusted frequency analysis remains positive, but future tests should stratify by signup cohort.
- The contribution calculation follows the supplied cost-sheet net-revenue formula and allocates all enabled-store night costs across the 56-night period, including zero-order store-nights. Any omitted labor, support, or spoilage costs would make economics worse; omitted revenue/cost items could change the estimate.
- Do not infer long-term retention from repeat ordering within this short window.

**Next step:** test fewer enabled stores / denser zones, shorter night windows, minimum basket thresholds, and targeted rather than blanket incentives. Require positive contribution after full store-night allocation before expansion.

## 6. AI judgment (M7)

AI helped draft cleaning logic, SQL, metric definitions, and the first-pass narrative. Every result was checked against independent pandas aggregations, raw row counts, and the supplied cost sheet. One important correction: an early draft treated the 22% gross margin as applying to refunded GMV as well. The cost sheet explicitly defines net revenue as 22% of (GMV − discount) plus delivery fee, so the final contribution calculation follows that formula; refunds are reported separately in net GMV and refund-rate metrics. Another key validation was converting `Z` timestamps to IST before applying the midnight boundary.

## 7. Reproducibility

- `src/analysis.py` reproduces the cleaned dataset and key outputs.
- `answer_queries.sql` contains the SQL query pack for all 12 questions.
- `dashboard.py` is a Streamlit dashboard with city, hour-band, week, and experiment-group filters plus order drill-down.
- `data/zippto_night_owl_v1.1.zip` is the original supplied source dataset.

Run:
```bash
pip install -r requirements.txt
python src/analysis.py
streamlit run dashboard.py
```
