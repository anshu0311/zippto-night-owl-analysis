-- Zippto Night Owl SQL pack (DuckDB syntax).
-- First extract the supplied ZIP to data/extracted/ and create raw_orders, stores,
-- experiment_assignment, customers, and cost_rider_by_hour tables from the CSVs.
-- Example: CREATE TABLE raw_orders AS SELECT * FROM read_csv_auto('data/extracted/orders.csv');
-- The Python pipeline in src/analysis.py is the canonical cleaning implementation.

CREATE OR REPLACE VIEW orders_deduped AS
WITH parsed AS (
  SELECT *,
    CASE WHEN ends_with(created_at, 'Z')
      THEN CAST(replace(replace(created_at, 'T', ' '), 'Z', '') AS TIMESTAMP) + INTERVAL '5 hours 30 minutes'
      ELSE CAST(created_at AS TIMESTAMP) END AS created_ist,
    lower(trim(city)) AS city_key,
    row_number() OVER (
      PARTITION BY order_id
      ORDER BY CASE WHEN source_system = 'app' THEN 0 ELSE 1 END
    ) AS rn
  FROM raw_orders
)
SELECT *,
  CASE
    WHEN city_key IN ('mumbai','bombay') THEN 'Mumbai'
    WHEN city_key IN ('bengaluru','bangalore','blr') THEN 'Bengaluru'
    WHEN city_key IN ('gurugram','gurgaon') THEN 'Gurugram'
    WHEN city_key IN ('hyderabad','hyd') THEN 'Hyderabad'
  END AS city_clean
FROM parsed
WHERE rn = 1;

CREATE OR REPLACE VIEW non_test_orders AS
SELECT * FROM orders_deduped WHERE NOT is_test;

CREATE OR REPLACE VIEW refunds_by_parent AS
SELECT regexp_replace(order_id, '-R$', '') AS parent_order_id,
       sum(gmv) AS refund_gmv
FROM non_test_orders
WHERE status = 'REFUNDED'
GROUP BY 1;

CREATE OR REPLACE VIEW delivered_orders AS
SELECT d.*,
       coalesce(r.refund_gmv, 0) AS refund_gmv,
       d.gmv + coalesce(r.refund_gmv, 0) AS net_gmv,
       extract(hour FROM d.created_ist)::INTEGER AS hour_ist,
       CASE WHEN extract(hour FROM d.created_ist) BETWEEN 0 AND 3 THEN 'night' ELSE 'day' END AS hour_band
FROM non_test_orders d
LEFT JOIN refunds_by_parent r ON r.parent_order_id = d.order_id
WHERE d.status = 'DELIVERED';

CREATE OR REPLACE VIEW since_launch AS
SELECT * FROM delivered_orders
WHERE created_ist >= TIMESTAMP '2026-09-28 00:00:00';

CREATE OR REPLACE VIEW rider_costs AS
SELECT * FROM cost_rider_by_hour;

CREATE OR REPLACE VIEW since_launch_economics AS
SELECT s.*,
       c.rider_cost_per_order AS rider_cost,
       0.22 * (s.gmv - s.discount) + s.delivery_fee AS net_revenue,
       7.0 AS packaging_cost
FROM since_launch s
JOIN rider_costs c ON c.hour = s.hour_ist;

-- Q1: cleaned delivered orders, all 16 weeks
SELECT count(*) AS delivered_orders FROM delivered_orders;

-- Q2: net GMV by city since launch
SELECT city_clean AS city, sum(net_gmv) AS net_gmv
FROM since_launch
GROUP BY 1 ORDER BY net_gmv DESC;

-- Q3: night share
SELECT 100.0 * count(*) FILTER (WHERE hour_band = 'night') / count(*) AS night_order_share_pct
FROM since_launch;

-- Q4: AOV (GMV) by band
SELECT hour_band, avg(gmv) AS aov
FROM since_launch GROUP BY 1;

-- Q5: on-time percentage by band
SELECT hour_band,
       100.0 * avg(CASE WHEN delivered_minutes <= promised_minutes THEN 1.0 ELSE 0.0 END) AS on_time_pct
FROM since_launch GROUP BY 1;

-- Q6: contribution margin/order. The 56 nights cover 28 Sep through 22 Nov inclusive.
-- The store-cost CTE counts all enabled stores, not only stores that received orders.
WITH night_cost AS (
  SELECT city, count(*) * 56 * 2300.0 AS store_cost
  FROM stores WHERE night_enabled = true GROUP BY city
),
night_cost_total AS (SELECT sum(store_cost) AS store_cost FROM night_cost),
band_costs AS (
  SELECT hour_band, count(*) AS orders, sum(net_revenue) AS net_revenue,
         sum(rider_cost) AS rider_cost, sum(packaging_cost) AS packaging_cost
  FROM since_launch_economics GROUP BY 1
)
SELECT b.hour_band,
       (b.net_revenue - b.rider_cost - b.packaging_cost -
        CASE WHEN b.hour_band = 'night' THEN n.store_cost ELSE 0 END) / b.orders AS cm_per_order
FROM band_costs b CROSS JOIN night_cost_total n;

-- Q7: city with most negative night CM/order
WITH city_cost AS (
  SELECT city, count(*) * 56 * 2300.0 AS store_cost
  FROM stores WHERE night_enabled = true GROUP BY city
),
city_night AS (
  SELECT city_clean AS city, count(*) AS orders, sum(net_revenue) AS revenue,
         sum(rider_cost) AS rider_cost, sum(packaging_cost) AS packaging
  FROM since_launch_economics WHERE hour_band = 'night' GROUP BY 1
)
SELECT n.city,
       (n.revenue - n.rider_cost - n.packaging - c.store_cost) / n.orders AS cm_per_night_order
FROM city_night n JOIN city_cost c ON c.city = n.city
ORDER BY cm_per_night_order LIMIT 1;

-- Q8: night repeat rate
WITH per_customer AS (
  SELECT customer_id, count(*) AS night_orders
  FROM since_launch WHERE hour_band = 'night' GROUP BY 1
)
SELECT 100.0 * avg(CASE WHEN night_orders >= 2 THEN 1.0 ELSE 0.0 END) AS night_repeat_rate_pct
FROM per_customer;

-- Q9: refund rate (refund GMV is stored as a negative amount)
SELECT hour_band, 100.0 * -sum(refund_gmv) / sum(gmv) AS refund_rate_pct
FROM since_launch GROUP BY 1;

-- Q10: duplicate rows removed
SELECT count(*) - count(DISTINCT order_id) AS duplicate_rows_removed
FROM raw_orders;

-- Q11: raw UTC-stamped rows
SELECT count(*) AS utc_stamped_rows
FROM raw_orders WHERE ends_with(created_at, 'Z');

-- Q12: night orders per assigned user and treatment lift
WITH night_by_user AS (
  SELECT customer_id, count(*) AS night_orders
  FROM since_launch WHERE hour_band = 'night' GROUP BY 1
),
user_counts AS (
  SELECT a.experiment_group, a.customer_id, coalesce(n.night_orders, 0) AS night_orders
  FROM experiment_assignment a
  LEFT JOIN night_by_user n USING (customer_id)
  WHERE CAST(a.assigned_at AS DATE) <= DATE '2026-09-28'
),
rates AS (
  SELECT experiment_group, sum(night_orders) * 1.0 / count(*) AS night_orders_per_assigned_user
  FROM user_counts GROUP BY 1
)
SELECT
  max(night_orders_per_assigned_user) FILTER (WHERE experiment_group='free_delivery') AS free_delivery_orders_per_user,
  max(night_orders_per_assigned_user) FILTER (WHERE experiment_group='control') AS control_orders_per_user,
  (max(night_orders_per_assigned_user) FILTER (WHERE experiment_group='free_delivery') /
   max(night_orders_per_assigned_user) FILTER (WHERE experiment_group='control') - 1) * 100 AS lift_pct
FROM rates;

-- Additional M4 checks: randomisation balance, conversion, AOV, and weekly novelty
-- City balance:
SELECT a.experiment_group, c.city, count(*) AS assigned_users
FROM experiment_assignment a JOIN customers c USING (customer_id)
GROUP BY 1,2 ORDER BY 2,1;

-- Night conversion and all-order conversion:
WITH user_orders AS (
  SELECT customer_id,
    count(*) FILTER (WHERE hour_band='night') AS night_orders,
    count(*) AS all_orders
  FROM since_launch GROUP BY 1
)
SELECT a.experiment_group,
       avg(CASE WHEN coalesce(u.night_orders,0)>0 THEN 1.0 ELSE 0.0 END) AS night_conversion,
       avg(CASE WHEN coalesce(u.all_orders,0)>0 THEN 1.0 ELSE 0.0 END) AS all_order_conversion
FROM experiment_assignment a LEFT JOIN user_orders u USING (customer_id)
GROUP BY 1;

-- AOV and CM per night order by experiment group:
SELECT a.experiment_group, avg(e.gmv) AS night_aov,
       avg(e.net_revenue - e.rider_cost - e.packaging_cost) AS cm_before_store_per_order
FROM since_launch_economics e JOIN experiment_assignment a USING (customer_id)
WHERE e.hour_band='night' GROUP BY 1;

-- Weekly novelty:
WITH group_sizes AS (
  SELECT experiment_group, count(*) AS assigned_users
  FROM experiment_assignment GROUP BY 1
),
weekly_orders AS (
  SELECT date_trunc('week', e.created_ist) AS week_start, a.experiment_group,
         count(*) AS night_orders
  FROM since_launch_economics e JOIN experiment_assignment a USING (customer_id)
  WHERE e.hour_band='night'
  GROUP BY 1,2
)
SELECT w.week_start, w.experiment_group,
       w.night_orders * 1.0 / g.assigned_users AS night_orders_per_assigned_user
FROM weekly_orders w JOIN group_sizes g USING (experiment_group)
ORDER BY 1,2;
