-- =============================================================================
-- StockFlow tests: query correctness
-- -----------------------------------------------------------------------------
-- Read-only. Run the whole file in the Supabase SQL Editor (or psql).
-- Each check compares a view, function or baseline query against an
-- independently written reference query on the base tables.
-- Output: one row per check; an exception names any failed checks.
-- =============================================================================

create temp table if not exists sf_test_results (
    check_no   serial,
    check_name text    not null,
    passed     boolean not null,
    detail     text
);
truncate sf_test_results restart identity;

-- -----------------------------------------------------------------------------
-- 1. Product search
-- -----------------------------------------------------------------------------
insert into sf_test_results (check_name, passed, detail)
select 'search: name match count equals reference', f.n = r.n, format('function %s, reference %s', f.n, r.n)
from (select count(*) as n from public.search_products('monitor', p_limit => 1000)) f,
     (select count(*) as n from public.products
       where is_active and (name ilike '%monitor%' or sku ilike '%monitor%')) r;

insert into sf_test_results (check_name, passed, detail)
select 'search: every result matches the term', count(*) filter (where not (product_name ilike '%monitor%' or sku ilike '%monitor%')) = 0,
       format('%s rows checked', count(*))
from public.search_products('monitor', p_limit => 1000);

insert into sf_test_results (check_name, passed, detail)
select 'search: case-insensitive',
       array(select product_id from public.search_products('MONITOR', p_limit => 1000))
     = array(select product_id from public.search_products('monitor', p_limit => 1000)),
       'MONITOR vs monitor';

insert into sf_test_results (check_name, passed, detail)
select 'search: exact SKU', count(*) = 1 and min(product_id) = 417, format('%s rows, product %s', count(*), min(product_id))
from public.search_products('ACC-000417');

insert into sf_test_results (check_name, passed, detail)
select 'search: partial SKU equals reference', f.ids = r.ids, format('%s rows', cardinality(f.ids))
from (select array(select product_id from public.search_products('ele-0012', p_active_only => false, p_limit => 1000) order by product_id) as ids) f,
     (select array(select id from public.products where sku ilike '%ele-0012%' order by id) as ids) r;

insert into sf_test_results (check_name, passed, detail)
select 'search: wildcard characters treated literally', count(*) = 0, format('%s rows for "%%"', count(*))
from public.search_products('%', p_active_only => false, p_limit => 1000);

insert into sf_test_results (check_name, passed, detail)
select 'search: name order equals reference',
       array(select product_id from public.search_products('desk', p_limit => 1000))
     = array(select id from public.products where is_active and (name ilike '%desk%' or sku ilike '%desk%') order by name, id),
       'order by name, id';

insert into sf_test_results (check_name, passed, detail)
select 'search: price descending is ordered', count(*) = 0, format('%s ordering violations', count(*))
from (
    select unit_price > lag(unit_price) over (order by ord) as violation
    from public.search_products('desk', p_sort_by => 'price', p_sort_direction => 'desc', p_limit => 1000)
         with ordinality as t(product_id, sku, product_name, category_name, supplier_name, unit_price,
                              reorder_level, is_active, total_quantity, total_available, ord)
) x
where violation;

insert into sf_test_results (check_name, passed, detail)
select 'search: category filter', f.n = r.n and f.wrong = 0, format('function %s, reference %s, wrong category %s', f.n, r.n, f.wrong)
from (select count(*) as n, count(*) filter (where category_name <> 'Appliances') as wrong
        from public.search_products(null, p_category_id => 8, p_limit => 1000)) f,
     (select count(*) as n from public.products where category_id = 8 and is_active) r;

insert into sf_test_results (check_name, passed, detail)
select 'search: supplier filter incl. inactive', f.n = r.n, format('function %s, reference %s', f.n, r.n)
from (select count(*) as n from public.search_products(null, p_supplier_id => 15, p_active_only => false, p_limit => 1000)) f,
     (select count(*) as n from public.products where supplier_id = 15) r;

insert into sf_test_results (check_name, passed, detail)
select 'search: active filter excludes inactive', count(*) filter (where not is_active) = 0, format('%s rows', count(*))
from public.search_products(null, p_limit => 1000);

insert into sf_test_results (check_name, passed, detail)
select 'search: stock totals equal reference', f.total_quantity = r.q and f.total_available = r.a,
       format('function %s/%s, reference %s/%s', f.total_quantity, f.total_available, r.q, r.a)
from public.search_products('ACC-000417') f,
     (select sum(quantity) as q, sum(quantity - reserved_quantity) as a from public.inventory where product_id = 417) r;

-- -----------------------------------------------------------------------------
-- 2. Inventory valuation
-- -----------------------------------------------------------------------------
insert into sf_test_results (check_name, passed, detail)
select 'valuation: view total equals reference', v.total = r.total and s.total = r.total,
       format('view %s, summary %s, reference %s', v.total, s.total, r.total)
from (select sum(inventory_value) as total from public.v_inventory_valuation) v,
     (select total_inventory_value as total from public.get_inventory_summary()) s,
     (select sum(i.quantity * p.unit_price) as total from public.inventory i join public.products p on p.id = i.product_id) r;

insert into sf_test_results (check_name, passed, detail)
select 'valuation: by warehouse equals reference', count(*) = 0, format('%s mismatched warehouses', count(*))
from (
    select warehouse_id, sum(inventory_value) as v from public.v_inventory_valuation group by warehouse_id
) v
full join (
    select i.warehouse_id, sum(i.quantity * p.unit_price) as v
    from public.inventory i join public.products p on p.id = i.product_id
    group by i.warehouse_id
) r using (warehouse_id)
where v.v is distinct from r.v;

insert into sf_test_results (check_name, passed, detail)
select 'valuation: by category equals reference', count(*) = 0, format('%s mismatched categories', count(*))
from (
    select category_id, sum(inventory_value) as v from public.v_inventory_valuation group by category_id
) v
full join (
    select p.category_id, sum(i.quantity * p.unit_price) as v
    from public.inventory i join public.products p on p.id = i.product_id
    group by p.category_id
) r using (category_id)
where v.v is distinct from r.v;

insert into sf_test_results (check_name, passed, detail)
select 'valuation: supplier totals add up to overall total', s.total = r.total, format('suppliers %s, overall %s', s.total, r.total)
from (
    select sum(v) as total from (
        select p.supplier_id, sum(i.quantity * p.unit_price) as v
        from public.inventory i join public.products p on p.id = i.product_id
        group by p.supplier_id
    ) x
) s,
(select sum(inventory_value) as total from public.v_inventory_valuation) r;

insert into sf_test_results (check_name, passed, detail)
select 'valuation: per-warehouse summary equals view', count(*) = 0, format('%s mismatches', count(*))
from public.warehouses w
cross join lateral public.get_inventory_summary(w.id) s
join (select warehouse_id, sum(inventory_value) as v from public.v_inventory_valuation group by warehouse_id) v
  on v.warehouse_id = w.id
where s.total_inventory_value is distinct from v.v;

-- -----------------------------------------------------------------------------
-- 3. Low-stock and out-of-stock calculations
-- -----------------------------------------------------------------------------
insert into sf_test_results (check_name, passed, detail)
select 'low stock: view equals reference', v.ids = r.ids, format('view %s rows, reference %s rows', cardinality(v.ids), cardinality(r.ids))
from (select array(select inventory_id from public.v_low_stock_products order by inventory_id) as ids) v,
     (select array(
         select i.id from public.inventory i join public.products p on p.id = i.product_id
         where p.is_active and i.quantity - i.reserved_quantity <= p.reorder_level
         order by i.id) as ids) r;

insert into sf_test_results (check_name, passed, detail)
select 'low stock: summary count equals reference', s.low_stock_records = r.n, format('summary %s, reference %s', s.low_stock_records, r.n)
from public.get_inventory_summary() s,
     (select count(*) as n from public.inventory i join public.products p on p.id = i.product_id
       where i.quantity - i.reserved_quantity between 1 and p.reorder_level) r;

insert into sf_test_results (check_name, passed, detail)
select 'out of stock: summary count equals reference', s.out_of_stock_records = r.n, format('summary %s, reference %s', s.out_of_stock_records, r.n)
from public.get_inventory_summary() s,
     (select count(*) as n from public.inventory where quantity - reserved_quantity = 0) r;

insert into sf_test_results (check_name, passed, detail)
select 'out of stock: fully reserved records count as out of stock',
       count(*) > 0 and count(*) filter (where stock_status <> 'out_of_stock') = 0,
       format('%s fully reserved records', count(*))
from public.v_inventory_overview
where quantity > 0 and reserved_quantity = quantity;

insert into sf_test_results (check_name, passed, detail)
select 'inventory summary: headline counts', s.total_products = 5000 and s.inventory_records = 25000
       and s.total_available = s.total_quantity - s.total_reserved,
       format('products %s, records %s', s.total_products, s.inventory_records)
from public.get_inventory_summary() s;

insert into sf_test_results (check_name, passed, detail)
select 'warehouse inventory: all rows, ordered by name',
       count(*) = 5000 and count(*) filter (where warehouse_id <> 2) = 0
       and array_agg(product_id order by ordinality) = array(select id from public.products order by name, id),
       format('%s rows', count(*))
from public.get_warehouse_inventory(2, p_limit => 5000) with ordinality as t;

insert into sf_test_results (check_name, passed, detail)
select 'warehouse inventory: status filter', count(*) = r.n and count(*) filter (where stock_status <> 'low_stock') = 0,
       format('function %s, reference %s', count(*), r.n)
from public.get_warehouse_inventory(2, 'low_stock', p_limit => 5000),
     (select count(*) as n from public.inventory i join public.products p on p.id = i.product_id
       where i.warehouse_id = 2 and i.quantity - i.reserved_quantity between 1 and p.reorder_level) r
group by r.n;

-- -----------------------------------------------------------------------------
-- 4. Stock movement history
-- -----------------------------------------------------------------------------
insert into sf_test_results (check_name, passed, detail)
select 'history: newest first, strictly ordered', count(*) = 0, format('%s ordering violations', count(*))
from (
    select (created_at, movement_id) >= lag((created_at, movement_id)) over (order by ordinality) as violation
    from public.get_product_stock_history(1, p_limit => 1000) with ordinality as t
) x
where violation;

insert into sf_test_results (check_name, passed, detail)
select 'history: full product history equals reference', f.ids = r.ids, format('%s rows', cardinality(f.ids))
from (select array(select movement_id from public.get_product_stock_history(72, p_limit => 1000)) as ids) f,
     (select array(select id from public.stock_movements where product_id = 72 order by created_at desc, id desc) as ids) r;

insert into sf_test_results (check_name, passed, detail)
select 'history: warehouse + date range filter', f.ids = r.ids, format('%s rows', cardinality(f.ids))
from (select array(select movement_id from public.get_product_stock_history(1, p_warehouse_id => 2,
                    p_from => '2026-01-01 00:00:00+00', p_to => '2026-04-01 00:00:00+00', p_limit => 1000)) as ids) f,
     (select array(select id from public.stock_movements
                    where product_id = 1 and warehouse_id = 2
                      and created_at >= '2026-01-01 00:00:00+00' and created_at < '2026-04-01 00:00:00+00'
                    order by created_at desc, id desc) as ids) r;

insert into sf_test_results (check_name, passed, detail)
select 'history: movement type filter', count(*) = r.n and count(*) filter (where movement_type <> 'sale') = 0,
       format('function %s, reference %s', count(*), r.n)
from public.get_product_stock_history(2040, p_movement_type => 'sale', p_limit => 1000),
     (select count(*) as n from public.stock_movements where product_id = 2040 and movement_type = 'sale') r
group by r.n;

insert into sf_test_results (check_name, passed, detail)
select 'history: signed quantity matches direction',
       count(*) filter (where signed_quantity <> quantity * case when movement_type in ('purchase','transfer_in','adjustment_in','return') then 1 else -1 end) = 0,
       format('%s rows', count(*))
from public.get_product_stock_history(1, p_limit => 1000);

-- -----------------------------------------------------------------------------
-- 5. Pagination consistency (LIMIT/OFFSET)
-- -----------------------------------------------------------------------------
insert into sf_test_results (check_name, passed, detail)
select 'pagination: pages 1+2 equal first 100 rows, no overlap',
       p1.ids || p2.ids = r.ids and not (p1.ids && p2.ids),
       format('%s + %s rows', cardinality(p1.ids), cardinality(p2.ids))
from (select array(select movement_id from public.get_product_stock_history(1, p_limit => 50, p_offset => 0))  as ids) p1,
     (select array(select movement_id from public.get_product_stock_history(1, p_limit => 50, p_offset => 50)) as ids) p2,
     (select array(select id from public.stock_movements where product_id = 1 order by created_at desc, id desc limit 100) as ids) r;

insert into sf_test_results (check_name, passed, detail)
select 'pagination: deep product page equals row numbers 3001-3050', f.ids = r.ids, format('%s rows', cardinality(f.ids))
from (select array(select movement_id from public.get_product_stock_history(1, p_limit => 50, p_offset => 3000)) as ids) f,
     (select array(
         select id from (
             select id, row_number() over (order by created_at desc, id desc) as rn
             from public.stock_movements where product_id = 1
         ) x where rn between 3001 and 3050 order by rn) as ids) r;

insert into sf_test_results (check_name, passed, detail)
select 'pagination: deep warehouse page equals row numbers 30001-30050', q.ids = r.ids, format('%s rows', cardinality(q.ids))
from (select array(
         select id from public.stock_movements where warehouse_id = 2
         order by created_at desc, id desc limit 50 offset 30000) as ids) q,
     (select array(
         select id from (
             select id, row_number() over (order by created_at desc, id desc) as rn
             from public.stock_movements where warehouse_id = 2
         ) x where rn between 30001 and 30050 order by rn) as ids) r;

insert into sf_test_results (check_name, passed, detail)
select 'pagination: past the last page is empty', count(*) = 0, format('%s rows', count(*))
from public.get_product_stock_history(72, p_limit => 50, p_offset => 50);

-- -----------------------------------------------------------------------------
-- 6. Monthly reporting
-- -----------------------------------------------------------------------------
insert into sf_test_results (check_name, passed, detail)
select 'monthly: 24 months x 5 warehouses, all movements counted',
       count(*) = 120 and sum(movement_count) = 100000,
       format('%s rows, %s movements', count(*), sum(movement_count))
from public.v_monthly_stock_activity;

insert into sf_test_results (check_name, passed, detail)
select 'monthly: incoming/outgoing totals equal reference',
       v.inc = r.inc and v.outg = r.outg and v.net = r.inc - r.outg,
       format('view in %s out %s, reference in %s out %s', v.inc, v.outg, r.inc, r.outg)
from (select sum(incoming_quantity) as inc, sum(outgoing_quantity) as outg, sum(net_quantity) as net
        from public.v_monthly_stock_activity) v,
     (select sum(quantity) filter (where movement_type in ('purchase','transfer_in','adjustment_in','return')) as inc,
             sum(quantity) filter (where movement_type in ('sale','transfer_out','adjustment_out'))           as outg
        from public.stock_movements) r;

insert into sf_test_results (check_name, passed, detail)
select 'monthly: Tema March 2026 equals reference', v.movement_count = r.n and v.distinct_products = r.p,
       format('view %s/%s, reference %s/%s', v.movement_count, v.distinct_products, r.n, r.p)
from public.v_monthly_stock_activity v,
     (select count(*) as n, count(distinct product_id) as p from public.stock_movements
       where warehouse_id = 2 and created_at >= '2026-03-01 00:00:00+00' and created_at < '2026-04-01 00:00:00+00') r
where v.warehouse_id = 2 and v.activity_month = date '2026-03-01';

insert into sf_test_results (check_name, passed, detail)
select 'monthly: movement value equals reference', v.val = r.val, format('view %s, reference %s', v.val, r.val)
from (select sum(movement_value) as val from public.v_monthly_stock_activity) v,
     (select sum(quantity * unit_cost) as val from public.stock_movements) r;

insert into sf_test_results (check_name, passed, detail)
select 'monthly: category activity covers every movement', sum(n) = 100000, format('%s movements across %s categories', sum(n), count(*))
from (
    select p.category_id, count(*) as n
    from public.stock_movements m join public.products p on p.id = m.product_id
    group by p.category_id
) x;

insert into sf_test_results (check_name, passed, detail)
select 'movement sign: all types mapped, unknown is null',
       (select count(*) from unnest(array['purchase','sale','transfer_in','transfer_out','adjustment_in','adjustment_out','return']) t
         where public.stock_movement_sign(t) is null) = 0
       and public.stock_movement_sign('unknown') is null
       and public.stock_movement_sign('purchase') = 1 and public.stock_movement_sign('sale') = -1,
       '7 types';

-- Result -----------------------------------------------------------------------
do $$
declare
    v_failed text;
begin
    select string_agg(check_name, '; ' order by check_no) into v_failed from sf_test_results where not passed;
    if v_failed is not null then
        raise exception 'query_correctness.sql FAILED: %', v_failed;
    end if;
end;
$$;

select check_no, check_name, case when passed then 'PASS' else 'FAIL' end as result, detail
from sf_test_results
order by check_no;
