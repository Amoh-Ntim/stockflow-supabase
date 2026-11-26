# StockFlow: system requirements

StockFlow is a fictional wholesale distributor of office, IT and facilities products. It runs five warehouses in Ghana and sells to businesses across the country. This document records what the inventory database must do, the rules its data must follow, and the constraints on future performance work.

All companies, products and people in the dataset are fictional.

---

## 1. Business context

| Item | Value |
| --- | --- |
| Company | StockFlow (fictional) |
| Currency | Ghanaian cedi (GHS), two decimal places |
| Business time zone | Africa/Accra (UTC+0, no daylight saving); timestamps are stored as `timestamptz` |
| Warehouses | Accra, Tema, Kumasi, Takoradi, Tamale |
| Catalog | 5,000 products in 8 categories from 100 suppliers |
| History | 24 months of stock movements (2024-11-01 to 2026-10-31) |

The database has grown over two years of operation. Reporting and search screens that were fast when the catalog was small are now noticeably slower. A performance review is planned, and it must not change what any query returns.

## 2. Functional requirements

### FR-1 Product catalog

- FR-1.1 Every product has a unique SKU, a name, a description, one category and one supplier.
- FR-1.2 Products have a GHS unit price greater than zero and a per-warehouse reorder level.
- FR-1.3 Products can be deactivated (`is_active = false`) instead of deleted. Inactive products keep their history.

### FR-2 Suppliers and categories

- FR-2.1 Suppliers have a unique name and a unique code (`SUP-0000`), a location and a typical lead time in days.
- FR-2.2 A category or supplier that still has products cannot be deleted.

### FR-3 Warehouse inventory

- FR-3.1 Every product has exactly one inventory record in every warehouse.
- FR-3.2 Each inventory record stores the on-hand quantity and the reserved quantity.
- FR-3.3 Users can list a warehouse's inventory with product, category and supplier details, filtered by stock status and category.

### FR-4 Product search

- FR-4.1 Case-insensitive partial match on product name or SKU.
- FR-4.2 Optional filters: category, supplier, active products only.
- FR-4.3 Sort by name or by unit price, ascending or descending, with paging.

### FR-5 Low-stock and out-of-stock monitoring

- FR-5.1 Identify active products whose available quantity in a warehouse is at or below the reorder level.
- FR-5.2 Identify inventory records with no available units.

### FR-6 Inventory valuation

- FR-6.1 Total inventory value.
- FR-6.2 Value by warehouse, by category and by supplier.

### FR-7 Stock movement history

- FR-7.1 Movement history for one product, newest first.
- FR-7.2 Movement history for one warehouse.
- FR-7.3 Filters: date range, movement type.
- FR-7.4 Paginated retrieval with a stable, deterministic order (`created_at`, then `id`).

### FR-8 Activity reporting

- FR-8.1 Monthly movement counts.
- FR-8.2 Monthly incoming and outgoing quantities.
- FR-8.3 Activity by warehouse and by category.
- FR-8.4 Product movement frequency (most and least active products).

### FR-9 Stock adjustments

- FR-9.1 A single database function applies one stock movement and records it.
- FR-9.2 The function validates arguments, rejects non-positive quantities and unknown movement types, and refuses outgoing movements larger than the available quantity.
- FR-9.3 The inventory update and the movement insert succeed or fail together.
- FR-9.4 Concurrent adjustments to the same product and warehouse must not lose updates or drive stock negative.

## 3. Definitions

| Term | Definition |
| --- | --- |
| On-hand quantity | `inventory.quantity`: units physically in the warehouse, including reserved units. |
| Reserved quantity | `inventory.reserved_quantity`: units allocated to open orders. Never more than the on-hand quantity. |
| Available quantity | `quantity - reserved_quantity`. Used for every stock status decision and for outgoing stock checks. |
| Out of stock | Inventory record with available quantity `0`. This includes records where every on-hand unit is reserved. |
| Low stock | Inventory record with `0 < available quantity <= products.reorder_level`. |
| In stock | Inventory record with available quantity greater than the reorder level. |
| Low-stock report | Active products only. It includes both low-stock and out-of-stock records. |
| Inventory value | `inventory.quantity * products.unit_price`, summed. Valued at the current list price, using on-hand units including reserved units. Inactive products are included. |
| Incoming movement | `purchase`, `transfer_in`, `adjustment_in`, `return` (sign +1). |
| Outgoing movement | `sale`, `transfer_out`, `adjustment_out` (sign −1). |
| Movement quantity | Always positive. Direction comes from the movement type (`public.stock_movement_sign`). |
| Reporting month | Calendar month of `created_at` in UTC. |

### Inventory snapshot and movement history

The seeded `inventory` table is a stock snapshot as of 2026-10-31. The seeded `stock_movements` table is independent historical activity. **They are not reconciled.** Summing a product's movements does not reproduce its current quantity. New movements recorded through `adjust_inventory_stock` do keep both tables consistent from that point on.

## 4. Data integrity requirements

| ID | Rule | Enforced by |
| --- | --- | --- |
| DI-1 | SKUs, supplier codes, and category, supplier and warehouse names are unique | UNIQUE constraints |
| DI-2 | One inventory record per product and warehouse | `inventory_product_warehouse_key` |
| DI-3 | Quantities are non-negative and reserved quantity is at most the on-hand quantity | CHECK constraints |
| DI-4 | Movement quantity is greater than zero; unit cost is zero or more | CHECK constraints |
| DI-5 | Movement type is one of the seven defined values | CHECK constraint |
| DI-6 | All foreign keys are valid | FOREIGN KEY constraints |
| DI-7 | Money uses `numeric(12,2)`, never floating point | Column types |
| DI-8 | Movement history is never deleted together with a product | `ON DELETE RESTRICT` |
| DI-9 | `updated_at` is never earlier than `created_at` | CHECK constraints |

## 5. Reporting requirements

- R-1 Reports are calculated from the relational tables at query time and always reflect committed data.
- R-2 Aggregates must not double count. Joins that could multiply rows must be aggregated at the right level.
- R-3 Valuation totals must agree whether summed by warehouse, by category, by supplier or overall.
- R-4 Paginated results must be deterministic. Consecutive pages must not overlap or skip rows.

## 6. Security requirements (baseline)

- S-1 Row-level security is enabled on every application table.
- S-2 The public API roles (`anon`, `authenticated`) have no table, view or function privileges. There are no permissive policies.
- S-3 Views use `security_invoker` so they cannot bypass row-level security.
- S-4 Functions are `SECURITY INVOKER` with a fixed empty `search_path`.
- S-5 Investigation runs through the Supabase SQL Editor (`postgres` role).
- S-6 Role-based access policies are out of scope for the baseline and planned for a later task.

## 7. Performance investigation constraints

These rules apply to the planned optimization exercise.

- P-1 **Preserve behaviour.** Every view, function and baseline query must return the same rows, in the same order where an order is defined, before and after a change. `tests/` must still pass.
- P-2 **Measure first.** Changes are justified by `EXPLAIN (ANALYZE, BUFFERS)` output from the baseline queries in `queries/baseline_queries.sql`, run with the same parameters before and after.
- P-3 **No unnecessary indexes.** Add an index only when a measured plan shows a benefit for a documented query. Each index costs write overhead and storage on `stock_movements` and `inventory`.
- P-4 **No new dependencies** unless they are justified. Extensions such as `pg_trgm` are acceptable only if a measured search problem needs them.
- P-5 **Integrity stays.** Constraints and their indexes are not removed or weakened.
- P-6 **No planner tricks.** Do not change planner settings (`enable_seqscan` and similar) to change plans.
- P-7 **Security stays.** Row-level security and revoked privileges remain in place.
- P-8 **Reproducible.** Schema changes are delivered as new migration files. The seed stays deterministic.

## 8. Future tasks this schema anticipates

- Role-based row-level security policies (for example per-warehouse staff).
- Transaction management around multi-row operations such as transfers between warehouses.
- Database automation (for example `updated_at` triggers and low-stock alerts).
- Audit logging of inventory and price changes.

The baseline deliberately leaves these unimplemented.
