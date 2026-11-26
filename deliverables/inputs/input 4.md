# StockFlow: system requirements and database documentation

**Input 4 of 4.** This document goes with:

- `input 1.sql`: initial schema;
- `input 2.sql`: deterministic dataset;
- `input 3.sql`: baseline query collection.

Together, the four files reproduce the starting database on any compatible Supabase (PostgreSQL 17) project.

---

## 1. Business scenario

StockFlow is a fictional wholesale distributor of office, IT and facilities products. It sells to businesses across Ghana from five warehouses.

| Code | Warehouse | City | Capacity (units) |
| --- | --- | --- | --- |
| ACC-01 | Accra Central Distribution Centre | Accra | 1,600,000 |
| TEM-01 | Tema Port Logistics Hub | Tema | 2,000,000 |
| KSI-01 | Kumasi Regional Warehouse | Kumasi | 1,300,000 |
| TKD-01 | Takoradi Coastal Depot | Takoradi | 900,000 |
| TML-01 | Tamale Northern Depot | Tamale | 700,000 |

The company stocks 5,000 products in 8 categories from 100 suppliers. Two years of stock movements have accumulated. Search, history and reporting screens that were fast when the business was small have become slower, so a performance review is planned. That review must not change any result the system produces.

| Item | Value |
| --- | --- |
| Currency | GHS, two decimal places |
| Business time zone | Africa/Accra (UTC+0) |
| History window | 2024-11-01 to 2026-10-31 |

All data is synthetic and fictional.

## 2. Database architecture

Six tables in the `public` schema:

| Table | Purpose | Key relationships |
| --- | --- | --- |
| `categories` | Product categories | none |
| `suppliers` | Supplier master data (code, country, city, lead time, active flag) | none |
| `warehouses` | Warehouse master data (code, city, capacity, active flag) | none |
| `products` | Catalog: SKU, name, description, unit price, reorder level, active flag | → categories, → suppliers (RESTRICT) |
| `inventory` | Current stock per product per warehouse: quantity, reserved quantity | → products (CASCADE), → warehouses (RESTRICT); UNIQUE (product_id, warehouse_id) |
| `stock_movements` | Append-only movement history: type, quantity, unit cost, reference, notes, timestamp | → products, → warehouses (RESTRICT) |

```
categories 1 ──< products >── 1 suppliers
                    │
         ┌──────────┴──────────┐
         ▼                     ▼
     inventory          stock_movements
         ▲                     ▲
         └────── warehouses ───┘
```

Views (security invoker):

- `v_inventory_overview`
- `v_low_stock_products`
- `v_inventory_valuation`
- `v_monthly_stock_activity`

Functions (security invoker, fixed `search_path`):

- `stock_movement_sign`
- `search_products`
- `get_product_stock_history`
- `get_warehouse_inventory`
- `get_inventory_summary`
- `adjust_inventory_stock`

Indexes: only those created by PRIMARY KEY and UNIQUE constraints (13 in total).

## 3. Expected record counts

| Table | Rows |
| --- | --- |
| categories | 8 |
| suppliers | 100 |
| warehouses | 5 |
| products | 5,000 |
| inventory | 25,000 |
| stock_movements | 100,000 |
| **Total** | **130,113** |

Reference figures from the deterministic dataset:

| Figure | Value |
| --- | --- |
| Active products | 4,718 |
| Active suppliers | 93 |
| Inventory records by status | in stock 19,926, low stock 2,754, out of stock 2,320 |
| Units on hand / reserved / available | 4,648,213 / 464,729 / 4,183,484 |
| Total inventory value | GHS 11,298,893,140.97 |
| Movements by warehouse | TEM 32,004; ACC 28,128; KSI 21,917; TKD 11,006; TML 6,945 |
| Busiest product | id 1 (FUR-000001), 3,236 movements; median product 13 |

## 4. Existing functionality

| Capability | Provided by |
| --- | --- |
| Product search: partial, case-insensitive name or SKU; category, supplier and active filters; sort by name or price | `search_products`; queries PS1–PS6 |
| Warehouse inventory report with product, category and supplier details | `get_warehouse_inventory`, `v_inventory_overview`; IR1 |
| Low-stock and out-of-stock detection | `v_low_stock_products`, `get_inventory_summary`; IR2–IR4 |
| Inventory valuation: total, by warehouse, category and supplier | `v_inventory_valuation`, `get_inventory_summary`; IR5–IR8 |
| Category and supplier summaries | IR9, IR10 |
| Product movement history with warehouse, type and date filters, newest first, paginated | `get_product_stock_history`; SH1–SH3 |
| Warehouse and date-range history | SH4–SH6 |
| Monthly, warehouse and category activity; product movement frequency | `v_monthly_stock_activity`; SH7–SH11 |
| LIMIT/OFFSET pagination: shallow, moderate, deep | PG1–PG6 |
| Transactional stock adjustment | `adjust_inventory_stock` |

## 5. Definitions

| Term | Definition |
| --- | --- |
| On-hand quantity | `inventory.quantity`, including reserved units |
| Reserved quantity | `inventory.reserved_quantity`, at most the on-hand quantity |
| **Available quantity** | `quantity - reserved_quantity` |
| Out of stock | Available quantity = 0 (includes fully reserved records) |
| Low stock | 0 < available ≤ `products.reorder_level` |
| In stock | Available > `reorder_level` |
| Low-stock report | Active products only; includes low and out-of-stock records |
| **Inventory value** | Σ `quantity × unit_price` (on-hand units including reserved, current list price, inactive products included) |
| Incoming movement | `purchase`, `transfer_in`, `adjustment_in`, `return` (+1) |
| Outgoing movement | `sale`, `transfer_out`, `adjustment_out` (−1) |
| Movement quantity | Always > 0; direction from the type |
| Reporting month | Calendar month of `created_at` in UTC |
| Pagination order | `created_at DESC, id DESC` |

**Inventory vs. history.** The seeded inventory is a snapshot as of 2026-10-31, and the seeded movements are independent history. They are **not reconciled**. Adjustments made through `adjust_inventory_stock` update both tables together.

## 6. Stock adjustment rules (`adjust_inventory_stock`)

1. Required: product, warehouse, movement type, quantity.
2. The quantity must be greater than 0, the type must be one of the seven values, and the unit cost must be zero or more.
3. The product and warehouse must exist, and the warehouse must be active.
4. The inventory row is locked (`SELECT … FOR UPDATE`) before checking stock.
5. An outgoing quantity may not exceed the available quantity. Reserved units are protected.
6. The inventory update and the movement insert are atomic. Any error undoes both.
7. Unit cost defaults to the product's unit price. The reference number defaults to `MAN-<UTC timestamp>`.

## 7. Business and technical constraints

- **Integrity.** All primary, foreign, unique and check constraints stay in place. Money stays `numeric(12,2)`.
- **Security.**
  - Row-level security is enabled on every table.
  - `anon` and `authenticated` have no privileges.
  - Views are security invoker.
  - Functions are security invoker with an empty `search_path`.
  - Investigation runs through the Supabase SQL Editor.
- **Reproducibility.** Schema changes go into new migration files. The dataset is regenerated only by `input 2.sql` / `seed.sql`, which refuses to run on non-empty tables.
- **Performance work.**
  - Measure before and after with `EXPLAIN (ANALYZE, BUFFERS)` and the same parameters.
  - Add no unnecessary indexes or extensions.
  - Do not change planner settings.
  - Do not weaken constraints or security.

## 8. Correctness requirements

Any change to the database must keep all of the following true. Tests: `tests/data_integrity.sql`, `tests/query_correctness.sql`, `tests/stock_management.sql`.

1. The record counts in §3, and the dataset fingerprints checked by `tests/data_integrity.sql`.
2. Search returns exactly the products whose name or SKU contains the term (case-insensitive, wildcards literal), with the requested filters and ordering.
3. Valuation totals agree overall, by warehouse, by category and by supplier, with no double counting from joins.
4. Low-stock and out-of-stock results match the definitions in §5.
5. History is ordered `created_at DESC, id DESC`. Consecutive pages neither overlap nor skip rows.
6. Monthly reports account for all 100,000 movements: incoming + outgoing = total units.
7. Stock adjustments follow §6, including atomicity and protection of reserved stock.

## 9. Reproduction steps

1. Create an empty Supabase project (PostgreSQL 17).
2. In the SQL Editor, run `input 1.sql` (schema), then `input 2.sql` (dataset).
3. Run the three test files. All checks should report `PASS`.
4. Use `input 3.sql` for the baseline queries.
