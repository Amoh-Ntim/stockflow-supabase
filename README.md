# StockFlow: Supabase PostgreSQL inventory database

StockFlow is the inventory database of a fictional wholesale distributor that runs five warehouses in Ghana (Accra, Tema, Kumasi, Takoradi, Tamale). It covers the product catalog, suppliers, per-warehouse stock, two years of stock movements, reporting and transactional stock adjustments.

This repository is a reproducible, functional baseline intended for database performance investigation. It is correct and tested, but deliberately not tuned: only constraint indexes exist, reports aggregate at query time, and history uses OFFSET pagination.

All data is synthetic and deterministic. Every company, product and person is fictional.

## Business context

- 5,000 products in 8 categories, sourced from 100 suppliers.
- Every product is stocked in every warehouse: 25,000 inventory records.
- 100,000 stock movements: purchases, sales, transfers, adjustments and returns, from 2024-11-01 to 2026-10-31.
- Currency is GHS, stored as `numeric(12,2)`. The business time zone is Africa/Accra (UTC+0).

Requirements and definitions (available quantity, stock status, valuation) are in [`docs/SYSTEM_REQUIREMENTS.md`](docs/SYSTEM_REQUIREMENTS.md).

## Technology

| Component | Version / detail |
| --- | --- |
| Database | PostgreSQL 17 (Supabase) |
| Platform | Supabase hosted project `stockflow-inventory` (free plan, eu-west-1) |
| Tooling | Supabase CLI 2.67+, Docker Desktop for local development |
| Languages | SQL, PL/pgSQL |
| Frontend | None |

## Folder structure

```
stockflow-supabase/
├── supabase/
│   ├── config.toml                               # Supabase CLI config (seed: ./seed.sql)
│   ├── migrations/20261126160056_initial_schema.sql
│   └── seed.sql                                  # deterministic 130,113-row dataset
├── queries/
│   ├── product_search.sql
│   ├── inventory_reporting.sql
│   ├── stock_movement_history.sql
│   ├── pagination.sql
│   └── baseline_queries.sql                      # recording set Q01–Q16 with EXPLAIN versions
├── tests/
│   ├── data_integrity.sql                        # 36 checks, read-only
│   ├── query_correctness.sql                     # 39 checks, read-only
│   └── stock_management.sql                      # 18 checks, changes rolled back
├── docs/
│   ├── DATABASE_SCHEMA.md
│   ├── SYSTEM_REQUIREMENTS.md
│   ├── SETUP_GUIDE.md
│   └── PRACTICE_NOTES.md
├── deliverables/
│   ├── inputs/   (input 1.sql, input 2.sql, input 3.sql, input 4.md)
│   └── outputs/  (empty)
├── .gitignore
└── README.md
```

## Local setup

Requirements: Docker Desktop (running) and the Supabase CLI.

```bash
brew install supabase/tap/supabase      # or: brew upgrade supabase
cd stockflow-supabase

# Start a local stack. The -x list skips services this project does not need.
supabase start -x realtime,storage-api,imgproxy,mailpit,edge-runtime,logflare,vector,supavisor,studio

# Rebuild the local database from the migration and seed at any time
supabase db reset --local
```

`supabase start` applies the migration and seed on first start. A reset takes about a minute.

To run SQL locally without installing `psql`, use the database container:

```bash
docker exec -i supabase_db_stockflow-supabase psql -U postgres < tests/data_integrity.sql
```

Run `supabase stop` to stop the stack. Data is kept in a Docker volume until you run `supabase stop --no-backup`.

## Supabase CLI and hosted project

The repository is linked to the hosted project:

```bash
supabase login                                          # once per machine
supabase link --project-ref prdcwadmabpcxyscbbfk
supabase migration list                                 # local and remote history should match
```

Hosted project:

| Item | Value |
| --- | --- |
| Name | `stockflow-inventory` |
| Ref | `prdcwadmabpcxyscbbfk` |
| Organization | Sika-Stable |
| Dashboard | <https://supabase.com/dashboard/project/prdcwadmabpcxyscbbfk> |

### Deploying to a new, empty Supabase project

1. Create the project (dashboard or `supabase projects create`). Keep the database password in a password manager, not in this repository.
2. Link it: `supabase link --project-ref <ref>`.
3. Push schema and seed: `supabase db push --include-seed`.
   Or, without the CLI: paste `deliverables/inputs/input 1.sql` and then `input 2.sql` into the SQL Editor.
4. Run the three files in `tests/` in the SQL Editor (see below).

Never run `supabase db reset --linked` against a hosted project; it drops all data. The seed refuses to run if any StockFlow table already has rows, and it never deletes data.

## Seeding

`supabase/seed.sql` generates every row with set-based SQL (`generate_series`, fixed arrays, md5-based deterministic draws). It produces exactly:

| Table | Rows |
| --- | --- |
| categories | 8 |
| suppliers | 100 |
| warehouses | 5 |
| products | 5,000 |
| inventory | 25,000 |
| stock_movements | 100,000 |

It runs the load in one atomic block, sets identity sequences and runs `ANALYZE`.

Re-running it on a populated database raises: `StockFlow seed aborted: one or more tables already contain data`.

## Tests

Run each file as a whole in the Supabase SQL Editor, or locally via `docker exec … psql`. Each returns one row per check marked `PASS`, or raises an exception that names the failed checks.

| File | Checks | Data changes |
| --- | --- | --- |
| `tests/data_integrity.sql` | 36: counts, uniqueness, FKs, quantity rules, date window, numeric types, dataset fingerprints | none |
| `tests/query_correctness.sql` | 39: functions and views compared with independent reference queries | none |
| `tests/stock_management.sql` | 18: `adjust_inventory_stock` success, rejection and atomicity | always rolled back |

Current results: all 93 checks pass locally and on the hosted project.

## Views and functions

| Object | Description |
| --- | --- |
| `v_inventory_overview` | Inventory record + product/category/supplier/warehouse, available quantity, stock status, value |
| `v_low_stock_products` | Active products at or below the reorder level (low or out of stock) |
| `v_inventory_valuation` | Quantity and value per warehouse × category |
| `v_monthly_stock_activity` | Monthly movements, incoming, outgoing and net units per warehouse |
| `search_products(...)` | Name/SKU search, category/supplier/active filters, name or price sort, paging |
| `get_product_stock_history(...)` | Product history, newest first, warehouse/type/date filters, LIMIT/OFFSET |
| `get_warehouse_inventory(...)` | Warehouse stock list with status and category filters |
| `get_inventory_summary(p_warehouse_id)` | Headline totals for all warehouses or one |
| `adjust_inventory_stock(...)` | Validated, row-locked, atomic stock adjustment that records a movement |
| `stock_movement_sign(type)` | +1 incoming / −1 outgoing |

Examples:

```sql
select * from public.search_products('monitor');
select * from public.get_product_stock_history(1, p_warehouse_id => 2, p_from => '2026-01-01', p_to => '2026-04-01');
select * from public.get_inventory_summary();
select * from public.adjust_inventory_stock(72, 1, 'purchase', 25, 99.50, 'PO-EXAMPLE-0001');  -- changes data
```

## Access model

- Row-level security is enabled on all tables, with no policies.
- `anon` and `authenticated` have no privileges on tables, views, sequences or functions.
- Work is done through the SQL Editor (`postgres` role) or server-side with `service_role`.
- Role-based policies are planned for a later task.

## Documentation

| File | Contents |
| --- | --- |
| [`docs/DATABASE_SCHEMA.md`](docs/DATABASE_SCHEMA.md) | Tables, columns, constraints, indexes, ER diagram, data distribution |
| [`docs/SYSTEM_REQUIREMENTS.md`](docs/SYSTEM_REQUIREMENTS.md) | Business, integrity, reporting and performance-investigation requirements |
| [`docs/SETUP_GUIDE.md`](docs/SETUP_GUIDE.md) | Using the Supabase Dashboard, SQL Editor, tests and exports |
| [`docs/PRACTICE_NOTES.md`](docs/PRACTICE_NOTES.md) | Measured baseline: counts, indexes, plans, candidates, limitations |
