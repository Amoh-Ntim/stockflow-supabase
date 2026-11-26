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
