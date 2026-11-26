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
