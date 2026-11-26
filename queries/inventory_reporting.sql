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
