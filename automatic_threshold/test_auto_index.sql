-- ============================================================
-- test_auto_index.sql
-- Comprehensive test script for the automatic index creation system.
-- Dataset: Brazilian E-Commerce (Olist) from Kaggle
--
-- FEATURES TESTED:
--   FEATURE 1: Equality predicate tracking
--   FEATURE 2: Ski Rental threshold (N * log2(N) * random_page_cost)
--   FEATURE 3: Write-penalty awareness (max_write_ratio per-table)
--   FEATURE 4: Range predicate support
--   FEATURE 5: Selectivity guard (threshold = seq_page_cost / random_page_cost)
--   FEATURE 6: Redundancy check (skip if index already exists)
--   FEATURE 7: Background index creation
--   FEATURE 8: Workload recency weighting (decay = checkpoint_timeout)
--   FEATURE 9: Stale index detection and dropping
--
-- LIVE DEMO FLOW:
--   In a separate terminal run: tail -f <pg-log>/postgresql.log | grep auto_index
--   Then step through each section below in psql.
--
-- Team: Mahathi (23B0965), Gehna (23B1012), Aditi (23B1047), Akkshitha (23B1070)
-- ============================================================


-- ============================================================
-- SECTION 0: RESET - Drop any existing auto-created indexes
--   (Needed to demonstrate fresh index creation during the demo)
-- ============================================================

DO $$
DECLARE r RECORD;
BEGIN
    FOR r IN
        SELECT indexname FROM pg_indexes
        WHERE indexname LIKE 'auto_idx_%'
    LOOP
        EXECUTE 'DROP INDEX IF EXISTS ' || r.indexname;
        RAISE NOTICE 'Dropped: %', r.indexname;
    END LOOP;
END;
$$;

-- Also drop the manual index from Feature 6 test if it exists
DROP INDEX IF EXISTS manual_city_idx;

-- Verify: should show only primary key indexes now
SELECT indexname, tablename FROM pg_indexes
WHERE tablename IN ('olist_customers','olist_orders','olist_order_items',
                    'olist_products','olist_order_reviews')
ORDER BY tablename, indexname;


-- ============================================================
-- SECTION 1: ANALYZE - Populate pg_statistic for Feature 5
--   estimate_selectivity() reads stadistinct from pg_statistic.
--   Without ANALYZE, selectivity guard cannot work.
-- ============================================================

ANALYZE olist_customers;
ANALYZE olist_orders;
ANALYZE olist_order_items;
ANALYZE olist_products;
ANALYZE olist_order_reviews;


-- ============================================================
-- SECTION 2: Verify pg_settings thresholds our system will use
-- ============================================================

SELECT name, setting, unit
FROM pg_settings
WHERE name IN ('seq_page_cost', 'random_page_cost', 'checkpoint_timeout')
ORDER BY name;

/*
  Expected (HDD defaults):
    checkpoint_timeout  | 300  | s      -> decay_seconds = 300
    random_page_cost    | 4    |        -> used in ski rental ICT = N*log2N*R
    seq_page_cost       | 1    |        -> used in max_selectivity = S/R = 0.25
*/

-- To simulate SSD behavior (lowers ICT threshold, raises max_selectivity):
--   SET random_page_cost = 1.1;
-- To restore HDD:
--   SET random_page_cost = 4.0;


-- ============================================================
-- SECTION 3: Check table sizes and approximate ski rental thresholds
-- ============================================================

SELECT
    relname                                                    AS table_name,
    reltuples::bigint                                          AS approx_rows,
    ROUND(
        reltuples * log(2, GREATEST(reltuples::numeric, 2)) *
        (SELECT setting::float FROM pg_settings WHERE name = 'random_page_cost')
    )                                                          AS ski_rental_threshold_ICT,
    ROUND((reltuples * 0.01)::numeric, 2)                      AS cost_added_per_ExecSeqScan_call,
    ROUND(reltuples * log(2, GREATEST(reltuples::numeric, 2)) *
        (SELECT setting::float FROM pg_settings WHERE name = 'random_page_cost')
        / GREATEST(reltuples * 0.01, 1))                      AS min_ExecSeqScan_calls_to_cross
FROM pg_class
WHERE relname IN ('olist_customers','olist_orders','olist_order_items','olist_products','olist_order_reviews')
ORDER BY relname;

/*
  NOTE on how the threshold is crossed:
    record_scan_stat() is called once per tuple returned by ExecSeqScan.
    Each call adds N * 0.01 to total_scan_cost.
    A single full-table query returning K matching rows contributes K * (N*0.01) cost.
    For olist_customers (N~99k) with customer_state='SP' returning ~41k rows:
      Accumulated cost = 41000 * 994 = ~40M, well above the threshold of ~6.6M.
    => ONE full query typically crosses the ski rental threshold.
*/


-- ============================================================
-- SECTION 4: FEATURE 5 - Verify selectivity guard values
--   max_selectivity = seq_page_cost / random_page_cost = 0.25 (HDD)
--   An index is only created if column selectivity < max_selectivity.
-- ============================================================

SELECT
    c.relname                  AS table_name,
    a.attname                  AS column_name,
    CASE
        WHEN s.stadistinct > 0 THEN s.stadistinct::int
        WHEN s.stadistinct < 0 THEN ROUND(-s.stadistinct * c2.reltuples)::int
        ELSE NULL
    END                        AS distinct_count,
    ROUND((CASE
        WHEN s.stadistinct > 0 THEN 1.0 / s.stadistinct
        WHEN s.stadistinct < 0 THEN -1.0 / s.stadistinct
        ELSE 1.0
    END)::numeric, 4)          AS estimated_selectivity,
    ROUND(
        (SELECT setting::numeric FROM pg_settings WHERE name = 'seq_page_cost') /
        (SELECT setting::numeric FROM pg_settings WHERE name = 'random_page_cost'),
    4)                         AS max_selectivity_threshold,
    CASE
        WHEN s.stadistinct = 0 THEN 'UNKNOWN - run ANALYZE first'
        WHEN (CASE WHEN s.stadistinct > 0 THEN 1.0/s.stadistinct
                   ELSE -1.0/s.stadistinct END)
             < (SELECT setting::float FROM pg_settings WHERE name = 'seq_page_cost') /
               (SELECT setting::float FROM pg_settings WHERE name = 'random_page_cost')
        THEN 'YES - will be indexed'
        ELSE 'NO - too many rows match, index skipped (Feature 5 guard)'
    END                        AS indexing_decision
FROM pg_statistic s
JOIN pg_attribute a ON a.attrelid = s.starelid AND a.attnum = s.staattnum
JOIN pg_class     c ON c.oid = s.starelid
JOIN pg_class    c2 ON c2.oid = s.starelid
WHERE c.relname IN ('olist_customers','olist_orders','olist_order_items',
                    'olist_products','olist_order_reviews')
  AND a.attname IN ('customer_state','customer_city','order_status',
                    'product_category_name','price','review_score')
ORDER BY c.relname, a.attname;

/*
  Expected output (HDD defaults, max_selectivity=0.25):
    olist_customers      | customer_city         | ~2814 | 0.0004 | 0.25 | YES - will be indexed
    olist_customers      | customer_state        |    27 | 0.0370 | 0.25 | YES - will be indexed
    olist_order_items    | price                 | ~3544 | 0.0003 | 0.25 | YES - will be indexed
    olist_order_reviews  | review_score          |     5 | 0.2000 | 0.25 | YES - will be indexed
    olist_orders         | order_status          |     8 | 0.1250 | 0.25 | YES - will be indexed
    olist_products       | product_category_name |    73 | 0.0137 | 0.25 | YES - will be indexed

  To see the GUARD BLOCK an index: simulate a 2-value column:
    SELECT 1/2.0 AS selectivity, 0.25 AS threshold;
    -- selectivity 0.5 > 0.25 -> index would be SKIPPED on HDD
*/


-- ============================================================
-- SECTION 5: FEATURE 1 + 2 - Equality predicate tracking + Ski Rental
--   Each SELECT triggers record_scan_stat() via ExecSeqScan.
--   The first full query typically crosses the ICT threshold immediately.
--   Watch log: tail -f pg-log/postgresql.log | grep auto_index
--   For a repeatable background-creation demo of project Feature 7, run:
--     ./scripts/run_feature7_demo.sh
-- ============================================================

-- Equality predicates on CHAR(2) column: customer_state
EXPLAIN ANALYZE SELECT customer_id, customer_city FROM olist_customers WHERE customer_state = 'SP';
SELECT customer_id FROM olist_customers WHERE customer_state = 'RJ';
SELECT customer_id FROM olist_customers WHERE customer_state = 'MG';
SELECT customer_id FROM olist_customers WHERE customer_state = 'BA';

-- Expected log messages (from record_scan_stat):
--   DEBUG: auto_index: thresholds computed: seq_page_cost=1.00 random_page_cost=4.00 ...
--   DEBUG: auto_index: tracked equality scan on table OID XXXXX col N: scan_count=1 ...
--   LOG:   auto_index: table OID XXXXX col N (equality predicate): scan cost ... >= index build cost ...
--   (background worker, ~10s later)
--   LOG:   auto_index: creating index (predicate: equality): CREATE INDEX IF NOT EXISTS auto_idx_olist_customers_customer_state ...
--   LOG:   auto_index: successfully created auto_idx_olist_customers_customer_state

-- Equality predicates on VARCHAR(20) column: order_status
-- (Previously broken due to RelabelType cast; now fixed by get_var_from_node())
EXPLAIN ANALYZE SELECT order_id FROM olist_orders WHERE order_status = 'delivered';
SELECT order_id FROM olist_orders WHERE order_status = 'shipped';
SELECT order_id FROM olist_orders WHERE order_status = 'canceled';

-- Wait ~10 seconds, then check for auto-created indexes:
SELECT pg_sleep(12);

SELECT indexname, tablename, indexdef
FROM pg_indexes
WHERE tablename IN ('olist_customers','olist_orders')
  AND indexname LIKE 'auto_idx_%'
ORDER BY tablename, indexname;


-- ============================================================
-- SECTION 6: FEATURE 4 - Range predicate tracking
--   get_pred_col_attnum() recognises >, <, >=, <= operators.
--   BETWEEN x AND y expands to two OpExprs; first one is detected.
-- ============================================================

EXPLAIN ANALYZE SELECT order_id, price FROM olist_order_items WHERE price > 100.00;
SELECT order_id FROM olist_order_items WHERE price > 200.00;
SELECT order_id FROM olist_order_items WHERE price < 50.00;
SELECT order_id FROM olist_order_items WHERE price >= 500.00;
SELECT order_id FROM olist_order_items WHERE price BETWEEN 50.00 AND 200.00;
SELECT product_id FROM olist_products WHERE product_weight_g > 5000;

-- Expected log:
--   DEBUG: auto_index: tracked range scan on table OID ... col ... (price)
--   LOG:   auto_index: creating index (predicate: range): CREATE INDEX IF NOT EXISTS auto_idx_olist_order_items_price ...

-- Wait ~10s then verify:
SELECT pg_sleep(12);

SELECT indexname, tablename FROM pg_indexes WHERE indexname LIKE 'auto_idx_%' ORDER BY tablename;


-- ============================================================
-- SECTION 7: FEATURE 5 - Selectivity guard live test
--   review_score has 5 distinct values -> selectivity = 0.20 < 0.25 -> indexed.
--   Shows: the guard allows borderline columns (0.20 < 0.25 passes).
-- ============================================================

SELECT review_id FROM olist_order_reviews WHERE review_score = 5;
SELECT review_id FROM olist_order_reviews WHERE review_score = 4;
SELECT review_id FROM olist_order_reviews WHERE review_score = 1;

-- Expected: auto_idx_olist_order_reviews_review_score created (selectivity 0.20 < 0.25)
SELECT pg_sleep(12);

SELECT indexname
FROM pg_indexes
WHERE indexname = 'auto_idx_olist_order_reviews_review_score';

-- To SEE the guard BLOCKING an index, you would need a column with selectivity > 0.25.
-- Example concept: a boolean column (2 values -> selectivity 0.5) would be blocked on HDD.
-- The log would show:
--   DEBUG: auto_index: table OID X col Y: skipping (selectivity 0.500 > threshold 0.250)

-- Simulate what selectivity check looks like:
SELECT
    5               AS review_score_distinct,
    ROUND((1.0/5)::numeric, 4) AS review_score_selectivity,
    0.25            AS max_selectivity_hdd,
    CASE WHEN 1.0/5 < 0.25 THEN 'INDEXED (selectivity passes guard)'
         ELSE 'BLOCKED (selectivity too high)' END AS decision;


-- ============================================================
-- SECTION 8: FEATURE 3 - Write-penalty test
--   record_write_stat() is called on INSERT/UPDATE/DELETE.
--   max_write_ratio = S / (S + R * log2(N) / N)
--   For large N, max_write_ratio approaches 1.0 so penalty rarely blocks.
--   Run AFTER read queries so the tracking slot already exists.
-- ============================================================

-- Show the effective max_write_ratio for olist_order_items:
SELECT
    112650                     AS N,
    ROUND(log(2::numeric, 112650::numeric), 2) AS log2_N,
    1.0                        AS S,
    4.0                        AS R,
    ROUND(
        (1.0 / (1.0 + 4.0 * log(2::numeric, 112650::numeric) / 112650))::numeric,
    6)                         AS max_write_ratio;
-- Expected: ~0.999406 (99.9% write-heavy still passes -> index created)

-- Insert writes to track; system counts these via record_write_stat():
INSERT INTO olist_order_items VALUES ('order_w1', 1, 'p1', 's1', NOW(), 99.99, 5.00);
INSERT INTO olist_order_items VALUES ('order_w2', 1, 'p2', 's1', NOW(), 49.99, 3.00);
INSERT INTO olist_order_items VALUES ('order_w3', 1, 'p3', 's2', NOW(), 199.99, 8.00);
UPDATE olist_order_items SET price = price * 1.1 WHERE seller_id = 's1';
DELETE FROM olist_order_items WHERE order_id LIKE 'order_w%';

-- For small tables the penalty IS observable. To see it:
--   1. Create a small table with ~100 rows
--   2. Do many writes relative to reads (e.g., 50 writes, 10 reads)
--   3. write_ratio (50/60 = 0.83) > max_write_ratio for N=100 (~0.86 for HDD)
--   4. Log: "skipping (write_ratio=0.83 > max 0.86, N=100)"


-- ============================================================
-- SECTION 9: FEATURE 6 - Redundancy check
--   If an index already exists on a column, the bgworker skips creation.
--   IMPORTANT:
--     Our hook lives in ExecSeqScan(), so if PostgreSQL chooses an index scan
--     there will be no auto_index scan logs. For this demo section we
--     temporarily disable index-scan plan types so the same customer_city
--     queries still pass through the seqscan hook even though a manual index
--     already exists.
-- ============================================================

-- Clean up city indexes so this section is rerunnable by itself, then create
-- the manual index whose existence Feature 6 should detect:
DROP INDEX IF EXISTS auto_idx_olist_customers_customer_city;
DROP INDEX IF EXISTS manual_city_idx;
CREATE INDEX IF NOT EXISTS manual_city_idx ON olist_customers (customer_city);

-- Force the demo queries through Seq Scan so record_scan_stat() runs.
SET enable_bitmapscan = off;
SET enable_indexscan = off;
SET enable_indexonlyscan = off;

-- These are the customer_city queries used for the redundancy-check demo.
EXPLAIN ANALYZE
SELECT customer_id FROM olist_customers WHERE customer_city = 'sao paulo';
SELECT customer_id FROM olist_customers WHERE customer_city = 'rio de janeiro';

-- Restore planner defaults after the demo queries have been recorded.
RESET enable_bitmapscan;
RESET enable_indexscan;
RESET enable_indexonlyscan;

-- Give the bgworker one cycle to notice that a manual index already exists.
SELECT pg_sleep(12);

-- Wait ~10s. The bgworker should log:
--   LOG: auto_index: index already exists on olist_customers(customer_city), skipping
-- Only the manual index should exist, no duplicate auto_idx_*:
SELECT indexname FROM pg_indexes
WHERE tablename = 'olist_customers'
  AND indexname IN ('manual_city_idx', 'auto_idx_olist_customers_customer_city')
ORDER BY indexname;
-- Expected: only "manual_city_idx"


-- ============================================================
-- SECTION 10: FEATURE 8 - Workload recency weighting (decay)
--   The accumulated scan cost is halved every decay_seconds = checkpoint_timeout.
--   This version runs a repeatable demo directly in psql and resets the
--   customer_city index state first, so no manual cleanup is needed.
-- ============================================================

SELECT customer_city AS feature8_demo_city
FROM olist_customers
GROUP BY customer_city
HAVING count(*) BETWEEN 20 AND 300
ORDER BY count(*) DESC
LIMIT 1
\gset

SELECT (setting::int + 5) AS feature8_wait_seconds
FROM pg_settings
WHERE name = 'checkpoint_timeout'
\gset

DROP INDEX IF EXISTS auto_idx_olist_customers_customer_city;
DROP INDEX IF EXISTS manual_city_idx;
ANALYZE olist_customers;

SET enable_bitmapscan = off;
SET enable_indexscan = off;
SET enable_indexonlyscan = off;

EXPLAIN ANALYZE
SELECT customer_id
FROM olist_customers
WHERE customer_city = :'feature8_demo_city';

SELECT pg_sleep(:feature8_wait_seconds);

EXPLAIN ANALYZE
SELECT customer_id
FROM olist_customers
WHERE customer_city = :'feature8_demo_city';

RESET enable_bitmapscan;
RESET enable_indexscan;
RESET enable_indexonlyscan;

SELECT
    :'feature8_demo_city' AS feature8_demo_city,
    :feature8_wait_seconds::int AS decay_wait_seconds;


-- ============================================================
-- SECTION 11: FEATURE 9 - Stale index monitoring
--   Bgworker checks pg_stat_user_indexes.idx_scan every 10s.
--   This version uses the runtime override table so the stale drop happens in
--   seconds instead of requiring a recompile or a one-hour wait.
-- ============================================================

\set feature9_stale_seconds 30
SELECT (:feature9_stale_seconds + 25) AS feature9_wait_seconds
\gset

CREATE TABLE IF NOT EXISTS auto_index_settings (
    key   text PRIMARY KEY,
    value bigint NOT NULL
);

INSERT INTO auto_index_settings(key, value)
VALUES ('stale_seconds', :'feature9_stale_seconds')
ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value;

DROP INDEX IF EXISTS auto_idx_olist_order_reviews_review_score;
ANALYZE olist_order_reviews;

EXPLAIN ANALYZE
SELECT review_id
FROM olist_order_reviews
WHERE review_score = 5;

SELECT pg_sleep(12);

SELECT indexname
FROM pg_indexes
WHERE indexname = 'auto_idx_olist_order_reviews_review_score';

SELECT pg_sleep(:feature9_wait_seconds);

SELECT indexname
FROM pg_indexes
WHERE indexname = 'auto_idx_olist_order_reviews_review_score';

DELETE FROM auto_index_settings
WHERE key = 'stale_seconds';

SELECT
    :feature9_stale_seconds::int AS feature9_stale_seconds,
    :feature9_wait_seconds::int AS feature9_wait_seconds;


-- ============================================================
-- SECTION 12: Rebuild demo indexes after Feature 9
--   Feature 9 intentionally drops stale auto-created indexes.
--   Re-run the representative predicates once so the final planner checks
--   below still show the expected index usage.
-- ============================================================

SELECT customer_id FROM olist_customers WHERE customer_state = 'SP';
SELECT order_id FROM olist_orders WHERE order_status = 'delivered';
SELECT order_id FROM olist_order_items WHERE price > 100.00;
SELECT review_id FROM olist_order_reviews WHERE review_score = 5;
SELECT pg_sleep(12);


-- ============================================================
-- SECTION 13: Check all auto-created indexes
-- ============================================================

SELECT indexname, tablename, indexdef
FROM pg_indexes
WHERE indexname LIKE 'auto_idx_%'
ORDER BY tablename, indexname;


-- ============================================================
-- SECTION 14: EXPLAIN ANALYZE after index creation
--   Demonstrates that PostgreSQL can now use the auto-created indexes.
--   We temporarily disable seqscan so the chosen plan visibly references the
--   new index path (often as a Bitmap Index Scan / Bitmap Heap Scan pair).
-- ============================================================

SET enable_seqscan = off;

-- Should reference auto_idx_olist_customers_customer_state:
EXPLAIN ANALYZE
SELECT customer_id, customer_city FROM olist_customers WHERE customer_state = 'SP';

-- Should reference auto_idx_olist_orders_order_status:
EXPLAIN ANALYZE
SELECT order_id FROM olist_orders WHERE order_status = 'delivered';

-- Should reference auto_idx_olist_order_items_price:
EXPLAIN ANALYZE
SELECT order_id, price FROM olist_order_items WHERE price > 100.00;

-- Should reference auto_idx_olist_order_reviews_review_score:
EXPLAIN ANALYZE
SELECT review_id FROM olist_order_reviews WHERE review_score = 5;

RESET enable_seqscan;
