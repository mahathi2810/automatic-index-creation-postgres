
**Team:** Mahathi (23B0965) · Gehna (23B1012) · Aditi (23B1047) · Akkshitha (23B1070)
**Course:** CS 349 — Database Systems Implementation
**Dataset:** Brazilian E-Commerce (Olist) — ~100,000 orders across 9 tables

---

## What This Project Does

PostgreSQL normally requires a DBA to create indexes manually. This project modifies the PostgreSQL 16 source code to make the database **create and drop indexes on its own**, based on observed query workload.

The core idea is the **Ski Rental Problem**:
> "At what point have I paid so much in repeated sequential scans that it would have been cheaper to build an index from the start?"

When accumulated sequential scan cost on a column crosses that break-even threshold, a background worker automatically runs `CREATE INDEX` — no user action required. When an auto-created index stops being used, it is automatically dropped.

---

## What Was Modified

We changed **5 existing PostgreSQL source files** and added **2 new files**:

| File | What we did |
|------|-------------|
| `src/include/executor/auto_index.h` | **New.** Defines shared structs (`ScanStat`, `AutoIndexThresholds`) and constants |
| `src/backend/postmaster/auto_index_bgworker.c` | **New.** Background worker that creates and drops indexes |
| `src/backend/executor/nodeSeqscan.c` | Added tracking logic — called on every sequential scan tuple |
| `src/backend/executor/nodeModifyTable.c` | Added write counting — called on every INSERT / UPDATE / DELETE |
| `src/backend/postmaster/postmaster.c` | Registered the background worker at startup |
| `src/backend/storage/ipc/ipci.c` | Allocated shared memory at startup |
| `src/backend/postmaster/Makefile` | Added bgworker to the build |

The **one-line hook** that connects everything to the query engine is in `ExecSeqScan()`:
```c
record_scan_stat(node);   /* added — fires once per output tuple from a seq scan */
```

---

## The 9 Features

| # | Feature | What it does |
|---|---------|-------------|
| 1 | **Ski Rental Threshold** | Compute index creation threshold (ICT) per table from actual hardware costs |
| 2 | **Predicate Detection** | Detect which column the WHERE clause filters on (equality and range) |
| 3 | **Write Penalty** | Skip index creation on write-heavy tables where index maintenance would cost more than it saves |
| 4 | **Adaptive Thresholds** | Read `seq_page_cost` and `random_page_cost` from `pg_settings` instead of hardcoding |
| 5 | **Selectivity Guard** | Read `pg_statistic` to skip columns where >25% of rows match (index wouldn't help) |
| 6 | **Redundancy Check** | If a manual index already exists on the column, don't create a duplicate |
| 7 | **Background Creation** | Index is created by a background worker, not inside the user's query |
| 8 | **Time Decay** | Accumulated scan cost halves every `checkpoint_timeout` seconds of inactivity |
| 9 | **Stale Index Dropping** | Auto-created index unused for 60 seconds (demo) / 1 hour (production) is dropped |

---

## How to Run the Demo

Everything lives in the `automatic_threshold/` subdirectory. The PostgreSQL build is already compiled and the database is already loaded — you do **not** need to rebuild.

### Step 1 — Start the PostgreSQL server

```bash
cd /home/aditi_tapase/CS349/Project/automatic_threshold
./scripts/start_local_cluster.sh
```

The server runs on **port 55432** (not the system default 5432) to avoid conflicts.

### Step 2 — Connect to the database

```bash
./pg-install/bin/psql -h "$PWD/pg-run" -p 55432 -d auto_index_demo
```

### Step 3 — Watch the logs in a second terminal

```bash
tail -f /home/aditi_tapase/CS349/Project/automatic_threshold/pg-log/postgresql.log \
  | grep "auto_index"
```

All auto-index activity (threshold crossed, index created, index dropped, skipped) is logged here.

### Step 4 — Run the feature demos

Each script is self-contained — it cleans up any prior state, runs the right queries, waits for the background worker, then prints the matching log lines.

```bash
./scripts/run_feature6_demo.sh   # Redundancy Check
./scripts/run_feature7_demo.sh   # Background Index Creation
./scripts/run_feature8_demo.sh   # Time Decay
./scripts/run_feature9_demo.sh   # Stale Index Dropping
```

---

## Manual Demo (Step-by-Step SQL)

If you prefer running SQL directly, connect with the command above and paste the blocks below.

### Feature 7 — Background Index Creation

A full table scan on `olist_products` where `product_weight_g > 1000` crosses the ICT threshold.
The bgworker creates the index automatically within ~14 seconds.

```sql
DROP INDEX IF EXISTS auto_idx_olist_products_product_weight_g;
ANALYZE olist_products;

SELECT COUNT(*) FROM olist_products WHERE product_weight_g > 1000;
SELECT COUNT(*) FROM olist_products WHERE product_weight_g > 1000;

SELECT pg_sleep(14);

-- Check the index was created:
SELECT indexname FROM pg_indexes WHERE indexname = 'auto_idx_olist_products_product_weight_g';
```

Expected log:
```
LOG:  auto_index: successfully created auto_idx_olist_products_product_weight_g
```

---

### Feature 6 — Redundancy Check (no duplicate index)

A manual index exists on `payment_type`. We force a seq scan and accumulate cost past the threshold.
The bgworker detects the existing index and logs "skipping" instead of creating a duplicate.

```sql
DROP INDEX IF EXISTS auto_idx_olist_order_payments_payment_type;
DROP INDEX IF EXISTS manual_payment_idx;
CREATE INDEX manual_payment_idx ON olist_order_payments (payment_type);
ANALYZE olist_order_payments;

SET enable_indexscan = off;
SET enable_bitmapscan = off;
SET enable_indexonlyscan = off;

SELECT COUNT(*) FROM olist_order_payments WHERE payment_type = 'credit_card';

RESET enable_indexscan;
RESET enable_bitmapscan;
RESET enable_indexonlyscan;

SELECT pg_sleep(14);

SELECT indexname FROM pg_indexes
WHERE tablename = 'olist_order_payments' AND indexname LIKE '%payment%';
```

Expected log:
```
LOG:  auto_index: index already exists on olist_order_payments(payment_type), skipping
```

---

### Feature 8 — Time Decay

Queries on `olist_sellers.seller_state` accumulate cost. After a 32-second pause, the cost
halves. Then more queries push past the threshold and the index is created.

```sql
DROP INDEX IF EXISTS auto_idx_olist_sellers_seller_state;
ANALYZE olist_sellers;

ALTER SYSTEM SET checkpoint_timeout = '30s';   -- minimum allowed; speeds up decay for demo
SELECT pg_reload_conf();

-- 2 queries: cost builds but stays below threshold
SELECT COUNT(*) FROM olist_sellers WHERE seller_state = 'SP';
SELECT COUNT(*) FROM olist_sellers WHERE seller_state = 'SP';

-- Wait one decay interval
SELECT pg_sleep(32);

-- This query triggers decay (cost halved), then adds its own cost
SELECT COUNT(*) FROM olist_sellers WHERE seller_state = 'SP';

-- 2 more queries cross the threshold
SELECT COUNT(*) FROM olist_sellers WHERE seller_state = 'SP';
SELECT COUNT(*) FROM olist_sellers WHERE seller_state = 'SP';

SELECT pg_sleep(14);

ALTER SYSTEM SET checkpoint_timeout = '300s';
SELECT pg_reload_conf();

SELECT indexname FROM pg_indexes WHERE indexname = 'auto_idx_olist_sellers_seller_state';
```

Expected log:
```
DEBUG:  auto_index: table OID 16414 col 4: applied 1 decay(s), cost now 57257.50 (decay_seconds=30 from checkpoint_timeout)
LOG:    auto_index: successfully created auto_idx_olist_sellers_seller_state
```

---

### Feature 9 — Stale Index Dropping

After Feature 8 creates `auto_idx_olist_sellers_seller_state`, wait 70 seconds without using it.
The bgworker drops it automatically (`AUTO_INDEX_STALE_SECONDS = 60` in this demo build).

```sql
-- Confirm the index exists and has never been used
SELECT indexrelname, idx_scan
FROM pg_stat_user_indexes
WHERE indexrelname = 'auto_idx_olist_sellers_seller_state';

-- Wait 70s (> the 60s stale threshold)
SELECT pg_sleep(70);

-- Confirm it was dropped
SELECT indexname FROM pg_indexes
WHERE indexname = 'auto_idx_olist_sellers_seller_state';
-- Expected: 0 rows
```

Expected log:
```
LOG:  auto_index: dropping stale index: DROP INDEX IF EXISTS auto_idx_olist_sellers_seller_state
LOG:  auto_index: successfully dropped stale index auto_idx_olist_sellers_seller_state
```

---

## Key Numbers (Olist Dataset)

| Table | Rows | Demo column | Selectivity |
|-------|------|-------------|-------------|
| `olist_order_payments` | 103,886 | `payment_type` | 0.20 |
| `olist_products` | 32,951 | `product_weight_g` | 0.0005 |
| `olist_sellers` | 3,095 | `seller_state` | 0.04 |
| `olist_customers` | 99,441 | `customer_state` | — |
| `olist_orders` | 99,441 | `order_status` | — |

---

## How Thresholds Are Computed (No Hardcoding)

All decision thresholds are derived from `pg_settings` at runtime:

```
Index Creation Threshold (ICT) = N × log₂(N) × random_page_cost
  -- cost to build the index; we wait until seq scans have cost this much

Max selectivity = seq_page_cost / random_page_cost
  -- HDD (seq=1.0, rand=4.0) → 0.25 (index only helps if <25% rows match)
  -- SSD (seq=1.0, rand=1.1) → 0.91 (index almost always helps)

Decay period = checkpoint_timeout (from pg_settings)
  -- the DBA's chosen workload epoch; cost halves if no scan arrives in this window
```

This means the system automatically adapts when a DBA changes hardware (e.g., upgrades to SSD)
by updating `random_page_cost` in `postgresql.conf`.

---

## If the Server Is Not Running

```bash
cd /home/aditi_tapase/CS349/Project/automatic_threshold
./scripts/start_local_cluster.sh
```

If the data needs to be reloaded:
```bash
./scripts/load_brazilian_ecommerce.sh auto_index_demo
```

To rebuild from source (only needed if you edit C files):
```bash
cd postgresql-16.0
make -j4 && make install
```

---

## Detailed Code Documentation

See [PROJECT_EXPLANATION.md](PROJECT_EXPLANATION.md) for:
- Every changed line in every file, with line numbers and plain-English comments
- Mathematical derivation of each threshold
- Complete SQL for all 9 feature tests
