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
