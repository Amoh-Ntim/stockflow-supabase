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
