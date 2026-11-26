# StockFlow: practice notes (baseline)

These are factual notes on the baseline as built and measured on 2026-11-26. They record what exists, what was verified and what was observed. They contain no optimization solution.

---

## 1. Environment

| Item | Hosted | Local validation |
| --- | --- | --- |
| Project | `stockflow-inventory`, ref `prdcwadmabpcxyscbbfk` | `supabase start` (Docker) |
| Organization / plan | Sika-Stable / Free | n/a |
| Region | eu-west-1 (Ireland) | n/a |
| PostgreSQL | 17.12 | 17.12 (`supabase/postgres:17.12.0.000`) |
| Collation | en_US.UTF-8 | en_US.UTF-8 |
| `work_mem` | 2,184 kB | 4 MB |
| `shared_buffers` | 224 MB | 128 MB |
| `max_parallel_workers_per_gather` | 1 | default |
| `jit` | off | default |
| `random_page_cost` | 1.1 | default |
| Database size | 28 MB (`stock_movements` 12 MB, `inventory` 2.6 MB, `products` 1.5 MB) | same data |
| Supabase CLI | 2.67.1 (3.4.0 available) | |

---

## 2. Baseline structure

| Object type | Contents |
| --- | --- |
| Tables (6) | `categories`, `suppliers`, `warehouses`, `products`, `inventory`, `stock_movements` |
| Views (4) | `v_inventory_overview`, `v_low_stock_products`, `v_inventory_valuation`, `v_monthly_stock_activity` |
| Functions (6) | `stock_movement_sign`, `search_products`, `get_product_stock_history`, `get_warehouse_inventory`, `get_inventory_summary`, `adjust_inventory_stock` |
| Migration | `supabase/migrations/20261126160056_initial_schema.sql`. Version recorded on the hosted project as `20261126160056`; `supabase migration list` shows local = remote. |

Full column, constraint and index details are in `docs/DATABASE_SCHEMA.md`.

## 3. Record counts (verified on hosted)

| Table | Rows |
| --- | --- |
| categories | 8 |
| suppliers | 100 |
| warehouses | 5 |
| products | 5,000 |
| inventory | 25,000 |
| stock_movements | 100,000 |
| **Total** | **130,113** |

Per-table md5 fingerprints, which `tests/data_integrity.sql` also checks, are identical on local and hosted:

| Table | Fingerprint |
| --- | --- |
| categories | `9b0c478798e85f87a95e1f210d8612a5` |
| suppliers | `4b664eeec0facc134f4b5e455a170ade` |
| warehouses | `14582a70b0204d2aa11bafb26a97447b` |
| products | `d689383c91f8d74cfa48b6cbea0fc545` |
| inventory | `7dad933c2c5c21f67740638e106dd284` |
| stock_movements | `13eef8f0897ae1d861978c577fac4649` |

Two consecutive `supabase db reset --local` runs produced identical fingerprints.

## 4. Index inventory (hosted)

There are 13 indexes, all created by PRIMARY KEY or UNIQUE constraints:

| Table | Indexes |
| --- | --- |
| categories | `categories_pkey`, `categories_name_key` |
| suppliers | `suppliers_pkey`, `suppliers_name_key`, `suppliers_supplier_code_key` |
| warehouses | `warehouses_pkey`, `warehouses_name_key`, `warehouses_warehouse_code_key` |
| products | `products_pkey`, `products_sku_key` |
| inventory | `inventory_pkey`, `inventory_product_warehouse_key (product_id, warehouse_id)` |
| stock_movements | `stock_movements_pkey` |

None exists on:

- `stock_movements.product_id`, `.warehouse_id` or `.created_at`;
- `products.category_id`, `.supplier_id` or `.name`;
- `inventory.warehouse_id`.

The Supabase performance advisor lists the five unindexed foreign keys.

## 5. Test results

| File | Local | Hosted |
| --- | --- | --- |
| `tests/data_integrity.sql` | 36/36 PASS | 36/36 PASS |
| `tests/query_correctness.sql` | 39/39 PASS | 39/39 PASS |
| `tests/stock_management.sql` | 18/18 PASS | 18/18 PASS |

After `stock_management.sql` ran on the hosted project, the `inventory` and `stock_movements` fingerprints were unchanged, so all test changes were rolled back.

### Concurrency check (local only, outside the test files)

| Step | What happened |
| --- | --- |
| Session A | Called `adjust_inventory_stock(72, 1, 'sale', 50)` on a row with 64 available, then held the transaction for 3 s. |
| Session B | Started 1 s later with `sale 30`. |
| Wait | B blocked on the row lock until A committed. |
| Result | B then saw 14 available and was rejected with `P0001 Insufficient available stock`. Final quantity was 14, with no lost update. |
| Cleanup | The local database was reset afterwards. |

### Access model (hosted)

`SET ROLE anon` / `authenticated` produced `42501 permission denied` for:

- `select` on `products`;
- `select` on `v_inventory_overview`;
- `execute` of `search_products`;
- `execute` of `adjust_inventory_stock`.

## 6. Baseline queries verified

All 16 queries in `queries/baseline_queries.sql` were executed on the hosted project and returned the expected row counts:

| Query | Rows | Query | Rows |
| --- | --- | --- | --- |
| Q01 | 50 | Q09 | 24 |
| Q02 | 50 | Q10 | 8 |
| Q03 | 50 | Q11 | 25 |
| Q04 | 19 | Q12 | 20 |
| Q05 | 171 | Q13 | 50 |
| Q06 | 100 | Q14 | 50 |
| Q07 | 100 | Q15 | 50 |
| Q08 | 5 | Q16 | 50 |

Every statement in all five `queries/*.sql` files also ran without error locally.

## 7. Observed execution plans (hosted)

### Method

- **Tool:** `EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON)`, run 5 times per query through the Supabase SQL API on 2026-11-26.
- **Timings:** server-side execution time, with no network component.
- **"Median warm":** the median of runs 2–5.
- **Cache:** shared reads were 0 on every run, including the first. The whole 28 MB database sits in `shared_buffers` (224 MB), so these timings measure CPU and memory work, not disk I/O.

| Query (baseline file) | Median warm (ms) | First run (ms) | Shared hit blocks | Main plan shape |
| --- | --- | --- | --- | --- |
| Q09 monthly activity (SH7) | **1,984.9** | 1,945.9 | 1,400 | Parallel Seq Scan → Sort (external merge, disk) → GroupAggregate |
| Q11 supplier scorecard (IR10) | **916.3** | 906.3 | 99,080 | HashAggregate + 3 correlated SubPlans |
| IR9 category summary | **271.0** | 286.3 | 1,971 | Seq Scans, Hash/Merge Join, aggregates |
| Q10 Q1-2026 category activity (SH9) | **248.3** | 259.1 | 1,444 | Seq Scan (date_trunc filter) → Hash Join → Aggregate |
| Q16 global feed, offset 90,000 (PG6) | **130.7** | 129.5 | 1,444 | Seq Scan → Hash Joins → Sort → Limit |
| Q12 most active products (SH10) | **120.1** | 121.1 | 1,444 | Seq Scan → Hash Join → Aggregate → Sort |
| Q15 Tema history, offset 30,000 (PG3) | 31.2 | 31.6 | 1,308 | Seq Scan → Sort (external merge, 1,888 kB disk) → Limit |
| Q13 Tema history, page 1 (PG1) | 24.4 | 24.3 | 1,308 | Seq Scan → top-N Sort → Limit |
| Q02 search with stock totals (PS2) | 24.0 | 25.8 | 327 | Seq Scan products, aggregate over inventory |
| IR5 total valuation | 23.9 | 56.8 | 416 | Index Scan + Merge Join → Aggregate |
| SH5 December purchases | 18.9 | 19.2 | 1,446 | Seq Scan → Hash Joins → Sort |
| Q07 low-stock report (IR2) | 17.9 | 18.0 | 323 | Seq Scans → Hash Joins → Sort → Limit |
| Q06 Tema, March 2026 (SH4) | 17.6 | 17.5 | 1,443 | Seq Scan → Hash Join → Sort → Limit |
| Q05 product 1 at Tema, Q1 2026 (SH3) | 14.3 | 14.1 | 1,308 | Seq Scan → Sort |
| Q01 product search 'monitor' (PS1) | 13.4 | 97.1 | 138 | Seq Scan products (ILIKE) → Hash Joins → top-N Sort |
| Q03 product 1 latest 50 (SH1) | 12.0 | 11.8 | 1,309 | Seq Scan → Hash Join → top-N Sort → Limit |
| PG4 product 1, offset 3,000 | 10.6 | 10.8 | 1,308 | Seq Scan → Sort → Limit |
| Q04 product 72 full history (SH2) | 8.9 | 8.9 | 1,309 | Seq Scan → Sort |
| PS3 exact SKU lookup | 0.05 | 0.09 | 6 | Index Scan on `products_sku_key` |

The same harness ran locally (Docker on Apple silicon) and gave about half the hosted times, with the same plan shapes. For example, Q09 took 907 ms and Q11 754 ms locally.

### Plan excerpts (hosted, warm)

**Q03: latest 50 movements for product 1.** A full scan returns 3,236 matching rows to keep 50.

```
Limit (actual time=11.356..11.733 rows=50)
  ->  Sort  Sort Key: m.created_at DESC, m.id DESC  Sort Method: top-N heapsort  Memory: 38kB
        ->  Hash Join  Hash Cond: (m.warehouse_id = w.id)
              ->  Seq Scan on stock_movements m (actual rows=3236)
                    Filter: (product_id = 1)
                    Rows Removed by Filter: 96764
                    Buffers: shared hit=1308
Execution Time: 11.778 ms
```

**Q15: Tema history, offset 30,000.** All 32,004 Tema rows are sorted, the sort spills to disk, and 30,000 rows are discarded.

```
Limit (actual time=31.521..31.532 rows=50)
  Buffers: shared hit=1308, temp read=236 written=237
  ->  Sort (actual rows=30050)  Sort Key: created_at DESC, id DESC
        Sort Method: external merge  Disk: 1888kB
        ->  Seq Scan on stock_movements m (actual rows=32004)
              Filter: (warehouse_id = 2)   Rows Removed by Filter: 67996
Execution Time: 32.351 ms
```

**Q01: product search 'monitor'.** A sequential scan of 5,000 products: 135 blocks, 4,832 rows removed.

```
Seq Scan on products p (actual time=0.012..12.363 rows=168)
  Filter: (is_active AND ((name ~~* '%monitor%') OR (sku ~~* '%monitor%')))
  Rows Removed by Filter: 4832
Execution Time: 12.750 ms
```

**Q09: monthly activity.** The scan and sort finish in about 45 ms of the 1,983 ms total; the aggregation step accounts for the rest. A sort also spills to disk (`external merge`).

```
Finalize GroupAggregate (actual time=1094.041..1978.835 rows=24)
  ->  Gather Merge  Workers Launched: 1
        ->  Partial GroupAggregate (actual time=77.275..1042.716 rows=24 loops=2)
              ->  Sort (actual time=32.508..43.281 rows=50000 loops=2)
                    Sort Method: external merge  Disk: 1400kB
                    ->  Parallel Seq Scan on stock_movements m (actual time=0.016..20.752 rows=50000 loops=2)
Execution Time: 1983.363 ms
```

Supporting measurement (local, 100,000 rows):

| Expression | Time |
| --- | --- |
| `count(*) filter (where public.stock_movement_sign(movement_type) = 1)` | 155 ms |
| The same logic written as an inline `CASE` | 12 ms |

`stock_movement_sign` is a `LANGUAGE sql IMMUTABLE` function declared with `SET search_path = ''`. PostgreSQL does not inline SQL functions that have a `SET` clause, so each row pays a full function call. Q09 calls it three times per row. The `SET search_path` clause follows Supabase's own security linter guidance (`function_search_path_mutable`), so this cost comes from following a security best practice. It was not added deliberately as a bottleneck.

**Q11: supplier scorecard.** Correlated subqueries:

| SubPlan | Loops | Scans per loop | Buffers |
| --- | --- | --- | --- |
| SubPlan 1 (inventory value) | 93, once per active supplier | `products` | 26,793 |
| SubPlan 2 (12-month purchase count) | 25, once per output row | `stock_movements` (100,000 rows), 90,365 removed by filter | 36,075 |
| SubPlan 3 (last purchase) | 25, once per output row | `stock_movements` (100,000 rows) | 36,075 |

The query touches 99,080 buffers in total, against a single table of 1,308 pages.

## 8. Known limitations of the baseline

- No secondary indexes beyond constraint indexes (by design, see §4).
- Search uses `ILIKE '%term%'`, which no B-tree index can serve.
- History and pagination use `LIMIT/OFFSET` with `ORDER BY created_at DESC, id DESC`.
- Reports aggregate base tables at query time. There are no materialized views or summary tables.
- Q10 filters with `date_trunc('quarter', created_at at time zone 'UTC') = …`. This expression form cannot use a plain index on `created_at`.
- `stock_movement_sign` is not inlined; see §7.
- Free-tier `work_mem` (2.1 MB) makes sorts over about 30,000 movement rows spill to disk.
- Calling the PL/pgSQL functions under `EXPLAIN` shows only a `Function Scan`. The plain-SQL versions in `queries/` mirror their bodies for plan analysis.
- Inventory is valued at the current `unit_price` (no cost-price column). Inventory snapshots and movement history are **not reconciled**.
- Running `tests/stock_management.sql` consumes identity values from `stock_movements_id_seq` (sequences are not transactional). New ids after a test run are therefore not contiguous with 100,000. Data is unaffected.
- Concurrency is verified by a manual two-session check (§5), not by a test file.

## 9. Candidate areas for investigation

Ranked by measured baseline behaviour on the hosted project. These are problem statements, not solutions.

| # | Candidate | Baseline evidence | Why it is a good exercise |
| --- | --- | --- | --- |
| 1 | **Q09 monthly activity** (also affects `v_monthly_stock_activity`, Q10, IR9) | 1,985 ms. Scan and sort take about 45 ms; the rest is aggregation with 3 function calls per row. Sort spills to disk. | Large, clearly measurable effect. Involves function inlining rules and a security trade-off, with no index involved. |
| 2 | **Q11 supplier scorecard** | 916 ms, 99,080 buffer hits, correlated SubPlans re-scanning `stock_movements` 50 times | Shows query structure and aggregation placement. Results can be checked against the current output. |
| 3 | **Product and warehouse movement history** (Q03–Q06) | 9–18 ms each. Every query reads all 1,308 pages and removes 96–99% of rows by filter. | Classic access-path work on filter and sort columns. Small absolute times but a large rows-read-to-rows-returned ratio. |
| 4 | **Deep OFFSET pagination** (Q13–Q16) | Page 1: 24 ms. Offset 30,000: 31 ms with an on-disk sort. Global offset 90,000: 131 ms. | Cost grows with page depth. Pairs naturally with candidate 3. |
| 5 | **Date-range reporting with a non-sargable predicate** (Q10) | 248 ms; full scan plus function calls for one quarter of data | Combines predicate rewriting with candidates 1 and 3. |

### Weak or non-candidates (reported honestly)

- **Q01 product search:** 13 ms on a 5,000-row table (135 pages). A trigram index would change the plan, but the absolute saving is small at this catalog size. The first run after an idle period was 97 ms.
- **Q07 low-stock and Q08 valuation:** 18–24 ms. These scan `inventory` (25,000 rows) once with hash joins, which is reasonable for full-table reports.
- **PS3 exact SKU lookup:** already uses `products_sku_key` (0.05 ms).

## 10. Environmental limitations and how deployment was done

1. **CLI project creation failed.** `supabase projects create` in CLI 2.67.1 rejected every region (`must be one of [  ]`). The hosted project was therefore created with the official Supabase connector (Management API) in the Sika-Stable organization, after you chose the free organization and region (cost $0/month).
2. **Database password.** The project was created with a Supabase-generated database password that was never shown to the agent. No password exists in files, logs or Git. Reset it in **Project Settings → Database** if you need direct `psql` access.
3. **Deployment path.**
   - The schema was applied with the Supabase connector's `apply_migration`, which recorded version `20261126160056`. The local migration file carries that version.
   - The seed was executed as SQL through the connector, so the hosted `supabase_migrations.seed_files` table has no entry for `seed.sql`.
   - If `supabase db push --include-seed` is ever run against this project, the seed's guard stops it with a clear error (tables not empty). Nothing is duplicated.
   - `supabase link` and `supabase migration list` work without the password; the CLI uses a temporary login role.
4. **Warehouse capacity correction.** After the first hosted load, the five `warehouses.capacity` values were raised in `seed.sql`, because the original values implied more than 100% utilisation. The same 5-row update was applied to the hosted project. Hosted fingerprints were re-verified and match a fresh local seed exactly.
5. **Local stack.** Local validation used `supabase start` with Studio, Realtime, Storage, imgproxy, Mailpit, Edge Runtime, Logflare, Vector and Supavisor excluded, to save resources.
6. **Free plan.** The project pauses after inactivity and must be restored from the dashboard before use. Free compute is small, so hosted timings are roughly twice the local ones.

## 11. Deviations from the requested specification

| Request | What was built | Reason |
| --- | --- | --- |
| Create project with `supabase projects create` | Created with the Supabase connector | CLI 2.67.1 region bug (§10) |
| `supabase db push --include-seed --remote` | `apply_migration` plus SQL execution through the connector | No database password available to the agent. End state verified by schema and data fingerprints. |
| Suggested views and functions | All provided, plus the helper `stock_movement_sign` | Needed for one consistent definition of movement direction |
| "Inventory valuation" | Valued at `unit_price` (list price) | No cost-price column in the specified schema |
| Deliverables | `deliverables/outputs/` contains only `.gitkeep` | Keeps the empty directory in Git |
