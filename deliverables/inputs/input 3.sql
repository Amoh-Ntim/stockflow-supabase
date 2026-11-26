-- =============================================================================
-- StockFlow: baseline query collection (input 3 of 4)
-- -----------------------------------------------------------------------------
-- Contents
--   Part A  queries/product_search.sql          PS1-PS7  product search
--   Part B  queries/inventory_reporting.sql     IR1-IR11 inventory, low stock, valuation
--   Part C  queries/stock_movement_history.sql  SH1-SH12 history and activity reporting
--   Part D  queries/pagination.sql              PG1-PG7  LIMIT/OFFSET pagination
--   Part E  queries/baseline_queries.sql        Q01-Q16  recording set with EXPLAIN versions
--
-- Every query uses real values from the deterministic dataset (input 2.sql).
-- All statements are read-only and run in the Supabase SQL Editor. Run them one
-- at a time: select the statement, then Run. No psql meta-commands are used.
-- =============================================================================



-- #############################################################################
-- Part A: queries/product_search.sql
-- #############################################################################

-- =============================================================================
-- StockFlow baseline queries: product search
-- -----------------------------------------------------------------------------
-- Run one query at a time in the Supabase SQL Editor (select it, then Run).
-- All values are real rows from the deterministic seed.
--   'monitor'   -> 188 products match on name or SKU (168 active)
--   'desk'      -> 198 products match (186 active)
--   ACC-000417  -> Corvan Cable Management Kit Black
--   category 8  -> Appliances; supplier 15 -> Oakhaven Trading Ltd (123 products)
-- =============================================================================


-- PS1. Partial, case-insensitive name/SKU search, active products, sorted by name
select
    p.id,
    p.sku,
    p.name,
    c.name  as category,
    s.name  as supplier,
    p.unit_price
from public.products p
join public.categories c on c.id = p.category_id
join public.suppliers  s on s.id = p.supplier_id
where (p.name ilike '%monitor%' or p.sku ilike '%monitor%')
  and p.is_active
order by p.name, p.id
limit 50;


-- PS2. Search with stock totals across all warehouses (same SQL as public.search_products)
select
    p.id,
    p.sku,
    p.name,
    c.name                              as category,
    s.name                              as supplier,
    p.unit_price,
    p.reorder_level,
    coalesce(st.total_quantity, 0)      as total_quantity,
    coalesce(st.total_available, 0)     as total_available
from public.products p
join public.categories c on c.id = p.category_id
join public.suppliers  s on s.id = p.supplier_id
left join (
    select i.product_id,
           sum(i.quantity)                       as total_quantity,
           sum(i.quantity - i.reserved_quantity) as total_available
    from public.inventory i
    group by i.product_id
) st on st.product_id = p.id
where (p.name ilike '%desk%' or p.sku ilike '%desk%')
  and p.is_active
order by p.name, p.id
limit 50;


-- PS3. Exact SKU lookup
select p.*, c.name as category, s.name as supplier
from public.products p
join public.categories c on c.id = p.category_id
join public.suppliers  s on s.id = p.supplier_id
where p.sku = 'ACC-000417';


-- PS4. Partial SKU search (case-insensitive)
select p.id, p.sku, p.name, p.unit_price, p.is_active
from public.products p
where p.sku ilike '%ele-0012%'
order by p.sku;


-- PS5. Category-filtered search, most expensive first
select p.id, p.sku, p.name, p.unit_price
from public.products p
where p.category_id = 8
  and (p.name ilike '%pro%' or p.sku ilike '%pro%')
  and p.is_active
order by p.unit_price desc, p.id
limit 25;


-- PS6. Supplier-filtered catalog including inactive products, cheapest first
select p.id, p.sku, p.name, c.name as category, p.unit_price, p.is_active
from public.products p
join public.categories c on c.id = p.category_id
where p.supplier_id = 15
order by p.unit_price asc, p.id
limit 50;


-- PS7. The same searches through the function (results only; EXPLAIN shows a Function Scan)
select * from public.search_products('monitor');
select * from public.search_products('desk', p_sort_by => 'price', p_sort_direction => 'desc');
select * from public.search_products('pro', p_category_id => 8, p_sort_by => 'price', p_sort_direction => 'desc', p_limit => 25);
select * from public.search_products(null, p_supplier_id => 15, p_active_only => false, p_sort_by => 'price');


-- #############################################################################
-- Part B: queries/inventory_reporting.sql
-- #############################################################################

-- =============================================================================
-- StockFlow baseline queries: inventory reporting and valuation
-- -----------------------------------------------------------------------------
-- Run one query at a time in the Supabase SQL Editor.
-- Definitions (see docs/SYSTEM_REQUIREMENTS.md):
--   available quantity = quantity - reserved_quantity
--   low stock          = 0 < available <= reorder_level
--   out of stock       = available = 0
--   inventory value    = quantity * unit_price  (GHS)
-- Warehouse 2 = Tema Port Logistics Hub (TEM-01).
-- =============================================================================


-- IR1. Warehouse inventory report: Tema, low and out-of-stock lines first
select
    o.sku,
    o.product_name,
    o.category_name,
    o.supplier_name,
    o.quantity,
    o.reserved_quantity,
    o.available_quantity,
    o.reorder_level,
    o.stock_status,
    o.inventory_value
from public.v_inventory_overview o
where o.warehouse_id = 2
order by
    case o.stock_status when 'out_of_stock' then 0 when 'low_stock' then 1 else 2 end,
    o.product_name,
    o.product_id
limit 100;


-- IR2. Low-stock report, all warehouses, largest shortfall first (active products)
select
    i.id                                    as inventory_id,
    w.warehouse_code,
    p.sku,
    p.name                                  as product_name,
    c.name                                  as category,
    s.name                                  as supplier,
    s.lead_time_days,
    p.reorder_level,
    i.quantity,
    i.reserved_quantity,
    i.quantity - i.reserved_quantity        as available_quantity,
    p.reorder_level - (i.quantity - i.reserved_quantity) as shortfall
from public.inventory i
join public.products   p on p.id = i.product_id
join public.categories c on c.id = p.category_id
join public.suppliers  s on s.id = p.supplier_id
join public.warehouses w on w.id = i.warehouse_id
where p.is_active
  and i.quantity - i.reserved_quantity <= p.reorder_level
order by shortfall desc, w.warehouse_code, p.sku
limit 100;


-- IR3. Low-stock and out-of-stock counts per warehouse (active products)
select
    w.warehouse_code,
    w.name,
    count(*) filter (where i.quantity - i.reserved_quantity = 0)                   as out_of_stock,
    count(*) filter (where i.quantity - i.reserved_quantity between 1 and p.reorder_level) as low_stock,
    count(*)                                                                         as inventory_records
from public.inventory i
join public.products   p on p.id = i.product_id
join public.warehouses w on w.id = i.warehouse_id
where p.is_active
group by w.id, w.warehouse_code, w.name
order by w.id;


-- IR4. Products out of stock in every warehouse (no available units anywhere)
select p.id, p.sku, p.name, p.is_active
from public.products p
join public.inventory i on i.product_id = p.id
group by p.id, p.sku, p.name, p.is_active
having sum(i.quantity - i.reserved_quantity) = 0
order by p.sku;


-- IR5. Total inventory value and stock headline (same figures as get_inventory_summary())
select
    count(distinct i.product_id)                     as products,
    sum(i.quantity)                                  as total_quantity,
    sum(i.reserved_quantity)                         as total_reserved,
    sum(i.quantity - i.reserved_quantity)            as total_available,
    sum(i.quantity * p.unit_price)::numeric(16,2)    as total_inventory_value
from public.inventory i
join public.products p on p.id = i.product_id;


-- IR6. Inventory value by warehouse
select
    w.warehouse_code,
    w.name,
    sum(i.quantity)                               as total_quantity,
    sum(i.quantity * p.unit_price)::numeric(16,2) as inventory_value,
    round(100.0 * sum(i.quantity) / w.capacity, 1) as capacity_used_pct
from public.inventory i
join public.products   p on p.id = i.product_id
join public.warehouses w on w.id = i.warehouse_id
group by w.id, w.warehouse_code, w.name, w.capacity
order by inventory_value desc;


-- IR7. Inventory value by category
select
    c.name                                         as category,
    count(distinct p.id)                           as products,
    sum(i.quantity)                                as total_quantity,
    sum(i.quantity * p.unit_price)::numeric(16,2)  as inventory_value
from public.inventory i
join public.products   p on p.id = i.product_id
join public.categories c on c.id = p.category_id
group by c.id, c.name
order by inventory_value desc;


-- IR8. Inventory value by supplier (top 20)
select
    s.supplier_code,
    s.name                                         as supplier,
    s.country,
    count(distinct p.id)                           as products,
    sum(i.quantity * p.unit_price)::numeric(16,2)  as inventory_value
from public.inventory i
join public.products  p on p.id = i.product_id
join public.suppliers s on s.id = p.supplier_id
group by s.id, s.supplier_code, s.name, s.country
order by inventory_value desc
limit 20;


-- IR9. Category summary: stock, value, reorder lines and 12-month movement volume
-- Inventory is aggregated per category before joining movement totals, so no
-- row multiplication occurs.
select
    c.name                                          as category,
    inv.products,
    inv.total_quantity,
    inv.inventory_value,
    inv.reorder_lines,
    coalesce(mv.movements_12m, 0)                   as movements_12m,
    coalesce(mv.units_out_12m, 0)                   as units_out_12m
from public.categories c
join (
    select p.category_id,
           count(distinct p.id)                                         as products,
           sum(i.quantity)                                              as total_quantity,
           sum(i.quantity * p.unit_price)::numeric(16,2)                as inventory_value,
           count(*) filter (where p.is_active and i.quantity - i.reserved_quantity <= p.reorder_level) as reorder_lines
    from public.inventory i
    join public.products p on p.id = i.product_id
    group by p.category_id
) inv on inv.category_id = c.id
left join (
    select p.category_id,
           count(*)                                                                   as movements_12m,
           sum(m.quantity) filter (where public.stock_movement_sign(m.movement_type) = -1) as units_out_12m
    from public.stock_movements m
    join public.products p on p.id = m.product_id
    where m.created_at >= timestamptz '2025-11-01 00:00:00+00'
      and m.created_at <  timestamptz '2026-11-01 00:00:00+00'
    group by p.category_id
) mv on mv.category_id = c.id
order by inv.inventory_value desc;


-- IR10. Supplier scorecard: catalog size, stock value and recent activity
select
    s.supplier_code,
    s.name,
    s.country,
    s.lead_time_days,
    count(p.id)                                                     as products,
    (select coalesce(sum(i.quantity * p2.unit_price), 0)::numeric(16,2)
       from public.inventory i
       join public.products p2 on p2.id = i.product_id
      where p2.supplier_id = s.id)                                  as inventory_value,
    (select count(*)
       from public.stock_movements m
       join public.products p3 on p3.id = m.product_id
      where p3.supplier_id = s.id
        and m.movement_type = 'purchase'
        and m.created_at >= timestamptz '2025-11-01 00:00:00+00')   as purchase_orders_12m,
    (select max(m.created_at)
       from public.stock_movements m
       join public.products p4 on p4.id = m.product_id
      where p4.supplier_id = s.id
        and m.movement_type = 'purchase')                           as last_purchase_at
from public.suppliers s
left join public.products p on p.supplier_id = s.id
where s.is_active
group by s.id, s.supplier_code, s.name, s.country, s.lead_time_days
order by inventory_value desc
limit 25;


-- IR11. Views and functions (results only)
select * from public.get_inventory_summary();
select * from public.get_inventory_summary(2);
select * from public.get_warehouse_inventory(2, 'low_stock');
select * from public.v_inventory_valuation order by warehouse_id, category_id;
select * from public.v_low_stock_products order by shortfall desc limit 50;


-- #############################################################################
-- Part C: queries/stock_movement_history.sql
-- #############################################################################

-- =============================================================================
-- StockFlow baseline queries: stock movement history and activity reporting
-- -----------------------------------------------------------------------------
-- Run one query at a time in the Supabase SQL Editor.
-- Fixed values from the seed:
--   product 1  = FUR-000001 Meridia Dual Monitor Arm Ash  (3,236 movements, busiest product)
--   product 72 = ELE-000072 Northvale Portable Projector Pro (19 movements, typical product)
--   warehouse 1 = Accra (ACC-01), warehouse 2 = Tema (TEM-01, 32,004 movements)
-- History window: 2024-11-01 .. 2026-10-31 (UTC)
-- =============================================================================


-- SH1. Latest 50 movements for the busiest product (same SQL as get_product_stock_history)
select
    m.id,
    m.created_at,
    w.warehouse_code,
    m.movement_type,
    m.quantity,
    m.quantity * public.stock_movement_sign(m.movement_type) as signed_quantity,
    m.unit_cost,
    m.reference_number,
    m.notes
from public.stock_movements m
join public.warehouses w on w.id = m.warehouse_id
where m.product_id = 1
order by m.created_at desc, m.id desc
limit 50;


-- SH2. Full history for a typical product
select m.id, m.created_at, w.warehouse_code, m.movement_type, m.quantity, m.reference_number
from public.stock_movements m
join public.warehouses w on w.id = m.warehouse_id
where m.product_id = 72
order by m.created_at desc, m.id desc;


-- SH3. One product in one warehouse within a date range (Q1 2026)
select m.id, m.created_at, m.movement_type, m.quantity, m.unit_cost, m.reference_number
from public.stock_movements m
where m.product_id = 1
  and m.warehouse_id = 2
  and m.created_at >= timestamptz '2026-01-01 00:00:00+00'
  and m.created_at <  timestamptz '2026-04-01 00:00:00+00'
order by m.created_at desc, m.id desc;


-- SH4. Warehouse history: latest 100 movements at Tema in March 2026
select
    m.id,
    m.created_at,
    p.sku,
    p.name        as product_name,
    m.movement_type,
    m.quantity,
    m.reference_number
from public.stock_movements m
join public.products p on p.id = m.product_id
where m.warehouse_id = 2
  and m.created_at >= timestamptz '2026-03-01 00:00:00+00'
  and m.created_at <  timestamptz '2026-04-01 00:00:00+00'
order by m.created_at desc, m.id desc
limit 100;


-- SH5. Date-range + movement-type filter: purchases received in December 2025, all warehouses
select
    m.created_at,
    w.warehouse_code,
    p.sku,
    p.name                         as product_name,
    s.name                         as supplier,
    m.quantity,
    m.unit_cost,
    (m.quantity * m.unit_cost)::numeric(14,2) as line_value,
    m.reference_number
from public.stock_movements m
join public.products   p on p.id = m.product_id
join public.suppliers  s on s.id = p.supplier_id
join public.warehouses w on w.id = m.warehouse_id
where m.movement_type = 'purchase'
  and m.created_at >= timestamptz '2025-12-01 00:00:00+00'
  and m.created_at <  timestamptz '2026-01-01 00:00:00+00'
order by m.created_at, m.id;


-- SH6. Movement-type filter: customer returns at Accra during 2025
select m.created_at, p.sku, p.name as product_name, m.quantity, m.notes, m.reference_number
from public.stock_movements m
join public.products p on p.id = m.product_id
where m.warehouse_id = 1
  and m.movement_type = 'return'
  and m.created_at >= timestamptz '2025-01-01 00:00:00+00'
  and m.created_at <  timestamptz '2026-01-01 00:00:00+00'
order by m.created_at desc, m.id desc;


-- SH7. Monthly activity, all warehouses combined (incoming vs outgoing)
select
    date_trunc('month', m.created_at at time zone 'UTC')::date                                     as month,
    count(*)                                                                                       as movements,
    sum(m.quantity) filter (where public.stock_movement_sign(m.movement_type) = 1)                 as units_in,
    sum(m.quantity) filter (where public.stock_movement_sign(m.movement_type) = -1)                as units_out,
    sum(m.quantity * public.stock_movement_sign(m.movement_type))                                  as net_units
from public.stock_movements m
group by 1
order by 1;


-- SH8. Monthly warehouse activity for 2026 (view)
select *
from public.v_monthly_stock_activity
where activity_month >= date '2026-01-01'
order by activity_month, warehouse_id;


-- SH9. Category activity for Q1 2026
select
    c.name                                                                              as category,
    count(*)                                                                            as movements,
    sum(m.quantity) filter (where public.stock_movement_sign(m.movement_type) = 1)      as units_in,
    sum(m.quantity) filter (where public.stock_movement_sign(m.movement_type) = -1)     as units_out,
    sum(m.quantity * m.unit_cost)::numeric(16,2)                                        as movement_value
from public.stock_movements m
join public.products   p on p.id = m.product_id
join public.categories c on c.id = p.category_id
where date_trunc('quarter', m.created_at at time zone 'UTC') = timestamp '2026-01-01 00:00:00'
group by c.id, c.name
order by movements desc;


-- SH10. Product movement frequency: 20 most active products in the last 12 months
select
    p.id,
    p.sku,
    p.name,
    c.name                                   as category,
    count(*)                                 as movements,
    count(distinct m.warehouse_id)           as warehouses,
    max(m.created_at)                        as last_movement_at
from public.stock_movements m
join public.products   p on p.id = m.product_id
join public.categories c on c.id = p.category_id
where m.created_at >= timestamptz '2025-11-01 00:00:00+00'
group by p.id, p.sku, p.name, c.name
order by movements desc, p.id
limit 20;


-- SH11. Slow movers: active products with the fewest movements in the last 12 months
select
    p.id,
    p.sku,
    p.name,
    count(m.id)        as movements_12m
from public.products p
left join public.stock_movements m
       on m.product_id = p.id
      and m.created_at >= timestamptz '2025-11-01 00:00:00+00'
where p.is_active
group by p.id, p.sku, p.name
order by movements_12m, p.id
limit 20;


-- SH12. Function calls (results only)
select * from public.get_product_stock_history(1);
select * from public.get_product_stock_history(1, p_warehouse_id => 2, p_from => '2026-01-01', p_to => '2026-04-01');
select * from public.get_product_stock_history(72, p_movement_type => 'sale');


-- #############################################################################
-- Part D: queries/pagination.sql
-- #############################################################################

-- =============================================================================
-- StockFlow baseline queries: LIMIT/OFFSET pagination
-- -----------------------------------------------------------------------------
-- All pages use a deterministic order: created_at DESC, id DESC.
-- Page size 50.
--   Warehouse 2 (Tema) has 32,004 movements  -> 641 pages
--   Product 1 (FUR-000001) has 3,236 movements -> 65 pages
--   All movements: 100,000                    -> 2,000 pages
-- =============================================================================


-- PG1. Warehouse history, first page (page 1)
select m.id, m.created_at, m.product_id, m.movement_type, m.quantity, m.reference_number
from public.stock_movements m
where m.warehouse_id = 2
order by m.created_at desc, m.id desc
limit 50 offset 0;


-- PG2. Warehouse history, moderately deep page (page 101)
select m.id, m.created_at, m.product_id, m.movement_type, m.quantity, m.reference_number
from public.stock_movements m
where m.warehouse_id = 2
order by m.created_at desc, m.id desc
limit 50 offset 5000;


-- PG3. Warehouse history, deep page (page 601)
select m.id, m.created_at, m.product_id, m.movement_type, m.quantity, m.reference_number
from public.stock_movements m
where m.warehouse_id = 2
order by m.created_at desc, m.id desc
limit 50 offset 30000;


-- PG4. Product history, deep page (page 61 of 65)
select m.id, m.created_at, m.warehouse_id, m.movement_type, m.quantity, m.reference_number
from public.stock_movements m
where m.product_id = 1
order by m.created_at desc, m.id desc
limit 50 offset 3000;


-- PG5. Global activity feed with product names, first page
select m.id, m.created_at, w.warehouse_code, p.sku, p.name as product_name, m.movement_type, m.quantity
from public.stock_movements m
join public.products   p on p.id = m.product_id
join public.warehouses w on w.id = m.warehouse_id
order by m.created_at desc, m.id desc
limit 50 offset 0;


-- PG6. Global activity feed with product names, deep page (page 1,801)
select m.id, m.created_at, w.warehouse_code, p.sku, p.name as product_name, m.movement_type, m.quantity
from public.stock_movements m
join public.products   p on p.id = m.product_id
join public.warehouses w on w.id = m.warehouse_id
order by m.created_at desc, m.id desc
limit 50 offset 90000;


-- PG7. Same pagination through the function (results only)
select * from public.get_product_stock_history(1, p_limit => 50, p_offset => 0);
select * from public.get_product_stock_history(1, p_limit => 50, p_offset => 3000);


-- #############################################################################
-- Part E: queries/baseline_queries.sql
-- #############################################################################

-- =============================================================================
-- StockFlow: baseline query collection (recording set)
-- -----------------------------------------------------------------------------
-- Representative queries from product_search.sql, inventory_reporting.sql,
-- stock_movement_history.sql and pagination.sql.
--
-- How to use in the Supabase SQL Editor
--   * Select one block (from its "-- Qnn" header to the semicolon) and Run.
--   * Each query is followed by its EXPLAIN (ANALYZE, BUFFERS) version.
--   * Run each EXPLAIN 3-5 times and compare warm-cache timings.
--   * Keep the parameters unchanged so before/after runs are comparable.
--
-- Fixed values (deterministic seed)
--   product 1   FUR-000001  Meridia Dual Monitor Arm Ash      3,236 movements (busiest)
--   product 72  ELE-000072  Northvale Portable Projector Pro     19 movements (typical)
--   warehouse 2 TEM-01      Tema Port Logistics Hub          32,004 movements (busiest)
--   'monitor'   188 products match name/SKU (168 active)
--   'desk'      198 products match name/SKU (186 active)
-- =============================================================================


-- -----------------------------------------------------------------------------
-- Q01  Product search: case-insensitive substring on name or SKU
-- -----------------------------------------------------------------------------
select p.id, p.sku, p.name, c.name as category, s.name as supplier, p.unit_price
from public.products p
join public.categories c on c.id = p.category_id
join public.suppliers  s on s.id = p.supplier_id
where (p.name ilike '%monitor%' or p.sku ilike '%monitor%')
  and p.is_active
order by p.name, p.id
limit 50;

explain (analyze, buffers)
select p.id, p.sku, p.name, c.name as category, s.name as supplier, p.unit_price
from public.products p
join public.categories c on c.id = p.category_id
join public.suppliers  s on s.id = p.supplier_id
where (p.name ilike '%monitor%' or p.sku ilike '%monitor%')
  and p.is_active
order by p.name, p.id
limit 50;


-- -----------------------------------------------------------------------------
-- Q02  Product search with stock totals (body of public.search_products)
-- -----------------------------------------------------------------------------
select p.id, p.sku, p.name, c.name as category, s.name as supplier, p.unit_price,
       coalesce(st.total_quantity, 0) as total_quantity, coalesce(st.total_available, 0) as total_available
from public.products p
join public.categories c on c.id = p.category_id
join public.suppliers  s on s.id = p.supplier_id
left join (
    select i.product_id, sum(i.quantity) as total_quantity, sum(i.quantity - i.reserved_quantity) as total_available
    from public.inventory i
    group by i.product_id
) st on st.product_id = p.id
where (p.name ilike '%desk%' or p.sku ilike '%desk%')
  and p.is_active
order by p.name, p.id
limit 50;

explain (analyze, buffers)
select p.id, p.sku, p.name, c.name as category, s.name as supplier, p.unit_price,
       coalesce(st.total_quantity, 0) as total_quantity, coalesce(st.total_available, 0) as total_available
from public.products p
join public.categories c on c.id = p.category_id
join public.suppliers  s on s.id = p.supplier_id
left join (
    select i.product_id, sum(i.quantity) as total_quantity, sum(i.quantity - i.reserved_quantity) as total_available
    from public.inventory i
    group by i.product_id
) st on st.product_id = p.id
where (p.name ilike '%desk%' or p.sku ilike '%desk%')
  and p.is_active
order by p.name, p.id
limit 50;


-- -----------------------------------------------------------------------------
-- Q03  Product movement history: latest 50 for the busiest product
-- -----------------------------------------------------------------------------
select m.id, m.created_at, w.warehouse_code, m.movement_type, m.quantity,
       m.quantity * public.stock_movement_sign(m.movement_type) as signed_quantity,
       m.unit_cost, m.reference_number, m.notes
from public.stock_movements m
join public.warehouses w on w.id = m.warehouse_id
where m.product_id = 1
order by m.created_at desc, m.id desc
limit 50;

explain (analyze, buffers)
select m.id, m.created_at, w.warehouse_code, m.movement_type, m.quantity,
       m.quantity * public.stock_movement_sign(m.movement_type) as signed_quantity,
       m.unit_cost, m.reference_number, m.notes
from public.stock_movements m
join public.warehouses w on w.id = m.warehouse_id
where m.product_id = 1
order by m.created_at desc, m.id desc
limit 50;


-- -----------------------------------------------------------------------------
-- Q04  Product movement history: typical product (all rows)
-- -----------------------------------------------------------------------------
select m.id, m.created_at, w.warehouse_code, m.movement_type, m.quantity, m.reference_number
from public.stock_movements m
join public.warehouses w on w.id = m.warehouse_id
where m.product_id = 72
order by m.created_at desc, m.id desc;

explain (analyze, buffers)
select m.id, m.created_at, w.warehouse_code, m.movement_type, m.quantity, m.reference_number
from public.stock_movements m
join public.warehouses w on w.id = m.warehouse_id
where m.product_id = 72
order by m.created_at desc, m.id desc;


-- -----------------------------------------------------------------------------
-- Q05  One product in one warehouse, Q1 2026
-- -----------------------------------------------------------------------------
select m.id, m.created_at, m.movement_type, m.quantity, m.unit_cost, m.reference_number
from public.stock_movements m
where m.product_id = 1
  and m.warehouse_id = 2
  and m.created_at >= timestamptz '2026-01-01 00:00:00+00'
  and m.created_at <  timestamptz '2026-04-01 00:00:00+00'
order by m.created_at desc, m.id desc;

explain (analyze, buffers)
select m.id, m.created_at, m.movement_type, m.quantity, m.unit_cost, m.reference_number
from public.stock_movements m
where m.product_id = 1
  and m.warehouse_id = 2
  and m.created_at >= timestamptz '2026-01-01 00:00:00+00'
  and m.created_at <  timestamptz '2026-04-01 00:00:00+00'
order by m.created_at desc, m.id desc;


-- -----------------------------------------------------------------------------
-- Q06  Warehouse history in a date range: Tema, March 2026, latest 100
-- -----------------------------------------------------------------------------
select m.id, m.created_at, p.sku, p.name as product_name, m.movement_type, m.quantity, m.reference_number
from public.stock_movements m
join public.products p on p.id = m.product_id
where m.warehouse_id = 2
  and m.created_at >= timestamptz '2026-03-01 00:00:00+00'
  and m.created_at <  timestamptz '2026-04-01 00:00:00+00'
order by m.created_at desc, m.id desc
limit 100;

explain (analyze, buffers)
select m.id, m.created_at, p.sku, p.name as product_name, m.movement_type, m.quantity, m.reference_number
from public.stock_movements m
join public.products p on p.id = m.product_id
where m.warehouse_id = 2
  and m.created_at >= timestamptz '2026-03-01 00:00:00+00'
  and m.created_at <  timestamptz '2026-04-01 00:00:00+00'
order by m.created_at desc, m.id desc
limit 100;


-- -----------------------------------------------------------------------------
-- Q07  Low-stock report: active products at or below reorder level
-- -----------------------------------------------------------------------------
select i.id as inventory_id, w.warehouse_code, p.sku, p.name as product_name, c.name as category,
       s.name as supplier, p.reorder_level, i.quantity, i.reserved_quantity,
       i.quantity - i.reserved_quantity as available_quantity,
       p.reorder_level - (i.quantity - i.reserved_quantity) as shortfall
from public.inventory i
join public.products   p on p.id = i.product_id
join public.categories c on c.id = p.category_id
join public.suppliers  s on s.id = p.supplier_id
join public.warehouses w on w.id = i.warehouse_id
where p.is_active
  and i.quantity - i.reserved_quantity <= p.reorder_level
order by shortfall desc, w.warehouse_code, p.sku
limit 100;

explain (analyze, buffers)
select i.id as inventory_id, w.warehouse_code, p.sku, p.name as product_name, c.name as category,
       s.name as supplier, p.reorder_level, i.quantity, i.reserved_quantity,
       i.quantity - i.reserved_quantity as available_quantity,
       p.reorder_level - (i.quantity - i.reserved_quantity) as shortfall
from public.inventory i
join public.products   p on p.id = i.product_id
join public.categories c on c.id = p.category_id
join public.suppliers  s on s.id = p.supplier_id
join public.warehouses w on w.id = i.warehouse_id
where p.is_active
  and i.quantity - i.reserved_quantity <= p.reorder_level
order by shortfall desc, w.warehouse_code, p.sku
limit 100;


-- -----------------------------------------------------------------------------
-- Q08  Inventory valuation by warehouse
-- -----------------------------------------------------------------------------
select w.warehouse_code, w.name, sum(i.quantity) as total_quantity,
       sum(i.quantity * p.unit_price)::numeric(16,2) as inventory_value
from public.inventory i
join public.products   p on p.id = i.product_id
join public.warehouses w on w.id = i.warehouse_id
group by w.id, w.warehouse_code, w.name
order by inventory_value desc;

explain (analyze, buffers)
select w.warehouse_code, w.name, sum(i.quantity) as total_quantity,
       sum(i.quantity * p.unit_price)::numeric(16,2) as inventory_value
from public.inventory i
join public.products   p on p.id = i.product_id
join public.warehouses w on w.id = i.warehouse_id
group by w.id, w.warehouse_code, w.name
order by inventory_value desc;


-- -----------------------------------------------------------------------------
-- Q09  Monthly activity: incoming vs outgoing units, full history
-- -----------------------------------------------------------------------------
select date_trunc('month', m.created_at at time zone 'UTC')::date as month,
       count(*) as movements,
       sum(m.quantity) filter (where public.stock_movement_sign(m.movement_type) = 1)  as units_in,
       sum(m.quantity) filter (where public.stock_movement_sign(m.movement_type) = -1) as units_out,
       sum(m.quantity * public.stock_movement_sign(m.movement_type))                    as net_units
from public.stock_movements m
group by 1
order by 1;

explain (analyze, buffers)
select date_trunc('month', m.created_at at time zone 'UTC')::date as month,
       count(*) as movements,
       sum(m.quantity) filter (where public.stock_movement_sign(m.movement_type) = 1)  as units_in,
       sum(m.quantity) filter (where public.stock_movement_sign(m.movement_type) = -1) as units_out,
       sum(m.quantity * public.stock_movement_sign(m.movement_type))                    as net_units
from public.stock_movements m
group by 1
order by 1;


-- -----------------------------------------------------------------------------
-- Q10  Category activity for Q1 2026
-- -----------------------------------------------------------------------------
select c.name as category, count(*) as movements,
       sum(m.quantity) filter (where public.stock_movement_sign(m.movement_type) = 1)  as units_in,
       sum(m.quantity) filter (where public.stock_movement_sign(m.movement_type) = -1) as units_out,
       sum(m.quantity * m.unit_cost)::numeric(16,2) as movement_value
from public.stock_movements m
join public.products   p on p.id = m.product_id
join public.categories c on c.id = p.category_id
where date_trunc('quarter', m.created_at at time zone 'UTC') = timestamp '2026-01-01 00:00:00'
group by c.id, c.name
order by movements desc;

explain (analyze, buffers)
select c.name as category, count(*) as movements,
       sum(m.quantity) filter (where public.stock_movement_sign(m.movement_type) = 1)  as units_in,
       sum(m.quantity) filter (where public.stock_movement_sign(m.movement_type) = -1) as units_out,
       sum(m.quantity * m.unit_cost)::numeric(16,2) as movement_value
from public.stock_movements m
join public.products   p on p.id = m.product_id
join public.categories c on c.id = p.category_id
where date_trunc('quarter', m.created_at at time zone 'UTC') = timestamp '2026-01-01 00:00:00'
group by c.id, c.name
order by movements desc;


-- -----------------------------------------------------------------------------
-- Q11  Supplier scorecard: stock value and purchase activity
-- -----------------------------------------------------------------------------
select s.supplier_code, s.name, s.country, s.lead_time_days, count(p.id) as products,
       (select coalesce(sum(i.quantity * p2.unit_price), 0)::numeric(16,2)
          from public.inventory i join public.products p2 on p2.id = i.product_id
         where p2.supplier_id = s.id) as inventory_value,
       (select count(*)
          from public.stock_movements m join public.products p3 on p3.id = m.product_id
         where p3.supplier_id = s.id and m.movement_type = 'purchase'
           and m.created_at >= timestamptz '2025-11-01 00:00:00+00') as purchase_orders_12m,
       (select max(m.created_at)
          from public.stock_movements m join public.products p4 on p4.id = m.product_id
         where p4.supplier_id = s.id and m.movement_type = 'purchase') as last_purchase_at
from public.suppliers s
left join public.products p on p.supplier_id = s.id
where s.is_active
group by s.id, s.supplier_code, s.name, s.country, s.lead_time_days
order by inventory_value desc
limit 25;

explain (analyze, buffers)
select s.supplier_code, s.name, s.country, s.lead_time_days, count(p.id) as products,
       (select coalesce(sum(i.quantity * p2.unit_price), 0)::numeric(16,2)
          from public.inventory i join public.products p2 on p2.id = i.product_id
         where p2.supplier_id = s.id) as inventory_value,
       (select count(*)
          from public.stock_movements m join public.products p3 on p3.id = m.product_id
         where p3.supplier_id = s.id and m.movement_type = 'purchase'
           and m.created_at >= timestamptz '2025-11-01 00:00:00+00') as purchase_orders_12m,
       (select max(m.created_at)
          from public.stock_movements m join public.products p4 on p4.id = m.product_id
         where p4.supplier_id = s.id and m.movement_type = 'purchase') as last_purchase_at
from public.suppliers s
left join public.products p on p.supplier_id = s.id
where s.is_active
group by s.id, s.supplier_code, s.name, s.country, s.lead_time_days
order by inventory_value desc
limit 25;


-- -----------------------------------------------------------------------------
-- Q12  Most active products in the last 12 months
-- -----------------------------------------------------------------------------
select p.id, p.sku, p.name, c.name as category, count(*) as movements,
       count(distinct m.warehouse_id) as warehouses, max(m.created_at) as last_movement_at
from public.stock_movements m
join public.products   p on p.id = m.product_id
join public.categories c on c.id = p.category_id
where m.created_at >= timestamptz '2025-11-01 00:00:00+00'
group by p.id, p.sku, p.name, c.name
order by movements desc, p.id
limit 20;

explain (analyze, buffers)
select p.id, p.sku, p.name, c.name as category, count(*) as movements,
       count(distinct m.warehouse_id) as warehouses, max(m.created_at) as last_movement_at
from public.stock_movements m
join public.products   p on p.id = m.product_id
join public.categories c on c.id = p.category_id
where m.created_at >= timestamptz '2025-11-01 00:00:00+00'
group by p.id, p.sku, p.name, c.name
order by movements desc, p.id
limit 20;


-- -----------------------------------------------------------------------------
-- Q13  Pagination, shallow: Tema history page 1
-- -----------------------------------------------------------------------------
select m.id, m.created_at, m.product_id, m.movement_type, m.quantity, m.reference_number
from public.stock_movements m
where m.warehouse_id = 2
order by m.created_at desc, m.id desc
limit 50 offset 0;

explain (analyze, buffers)
select m.id, m.created_at, m.product_id, m.movement_type, m.quantity, m.reference_number
from public.stock_movements m
where m.warehouse_id = 2
order by m.created_at desc, m.id desc
limit 50 offset 0;


-- -----------------------------------------------------------------------------
-- Q14  Pagination, moderate: Tema history page 101
-- -----------------------------------------------------------------------------
select m.id, m.created_at, m.product_id, m.movement_type, m.quantity, m.reference_number
from public.stock_movements m
where m.warehouse_id = 2
order by m.created_at desc, m.id desc
limit 50 offset 5000;

explain (analyze, buffers)
select m.id, m.created_at, m.product_id, m.movement_type, m.quantity, m.reference_number
from public.stock_movements m
where m.warehouse_id = 2
order by m.created_at desc, m.id desc
limit 50 offset 5000;


-- -----------------------------------------------------------------------------
-- Q15  Pagination, deep: Tema history page 601
-- -----------------------------------------------------------------------------
select m.id, m.created_at, m.product_id, m.movement_type, m.quantity, m.reference_number
from public.stock_movements m
where m.warehouse_id = 2
order by m.created_at desc, m.id desc
limit 50 offset 30000;

explain (analyze, buffers)
select m.id, m.created_at, m.product_id, m.movement_type, m.quantity, m.reference_number
from public.stock_movements m
where m.warehouse_id = 2
order by m.created_at desc, m.id desc
limit 50 offset 30000;


-- -----------------------------------------------------------------------------
-- Q16  Pagination, deep: global activity feed page 1,801
-- -----------------------------------------------------------------------------
select m.id, m.created_at, w.warehouse_code, p.sku, p.name as product_name, m.movement_type, m.quantity
from public.stock_movements m
join public.products   p on p.id = m.product_id
join public.warehouses w on w.id = m.warehouse_id
order by m.created_at desc, m.id desc
limit 50 offset 90000;

explain (analyze, buffers)
select m.id, m.created_at, w.warehouse_code, p.sku, p.name as product_name, m.movement_type, m.quantity
from public.stock_movements m
join public.products   p on p.id = m.product_id
join public.warehouses w on w.id = m.warehouse_id
order by m.created_at desc, m.id desc
limit 50 offset 90000;
