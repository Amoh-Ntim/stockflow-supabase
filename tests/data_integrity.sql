-- =============================================================================
-- StockFlow tests: data integrity
-- -----------------------------------------------------------------------------
-- Read-only. Run the whole file in the Supabase SQL Editor (or psql).
-- Output: one row per check. If any check fails, the script raises an
-- exception that names the failed checks.
-- =============================================================================

create temp table if not exists sf_test_results (
    check_no   serial,
    check_name text    not null,
    passed     boolean not null,
    detail     text
);
truncate sf_test_results restart identity;

-- 1. Exact record counts ------------------------------------------------------
insert into sf_test_results (check_name, passed, detail)
select 'count: ' || t.table_name, t.actual = t.expected, format('expected %s, got %s', t.expected, t.actual)
from (
              select 'categories'      as table_name, (select count(*) from public.categories)      as actual, 8      as expected
    union all select 'suppliers',       (select count(*) from public.suppliers),       100
    union all select 'warehouses',      (select count(*) from public.warehouses),      5
    union all select 'products',        (select count(*) from public.products),        5000
    union all select 'inventory',       (select count(*) from public.inventory),       25000
    union all select 'stock_movements', (select count(*) from public.stock_movements), 100000
) t;

insert into sf_test_results (check_name, passed, detail)
select 'count: all six tables', total = 130113, format('expected 130113, got %s', total)
from (
    select (select count(*) from public.categories) + (select count(*) from public.suppliers)
         + (select count(*) from public.warehouses) + (select count(*) from public.products)
         + (select count(*) from public.inventory)  + (select count(*) from public.stock_movements) as total
) t;

-- 2. Uniqueness ---------------------------------------------------------------
insert into sf_test_results (check_name, passed, detail)
select 'unique product SKUs', count(*) = count(distinct sku), format('%s rows, %s distinct SKUs', count(*), count(distinct sku))
from public.products;

insert into sf_test_results (check_name, passed, detail)
select 'unique supplier codes', count(*) = count(distinct supplier_code), format('%s rows, %s distinct codes', count(*), count(distinct supplier_code))
from public.suppliers;

insert into sf_test_results (check_name, passed, detail)
select 'no duplicate product/warehouse inventory rows', count(*) = 0, format('%s duplicate pairs', count(*))
from (
    select product_id, warehouse_id from public.inventory group by product_id, warehouse_id having count(*) > 1
) d;

insert into sf_test_results (check_name, passed, detail)
select 'every product stocked in every warehouse',
       count(*) filter (where n <> 5) = 0 and count(*) = 5000,
       format('%s products, %s without exactly 5 inventory rows', count(*), count(*) filter (where n <> 5))
from (
    select p.id, count(i.id) as n
    from public.products p
    left join public.inventory i on i.product_id = p.id
    group by p.id
) x;

-- 3. Referential integrity ------------------------------------------------------
insert into sf_test_results (check_name, passed, detail)
select 'foreign keys: ' || t.relation, t.orphans = 0, format('%s orphan rows', t.orphans)
from (
              select 'products.category_id' as relation,
                     (select count(*) from public.products p where not exists (select 1 from public.categories c where c.id = p.category_id)) as orphans
    union all select 'products.supplier_id',
                     (select count(*) from public.products p where not exists (select 1 from public.suppliers s where s.id = p.supplier_id))
    union all select 'inventory.product_id',
                     (select count(*) from public.inventory i where not exists (select 1 from public.products p where p.id = i.product_id))
    union all select 'inventory.warehouse_id',
                     (select count(*) from public.inventory i where not exists (select 1 from public.warehouses w where w.id = i.warehouse_id))
    union all select 'stock_movements.product_id',
                     (select count(*) from public.stock_movements m where not exists (select 1 from public.products p where p.id = m.product_id))
    union all select 'stock_movements.warehouse_id',
                     (select count(*) from public.stock_movements m where not exists (select 1 from public.warehouses w where w.id = m.warehouse_id))
) t;

-- 4. Inventory quantities -------------------------------------------------------
insert into sf_test_results (check_name, passed, detail)
select 'inventory quantities valid',
       count(*) filter (where quantity < 0 or reserved_quantity < 0 or reserved_quantity > quantity) = 0,
       format('%s invalid rows', count(*) filter (where quantity < 0 or reserved_quantity < 0 or reserved_quantity > quantity))
from public.inventory;

insert into sf_test_results (check_name, passed, detail)
select 'stock status mix present',
       count(*) filter (where available = 0) > 0
       and count(*) filter (where available > 0 and available <= reorder_level) > 0
       and count(*) filter (where available > reorder_level) > 0,
       format('out_of_stock=%s, low_stock=%s, in_stock=%s',
              count(*) filter (where available = 0),
              count(*) filter (where available > 0 and available <= reorder_level),
              count(*) filter (where available > reorder_level))
from (
    select i.quantity - i.reserved_quantity as available, p.reorder_level
    from public.inventory i join public.products p on p.id = i.product_id
) x;

-- 5. Products and suppliers -------------------------------------------------------
insert into sf_test_results (check_name, passed, detail)
select 'product prices and reorder levels valid',
       count(*) filter (where unit_price <= 0 or reorder_level < 0) = 0,
       format('min price %s, max price %s', min(unit_price), max(unit_price))
from public.products;

insert into sf_test_results (check_name, passed, detail)
select 'active/inactive product mix',
       count(*) filter (where not is_active) between 1 and 500,
       format('%s inactive of %s', count(*) filter (where not is_active), count(*))
from public.products;

insert into sf_test_results (check_name, passed, detail)
select 'all 8 categories used by products', count(distinct category_id) = 8, format('%s categories used', count(distinct category_id))
from public.products;

insert into sf_test_results (check_name, passed, detail)
select 'updated_at not before created_at',
       (select count(*) from public.products  where updated_at < created_at)
     + (select count(*) from public.suppliers where updated_at < created_at) = 0,
       'products and suppliers';

-- 6. Stock movements --------------------------------------------------------------
insert into sf_test_results (check_name, passed, detail)
select 'movement types valid and all present',
       count(*) filter (where movement_type not in ('purchase','sale','transfer_in','transfer_out','adjustment_in','adjustment_out','return')) = 0
       and count(distinct movement_type) = 7,
       format('%s distinct types', count(distinct movement_type))
from public.stock_movements;

insert into sf_test_results (check_name, passed, detail)
select 'movement quantities positive, costs non-negative',
       count(*) filter (where quantity <= 0 or unit_cost < 0) = 0,
       format('%s invalid rows', count(*) filter (where quantity <= 0 or unit_cost < 0))
from public.stock_movements;

insert into sf_test_results (check_name, passed, detail)
select 'movement dates within fixed 24-month window',
       min(created_at) >= timestamptz '2024-11-01 00:00:00+00'
       and max(created_at) < timestamptz '2026-11-01 00:00:00+00'
       and count(distinct date_trunc('month', created_at at time zone 'UTC')) = 24,
       format('%s to %s, %s months', min(created_at), max(created_at),
              count(distinct date_trunc('month', created_at at time zone 'UTC')))
from public.stock_movements;

insert into sf_test_results (check_name, passed, detail)
select 'movement ids follow chronological order', count(*) = 0, format('%s out-of-order pairs', count(*))
from (
    select created_at < lag(created_at) over (order by id) as out_of_order
    from public.stock_movements
) x
where out_of_order;

insert into sf_test_results (check_name, passed, detail)
select 'uneven product activity', max(n) >= 10 * avg(n), format('busiest product %s movements, average %s', max(n), round(avg(n), 1))
from (select product_id, count(*) as n from public.stock_movements group by product_id) x;

insert into sf_test_results (check_name, passed, detail)
select 'uneven warehouse activity', max(n) >= 3 * min(n), format('busiest %s, quietest %s', max(n), min(n))
from (select warehouse_id, count(*) as n from public.stock_movements group by warehouse_id) x;

-- 7. Financial data types -------------------------------------------------------
insert into sf_test_results (check_name, passed, detail)
select 'money columns are numeric(12,2)',
       count(*) = 2 and bool_and(data_type = 'numeric' and numeric_precision = 12 and numeric_scale = 2),
       string_agg(table_name || '.' || column_name || ' ' || data_type || '(' || numeric_precision || ',' || numeric_scale || ')', ', ')
from information_schema.columns
where table_schema = 'public'
  and ((table_name = 'products' and column_name = 'unit_price')
    or (table_name = 'stock_movements' and column_name = 'unit_cost'));

-- 8. Deterministic dataset fingerprints ----------------------------------------
-- md5 over every column, ordered by id. Values are independent of DateStyle,
-- TimeZone and collation settings.
insert into sf_test_results (check_name, passed, detail)
select 'fingerprint: ' || t.table_name, t.actual = t.expected, format('expected %s, got %s', t.expected, t.actual)
from (
              select 'categories' as table_name,
                     (select md5(string_agg(concat_ws('|', id, name, description, extract(epoch from created_at)), E'\n' order by id)) from public.categories) as actual,
                     '9b0c478798e85f87a95e1f210d8612a5' as expected
    union all select 'suppliers',
                     (select md5(string_agg(concat_ws('|', id, name, supplier_code, country, city, lead_time_days, is_active,
                                                      extract(epoch from created_at), extract(epoch from updated_at)), E'\n' order by id)) from public.suppliers),
                     '4b664eeec0facc134f4b5e455a170ade'
    union all select 'warehouses',
                     (select md5(string_agg(concat_ws('|', id, name, warehouse_code, city, capacity, is_active, extract(epoch from created_at)), E'\n' order by id)) from public.warehouses),
                     '14582a70b0204d2aa11bafb26a97447b'
    union all select 'products',
                     (select md5(string_agg(concat_ws('|', id, sku, name, description, category_id, supplier_id, unit_price, reorder_level, is_active,
                                                      extract(epoch from created_at), extract(epoch from updated_at)), E'\n' order by id)) from public.products),
                     'd689383c91f8d74cfa48b6cbea0fc545'
    union all select 'inventory',
                     (select md5(string_agg(concat_ws('|', id, product_id, warehouse_id, quantity, reserved_quantity, extract(epoch from updated_at)), E'\n' order by id)) from public.inventory),
                     '7dad933c2c5c21f67740638e106dd284'
    union all select 'stock_movements',
                     (select md5(string_agg(concat_ws('|', id, product_id, warehouse_id, movement_type, quantity, unit_cost, reference_number,
                                                      coalesce(notes, ''), extract(epoch from created_at)), E'\n' order by id)) from public.stock_movements),
                     '13eef8f0897ae1d861978c577fac4649'
) t;

-- Result -----------------------------------------------------------------------
do $$
declare
    v_failed text;
begin
    select string_agg(check_name, '; ' order by check_no) into v_failed from sf_test_results where not passed;
    if v_failed is not null then
        raise exception 'data_integrity.sql FAILED: %', v_failed;
    end if;
end;
$$;

select check_no, check_name, case when passed then 'PASS' else 'FAIL' end as result, detail
from sf_test_results
order by check_no;
