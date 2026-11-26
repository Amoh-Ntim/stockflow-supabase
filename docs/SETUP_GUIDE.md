# StockFlow: setup guide (Supabase Dashboard)

This guide covers working with the hosted StockFlow database in the Supabase Dashboard: finding the project, inspecting the schema, running the baseline queries and running the tests.

| Item | Value |
| --- | --- |
| Project name | `stockflow-inventory` |
| Project ref | `prdcwadmabpcxyscbbfk` |
| Organization | Sika-Stable (free plan) |
| Region | West EU (Ireland), `eu-west-1` |
| Dashboard | <https://supabase.com/dashboard/project/prdcwadmabpcxyscbbfk> |

> Free-plan projects are paused after a period of inactivity. If the dashboard shows the project as paused, choose **Restore project** and wait for it to become healthy before running queries.

---

## 1. Open the project

1. Sign in at <https://supabase.com/dashboard>.
2. Choose the **Sika-Stable** organization, then **stockflow-inventory**.
   Or open the dashboard link above directly.

## 2. Inspect tables and relationships

- **Table Editor** (left sidebar, grid icon) lists the six tables in the `public` schema:
  - `categories`
  - `suppliers`
  - `warehouses`
  - `products`
  - `inventory`
  - `stock_movements`

  Select a table to browse rows. Each table shows an "RLS enabled" badge with no policies. That is expected; see the access model in `README.md`.
- **Database → Schema Visualizer** shows the tables and foreign keys as a diagram. Select the `public` schema.
- **Database → Tables** shows columns, types and constraints.
- **Database → Indexes** lists the existing indexes. Only primary-key and unique-constraint indexes exist in the baseline.
- **Database → Functions** lists:
  - `search_products`
  - `get_product_stock_history`
  - `get_warehouse_inventory`
  - `get_inventory_summary`
  - `adjust_inventory_stock`
  - `stock_movement_sign`

The four views (`v_inventory_overview`, `v_low_stock_products`, `v_inventory_valuation`, `v_monthly_stock_activity`) appear in the Table Editor below the tables.

## 3. Open the SQL Editor

1. Select **SQL Editor** in the left sidebar.
2. Select **+ New query** (or the `+` tab).
3. Paste SQL and select **Run**, or press **⌘ Enter**.
   - With text selected, **Run** executes only the selection. Use this to run one query at a time from a longer file.
   - Without a selection, the whole tab runs, and the results pane shows the result of the **last** statement.
4. Optionally rename the tab (⋯ → Rename) and save it under **Private** or **Shared** snippets so it is available for later sessions.

## 4. Run the baseline queries

The baseline queries live in `queries/`. `queries/baseline_queries.sql` is the recording-friendly collection. It uses fixed product, warehouse and search values from the seeded dataset, so nothing has to be looked up during a session.

1. Open `queries/baseline_queries.sql` in VS Code and copy one numbered query (from its `-- Q..` header to the semicolon).
2. Paste it into a SQL Editor tab, select it and run it.
3. To see the execution plan, run the `EXPLAIN (ANALYZE, BUFFERS)` version that follows each query in the file.
   - The plan appears as text rows in the results pane.
   - Run each EXPLAIN three to five times. The first run often reads from disk (`shared read=`); later runs hit the cache (`shared hit=`).
   - Compare warm-cache timings.
4. The other files in `queries/` (`product_search.sql`, `inventory_reporting.sql`, `stock_movement_history.sql`, `pagination.sql`) hold the fuller sets of each query type.

Notes:

- `EXPLAIN ANALYZE` actually executes the query. All baseline queries are read-only `SELECT`s.
- Calling a PL/pgSQL function such as `search_products()` under `EXPLAIN` shows only a `Function Scan`. For plan investigation, use the plain SQL versions in `queries/`, which match the function bodies.

## 5. Run the validation tests

The tests are in `tests/`. Run each file **as a whole** (no selection) in its own SQL Editor tab.

| File | What it checks | Changes data? |
| --- | --- | --- |
| `tests/data_integrity.sql` | Record counts, uniqueness, foreign keys, quantity rules, date window, numeric types, dataset fingerprints | No |
| `tests/query_correctness.sql` | Search, filters, valuation, low and out of stock, history ordering, pagination, monthly reporting against independent reference queries | No |
| `tests/stock_management.sql` | `adjust_inventory_stock` success and failure cases, movement creation, atomicity | Runs changes, then rolls them back |

- **Pass:** the results pane shows one row per check, all marked `PASS`.
- **Fail:** the editor shows an error whose message names the failed checks.

`stock_management.sql` performs its changes inside a block that always rolls back. It ends by confirming that inventory and movement counts match the seeded baseline.

The tests create a temporary table, `sf_test_results`, that disappears when the session ends.

## 6. Save or export results

- **Download results:** after a query runs, use the results pane's export button (**Export → Download CSV**, or **Copy as Markdown/JSON** where available) to save the grid.
- **Execution plans:** run the `EXPLAIN` query, then export the result as CSV or copy it. The plan text is one column with one row per plan line.
- **Saved snippets:** keep before/after versions of a query as separate saved snippets with clear names, for example `Q3 baseline` and `Q3 after`.
- **Query Performance report:** **Database → Query Performance** (or **Reports → Query performance**) shows aggregated statistics from `pg_stat_statements` for queries that have run on the project.

## 7. Local development (optional)

To recreate the database locally with Docker and the Supabase CLI, see `README.md` → *Local setup*. A local reset rebuilds the schema and seed in about a minute and does not touch the hosted project.
