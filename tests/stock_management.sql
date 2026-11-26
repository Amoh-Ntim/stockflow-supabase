-- =============================================================================
-- StockFlow tests: stock management (public.adjust_inventory_stock)
-- -----------------------------------------------------------------------------
-- Safe to run against the hosted database. All data changes happen inside an
-- inner block that always ends with a private sentinel exception (SQLSTATE
-- SFRBK), which rolls the changes back. If any check fails, the whole
-- statement errors and is rolled back too. Nothing is left behind.
--
-- The final checks confirm the inventory row and movement count are back to
-- their baseline values.
--
-- Not covered: true multi-session concurrency. The function serializes
-- concurrent adjustments with SELECT ... FOR UPDATE on the inventory row; that
-- needs two sessions to demonstrate and is described in docs/PRACTICE_NOTES.md.
-- =============================================================================

create temp table if not exists sf_test_results (
    check_no   serial,
    check_name text    not null,
    passed     boolean not null,
    detail     text
);
truncate sf_test_results restart identity;

do $$
declare
    -- results survive the rollback because they live in variables
    v_names   text[]    := '{}';
    v_passed  boolean[] := '{}';
    v_details text[]    := '{}';

    c_product   constant integer  := 72;   -- ELE-000072, active
    c_warehouse constant smallint := 1;    -- ACC-01

    v_base_movements  bigint;
    v_base_inventory  public.inventory%rowtype;
    v_inv             public.inventory%rowtype;
    v_reserved_inv    public.inventory%rowtype;
    v_price           numeric(12,2);
    v_mv              public.stock_movements%rowtype;
    v_count           bigint;
    v_ok              boolean;
    v_msg             text;
begin
    select count(*) into v_base_movements from public.stock_movements;
    select * into v_base_inventory from public.inventory where product_id = c_product and warehouse_id = c_warehouse;
    select unit_price into v_price from public.products where id = c_product;

    begin  -- ===== changes below are always rolled back =====

        -- T1. Incoming adjustment updates inventory and records the movement
        v_mv := public.adjust_inventory_stock(c_product, c_warehouse, 'purchase', 25, 99.50, 'PO-TEST-000001', 'test purchase');
        select * into v_inv from public.inventory where id = v_base_inventory.id;
        v_names := v_names || 'purchase increases quantity'::text;
        v_passed := v_passed || (v_inv.quantity = v_base_inventory.quantity + 25 and v_inv.reserved_quantity = v_base_inventory.reserved_quantity);
        v_details := v_details || format('quantity %s -> %s', v_base_inventory.quantity, v_inv.quantity);

        v_names := v_names || 'purchase records a matching movement'::text;
        v_passed := v_passed || (v_mv.id is not null and v_mv.product_id = c_product and v_mv.warehouse_id = c_warehouse
                                 and v_mv.movement_type = 'purchase' and v_mv.quantity = 25 and v_mv.unit_cost = 99.50
                                 and v_mv.reference_number = 'PO-TEST-000001' and v_mv.notes = 'test purchase'
                                 and v_mv.created_at = now()
                                 and exists (select 1 from public.stock_movements where id = v_mv.id));
        v_details := v_details || format('movement id %s', v_mv.id);

        v_names := v_names || 'inventory updated_at set to transaction time'::text;
        v_passed := v_passed || (v_inv.updated_at = now());
        v_details := v_details || v_inv.updated_at::text;

        -- T2. Outgoing adjustment with defaults: unit cost = product price, generated reference
        v_mv := public.adjust_inventory_stock(c_product, c_warehouse, 'sale', 5);
        select * into v_inv from public.inventory where id = v_base_inventory.id;
        v_names := v_names || 'sale decreases quantity'::text;
        v_passed := v_passed || (v_inv.quantity = v_base_inventory.quantity + 20);
        v_details := v_details || format('quantity now %s', v_inv.quantity);

        v_names := v_names || 'defaults: unit cost and reference number'::text;
        v_passed := v_passed || (v_mv.unit_cost = v_price and v_mv.reference_number like 'MAN-%' and v_mv.notes is null);
        v_details := v_details || format('unit_cost %s, reference %s', v_mv.unit_cost, v_mv.reference_number);

        select count(*) into v_count from public.stock_movements;
        v_names := v_names || 'one movement row per successful call'::text;
        v_passed := v_passed || (v_count = v_base_movements + 2);
        v_details := v_details || format('%s new rows', v_count - v_base_movements);

        -- T3. Invalid quantities are rejected
        begin
            perform public.adjust_inventory_stock(c_product, c_warehouse, 'sale', 0);
            v_ok := false; v_msg := 'no error raised';
        exception when others then
            v_ok := sqlstate = '22023'; v_msg := sqlstate || ': ' || sqlerrm;
        end;
        v_names := v_names || 'rejects zero quantity'::text; v_passed := v_passed || v_ok; v_details := v_details || v_msg;

        begin
            perform public.adjust_inventory_stock(c_product, c_warehouse, 'purchase', -10);
            v_ok := false; v_msg := 'no error raised';
        exception when others then
            v_ok := sqlstate = '22023'; v_msg := sqlstate || ': ' || sqlerrm;
        end;
        v_names := v_names || 'rejects negative quantity'::text; v_passed := v_passed || v_ok; v_details := v_details || v_msg;

        -- T4. Invalid arguments are rejected
        begin
            perform public.adjust_inventory_stock(c_product, c_warehouse, 'stolen', 1);
            v_ok := false; v_msg := 'no error raised';
        exception when others then
            v_ok := sqlstate = '22023'; v_msg := sqlstate || ': ' || sqlerrm;
        end;
        v_names := v_names || 'rejects unknown movement type'::text; v_passed := v_passed || v_ok; v_details := v_details || v_msg;

        begin
            perform public.adjust_inventory_stock(c_product, null, 'sale', 1);
            v_ok := false; v_msg := 'no error raised';
        exception when others then
            v_ok := sqlstate = '22004'; v_msg := sqlstate || ': ' || sqlerrm;
        end;
        v_names := v_names || 'rejects missing arguments'::text; v_passed := v_passed || v_ok; v_details := v_details || v_msg;

        begin
            perform public.adjust_inventory_stock(999999, c_warehouse, 'purchase', 1);
            v_ok := false; v_msg := 'no error raised';
        exception when others then
            v_ok := sqlstate = 'P0002'; v_msg := sqlstate || ': ' || sqlerrm;
        end;
        v_names := v_names || 'rejects unknown product'::text; v_passed := v_passed || v_ok; v_details := v_details || v_msg;

        begin
            perform public.adjust_inventory_stock(c_product, c_warehouse, 'purchase', 1, -1);
            v_ok := false; v_msg := 'no error raised';
        exception when others then
            v_ok := sqlstate = '22023'; v_msg := sqlstate || ': ' || sqlerrm;
        end;
        v_names := v_names || 'rejects negative unit cost'::text; v_passed := v_passed || v_ok; v_details := v_details || v_msg;

        -- T5. Insufficient available stock is rejected
        select * into v_inv from public.inventory where id = v_base_inventory.id;
        begin
            perform public.adjust_inventory_stock(c_product, c_warehouse, 'sale', v_inv.quantity - v_inv.reserved_quantity + 1);
            v_ok := false; v_msg := 'no error raised';
        exception when others then
            v_ok := sqlstate = 'P0001' and sqlerrm like 'Insufficient available stock%'; v_msg := sqlstate || ': ' || sqlerrm;
        end;
        v_names := v_names || 'rejects sale above available stock'::text; v_passed := v_passed || v_ok; v_details := v_details || v_msg;

        -- T6. Reserved units are protected: on-hand would cover it, available does not
        select * into v_reserved_inv
        from public.inventory
        where reserved_quantity > 0 and quantity - reserved_quantity > 0
        order by id
        limit 1;
        begin
            perform public.adjust_inventory_stock(v_reserved_inv.product_id, v_reserved_inv.warehouse_id, 'transfer_out',
                                                  v_reserved_inv.quantity - v_reserved_inv.reserved_quantity + 1);
            v_ok := false; v_msg := 'no error raised';
        exception when others then
            v_ok := sqlstate = 'P0001'; v_msg := sqlstate || ': ' || sqlerrm;
        end;
        v_names := v_names || 'respects reserved quantity'::text; v_passed := v_passed || v_ok;
        v_details := v_details || format('inventory %s: quantity %s, reserved %s; %s',
                                         v_reserved_inv.id, v_reserved_inv.quantity, v_reserved_inv.reserved_quantity, v_msg);

        -- T7. Outgoing movement of exactly the available quantity is allowed
        v_mv := public.adjust_inventory_stock(v_reserved_inv.product_id, v_reserved_inv.warehouse_id, 'transfer_out',
                                              v_reserved_inv.quantity - v_reserved_inv.reserved_quantity);
        select * into v_inv from public.inventory where id = v_reserved_inv.id;
        v_names := v_names || 'can ship exactly the available quantity'::text;
        v_passed := v_passed || (v_inv.quantity = v_reserved_inv.reserved_quantity
                                 and (select stock_status from public.v_inventory_overview where inventory_id = v_inv.id) = 'out_of_stock');
        v_details := v_details || format('quantity %s, reserved %s', v_inv.quantity, v_inv.reserved_quantity);

        -- T8. Atomicity: failed calls leave inventory and movements unchanged
        select count(*) into v_count from public.stock_movements;
        select * into v_inv from public.inventory where id = v_base_inventory.id;
        v_names := v_names || 'rejected calls change nothing'::text;
        v_passed := v_passed || (v_count = v_base_movements + 3 and v_inv.quantity = v_base_inventory.quantity + 20);
        v_details := v_details || format('%s new movements, quantity %s', v_count - v_base_movements, v_inv.quantity);

        -- T9. Atomicity: failure after the inventory UPDATE rolls the UPDATE back.
        -- A unit cost too large for numeric(12,2) fails on the movement INSERT,
        -- which runs after the inventory row has been updated.
        begin
            perform public.adjust_inventory_stock(c_product, c_warehouse, 'purchase', 40, 99999999999.99);
            v_ok := false; v_msg := 'no error raised';
        exception when others then
            v_ok := sqlstate = '22003'; v_msg := sqlstate || ': ' || sqlerrm;
        end;
        select * into v_inv from public.inventory where id = v_base_inventory.id;
        select count(*) into v_count from public.stock_movements;
        v_names := v_names || 'failure during insert rolls back the update'::text;
        v_passed := v_passed || (v_ok and v_inv.quantity = v_base_inventory.quantity + 20 and v_count = v_base_movements + 3);
        v_details := v_details || format('%s; quantity %s', v_msg, v_inv.quantity);

        raise exception using errcode = 'SFRBK', message = 'stock_management tests: rolling back test changes';
    exception
        when sqlstate 'SFRBK' then
            null;  -- expected: every change above is undone here
    end;

    -- After rollback: the baseline is intact
    select count(*) into v_count from public.stock_movements;
    select * into v_inv from public.inventory where id = v_base_inventory.id;
    v_names := v_names || 'baseline restored after test'::text;
    v_passed := v_passed || (v_count = v_base_movements
                             and v_inv.quantity = v_base_inventory.quantity
                             and v_inv.updated_at = v_base_inventory.updated_at
                             and not exists (select 1 from public.stock_movements where reference_number = 'PO-TEST-000001'));
    v_details := v_details || format('%s movements, quantity %s', v_count, v_inv.quantity);

    insert into sf_test_results (check_name, passed, detail)
    select n, p, d from unnest(v_names, v_passed, v_details) as t(n, p, d);
end;
$$;

-- Result -----------------------------------------------------------------------
do $$
declare
    v_failed text;
begin
    select string_agg(check_name, '; ' order by check_no) into v_failed from sf_test_results where not passed;
    if v_failed is not null then
        raise exception 'stock_management.sql FAILED: %', v_failed;
    end if;
end;
$$;

select check_no, check_name, case when passed then 'PASS' else 'FAIL' end as result, detail
from sf_test_results
order by check_no;
