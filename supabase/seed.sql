-- =============================================================================
-- StockFlow: deterministic synthetic dataset
-- -----------------------------------------------------------------------------
-- Loads exactly 130,113 rows:
--   categories          8
--   suppliers         100
--   warehouses          5
--   products        5,000
--   inventory      25,000   (every product x every warehouse)
--   stock_movements 100,000
--
-- Determinism
--   * No random() calls. Every "random" draw is md5(<fixed key>) mapped to
--     [0, 1), so the same rows are produced on every run and every server.
--   * All timestamps are fixed. Stock movement history covers
--     2024-11-01 00:00 UTC to 2026-10-31 23:59 UTC (24 months).
--   * Primary keys are written explicitly and identity sequences are moved
--     past them at the end.
--
-- Safety
--   * The script refuses to run if any StockFlow table already contains rows.
--     It never truncates or deletes data.
--
-- Inventory snapshot vs. movement history
--   inventory holds the current stock snapshot as of 2026-10-31.
--   stock_movements is independent historical activity. The two are NOT
--   reconciled: summing movements does not reproduce inventory quantities.
--
-- All names, companies and references are fictional.
-- =============================================================================


-- Sections 0-6 run inside one DO block: the load is atomic (all or nothing),
-- and statements are planned one at a time, after the helper exists.
do $seed$
begin

-- -----------------------------------------------------------------------------
-- 0. Guard: only seed an empty schema
-- -----------------------------------------------------------------------------
    if exists (select 1 from public.categories)
       or exists (select 1 from public.suppliers)
       or exists (select 1 from public.warehouses)
       or exists (select 1 from public.products)
       or exists (select 1 from public.inventory)
       or exists (select 1 from public.stock_movements)
    then
        raise exception 'StockFlow seed aborted: one or more tables already contain data. The seed only runs against an empty schema and never deletes rows.';
    end if;


-- -----------------------------------------------------------------------------
-- Deterministic pseudo-random helper (session-local, dropped at the end)
-- Returns a value in [0, 1) derived from md5 of the key.
-- -----------------------------------------------------------------------------
    create or replace function pg_temp.sf_rand(p_key text)
    returns double precision
    language sql
    immutable
    as $fn$
        select ('x' || substr(md5(p_key), 1, 8))::bit(32)::bigint / 4294967296.0;
    $fn$;


-- -----------------------------------------------------------------------------
-- 1. Categories (8)
-- -----------------------------------------------------------------------------
insert into public.categories (id, name, description, created_at) values
    (1, 'Electronics',     'Monitors, computing peripherals, audio-visual and presentation equipment.', '2022-01-03 08:00:00+00'),
    (2, 'Office Supplies', 'Paper, writing instruments, filing and everyday office consumables.',     '2022-01-03 08:00:00+00'),
    (3, 'Furniture',       'Desks, seating, storage furniture and workspace fit-out items.',          '2022-01-03 08:00:00+00'),
    (4, 'Accessories',     'Cables, adapters, bags, stands and workstation accessories.',             '2022-01-03 08:00:00+00'),
    (5, 'Networking',      'Switches, routers, wireless access points and structured cabling.',       '2022-01-03 08:00:00+00'),
    (6, 'Storage',         'Solid-state and hard drives, removable media and archive storage.',       '2022-01-03 08:00:00+00'),
    (7, 'Tools',           'Hand and power tools, testers and installation equipment.',               '2022-01-03 08:00:00+00'),
    (8, 'Appliances',      'Break-room, cleaning and climate appliances for commercial sites.',       '2022-01-03 08:00:00+00');


-- -----------------------------------------------------------------------------
-- 2. Warehouses (5)
-- -----------------------------------------------------------------------------
insert into public.warehouses (id, name, warehouse_code, city, capacity, is_active, created_at) values
    (1, 'Accra Central Distribution Centre', 'ACC-01', 'Accra',    1600000, true, '2022-01-03 08:00:00+00'),
    (2, 'Tema Port Logistics Hub',           'TEM-01', 'Tema',     2000000, true, '2022-01-03 08:00:00+00'),
    (3, 'Kumasi Regional Warehouse',         'KSI-01', 'Kumasi',   1300000, true, '2022-02-14 08:00:00+00'),
    (4, 'Takoradi Coastal Depot',            'TKD-01', 'Takoradi',  900000, true, '2022-06-06 08:00:00+00'),
    (5, 'Tamale Northern Depot',             'TML-01', 'Tamale',    700000, true, '2023-01-09 08:00:00+00');


-- -----------------------------------------------------------------------------
-- 3. Suppliers (100) = 25 name stems x 4 company suffixes
-- -----------------------------------------------------------------------------
insert into public.suppliers (id, name, supplier_code, country, city, lead_time_days, is_active, created_at, updated_at)
select
    s.n,
    stems[((s.n - 1) % 25) + 1] || ' ' || suffixes[((s.n - 1) / 25) + 1],
    'SUP-' || lpad(s.n::text, 4, '0'),
    countries[s.loc],
    cities[s.loc],
    case when countries[s.loc] = 'Ghana'
         then 2 + floor(s.r_lead * 13)::int          -- 2-14 days
         else 18 + floor(s.r_lead * 58)::int         -- 18-75 days
    end,
    s.r_active >= 0.08,
    s.created_at,
    s.created_at + make_interval(days => floor(s.r_upd * 500)::int)
from (
    select
        n,
        1 + floor(pg_temp.sf_rand('supplier:' || n || ':location') * 20)::int as loc,
        pg_temp.sf_rand('supplier:' || n || ':lead')   as r_lead,
        pg_temp.sf_rand('supplier:' || n || ':active') as r_active,
        pg_temp.sf_rand('supplier:' || n || ':update') as r_upd,
        timestamptz '2022-01-10 09:00:00+00'
            + make_interval(days => floor(pg_temp.sf_rand('supplier:' || n || ':created') * 600)::int) as created_at
    from generate_series(1, 100) as n
) s
cross join (
    select
        array['Amberfield', 'Bluecrest', 'Cedarline', 'Dovewell', 'Eastmere',
              'Fernhill', 'Glenroc', 'Harborview', 'Ironleaf', 'Jadeport',
              'Kestrelton', 'Larkspur', 'Meridale', 'Northwind', 'Oakhaven',
              'Pinegate', 'Quillon', 'Redstone', 'Silverbay', 'Tidewater',
              'Umberlin', 'Valewood', 'Westford', 'Yellowcrest', 'Zephyrine'] as stems,
        array['Trading Ltd', 'Supply Co.', 'Distribution Ltd', 'Industries'] as suffixes,
        array['Ghana', 'Ghana', 'Ghana', 'Ghana', 'Ghana', 'Ghana', 'Ghana', 'Ghana',
              'China', 'China', 'China', 'United Arab Emirates', 'Nigeria', 'South Africa',
              'India', 'Turkey', 'Germany', 'United Kingdom', 'Cote d''Ivoire', 'Togo'] as countries,
        array['Accra', 'Accra', 'Tema', 'Tema', 'Kumasi', 'Takoradi', 'Accra', 'Kumasi',
              'Shenzhen', 'Guangzhou', 'Ningbo', 'Dubai', 'Lagos', 'Johannesburg',
              'Mumbai', 'Istanbul', 'Hamburg', 'Manchester', 'Abidjan', 'Lome'] as cities
) lists
order by s.n;


-- -----------------------------------------------------------------------------
-- 4. Products (5,000)
-- Category mix (approx.): Office Supplies 20%, Electronics 18%, Accessories 16%,
-- Tools 11%, Networking 10%, Furniture 9%, Storage 9%, Appliances 7%.
-- Prices are log-uniform within each category's GHS range.
-- -----------------------------------------------------------------------------
insert into public.products (
    id, sku, name, description, category_id, supplier_id,
    unit_price, reorder_level, is_active, created_at, updated_at
)
select
    d.n,
    c.code || '-' || lpad(d.n::text, 6, '0'),
    d.brand || ' ' || c.items[1 + floor(d.r_item * array_length(c.items, 1))::int]
            || ' ' || c.variants[1 + floor(d.r_variant * array_length(c.variants, 1))::int],
    c.descriptions[1 + floor(d.r_desc * array_length(c.descriptions, 1))::int]
        || ' ' || d.brand || ' '
        || lower(c.items[1 + floor(d.r_item * array_length(c.items, 1))::int])
        || ', ' || c.variants[1 + floor(d.r_variant * array_length(c.variants, 1))::int] || ' edition.',
    c.category_id,
    case when d.r_supplier_mode < 0.8
         then 1 + ((c.category_id - 1) * 12 + floor(d.r_supplier * 15)::int) % 100
         else 1 + floor(d.r_supplier * 100)::int
    end,
    greatest(
        1.00,
        floor(exp(ln(c.min_price) + d.r_price * (ln(c.max_price) - ln(c.min_price))))
            + (array[0.00, 0.50, 0.99, 0.95])[1 + floor(d.r_cents * 4)::int]
    )::numeric(12,2),
    (array[5, 10, 15, 20, 25, 30, 40, 50, 75])[1 + floor(d.r_reorder * 9)::int],
    d.r_active >= 0.06,
    d.created_at,
    least(d.created_at + make_interval(days => floor(d.r_upd * 700)::int),
          timestamptz '2026-10-31 18:00:00+00')
from (
    select
        n,
        (array['Arcline', 'Northvale', 'Kestrel', 'Lumora', 'Brightforge', 'Corvan', 'Halden',
               'Meridia', 'Onyxa', 'Pellam', 'Quorix', 'Ridgeway', 'Solvane', 'Tavira',
               'Vantro', 'Wexley', 'Zenmark', 'Ostrell', 'Bayfield', 'Cindra'])
            [1 + floor(pg_temp.sf_rand('product:' || n || ':brand') * 20)::int] as brand,
        pg_temp.sf_rand('product:' || n || ':category')      as r_category,
        pg_temp.sf_rand('product:' || n || ':item')          as r_item,
        pg_temp.sf_rand('product:' || n || ':variant')       as r_variant,
        pg_temp.sf_rand('product:' || n || ':description')   as r_desc,
        pg_temp.sf_rand('product:' || n || ':supplier-mode') as r_supplier_mode,
        pg_temp.sf_rand('product:' || n || ':supplier')      as r_supplier,
        pg_temp.sf_rand('product:' || n || ':price')         as r_price,
        pg_temp.sf_rand('product:' || n || ':cents')         as r_cents,
        pg_temp.sf_rand('product:' || n || ':reorder')       as r_reorder,
        pg_temp.sf_rand('product:' || n || ':active')        as r_active,
        pg_temp.sf_rand('product:' || n || ':update')        as r_upd,
        timestamptz '2022-01-03 08:00:00+00'
            + make_interval(days => floor(pg_temp.sf_rand('product:' || n || ':created') * 1000)::int,
                            secs => floor(pg_temp.sf_rand('product:' || n || ':created-time') * 36000)::int) as created_at
    from generate_series(1, 5000) as n
) d
cross join lateral (
    select *
    from (values
        (1::smallint, 'ELE', 0.18::float8, 150::numeric, 18000::numeric,
         array['27" 4K Monitor', '24" FHD Monitor', 'Wireless Keyboard', 'Ergonomic Mouse', 'USB-C Docking Station',
               'Noise-Cancelling Headset', 'HD Webcam', 'Portable Projector', 'Bluetooth Speaker',
               'Document Scanner', 'Laser Printer', '10" Tablet', 'Conference Speakerphone'],
         array['Pro', 'Plus', 'Lite', 'X2', 'S300', 'M550', 'Gen 3', 'Studio'],
         array['Business-grade device built for daily office use with a two-year warranty.',
               'Plug-and-play hardware compatible with all major operating systems.',
               'Energy-efficient electronics with low standby power consumption.',
               'Standard equipment for hybrid workstations and meeting rooms.']),
        (2::smallint, 'OFS', 0.38::float8, 5::numeric, 600::numeric,
         array['A4 Copy Paper (5 reams)', 'Gel Pen Set', 'Spiral Notebook', 'Desk Organizer', 'Sticky Notes Pack',
               'Heavy-Duty Stapler', 'Whiteboard Markers', 'Filing Folders (50)', 'Label Tape',
               'Shipping Envelopes (100)', 'Correction Tape', 'Binder Clips Assortment'],
         array['Standard', 'Premium', 'Recycled', 'Bulk', 'Assorted', 'Classic'],
         array['Everyday office consumable stocked for all regional sites.',
               'High-turnover supply item ordered in bulk to reduce unit cost.',
               'Made with recycled materials from certified sustainable sources.',
               'Standard stationery item listed in the procurement catalog.']),
        (3::smallint, 'FUR', 0.47::float8, 300::numeric, 25000::numeric,
         array['Ergonomic Office Chair', 'Sit-Stand Desk', 'Conference Table', 'Mobile Pedestal', '5-Tier Bookshelf',
               'Reception Sofa', 'Lateral Filing Cabinet', 'Dual Monitor Arm', 'Acoustic Partition',
               'Stacking Chair', 'Footrest'],
         array['Oak', 'Walnut', 'Graphite', 'White', 'Charcoal', 'Ash', 'Steel'],
         array['Commercial-grade furniture rated for continuous daily use.',
               'Ships flat-packed with tool-free assembly.',
               'Tested construction with a ten-year structural warranty.',
               'Modular design that matches the standard workspace fit-out kit.']),
        (4::smallint, 'ACC', 0.63::float8, 20::numeric, 1500::numeric,
         array['14" Laptop Sleeve', 'USB-C Cable 2m', 'HDMI Cable 3m', 'Laptop Stand', 'Wireless Charging Pad',
               'Cable Management Kit', 'Privacy Screen Filter', 'Travel Power Adapter', 'XL Desk Mat',
               'Keyboard Wrist Rest', 'Phone Mount', 'Power Bank 20000mAh'],
         array['Black', 'Slate', 'Silver', 'Navy', 'Sand', 'Midnight'],
         array['Accessory bundled with new-starter equipment kits.',
               'Durable accessory with reinforced connectors.',
               'Compact accessory suited to hot-desking and travel.',
               'Frequently requested item for workstation upgrades.']),
        (5::smallint, 'NET', 0.73::float8, 60::numeric, 30000::numeric,
         array['24-Port Gigabit Switch', '8-Port PoE Switch', 'Wi-Fi 6 Access Point', 'Wi-Fi 6E Access Point',
               'Edge Router', 'Cat6 Patch Cable 2m', 'SFP+ Fibre Transceiver', '48-Port Patch Panel',
               'Firewall Appliance', 'Mesh Wi-Fi Node'],
         array['Pro', 'Enterprise', 'SMB', 'Gen 2', 'AX3000', 'AX5400'],
         array['Managed networking hardware with centralised configuration.',
               'Rack-mountable equipment for branch and campus deployments.',
               'Certified for the standard network infrastructure blueprint.',
               'Supports VLAN tagging, QoS and remote firmware updates.']),
        (6::smallint, 'STO', 0.82::float8, 80::numeric, 15000::numeric,
         array['Portable SSD 1TB', 'Portable SSD 2TB', '4-Bay NAS Enclosure', 'Enterprise HDD 12TB',
               'USB Flash Drive 128GB', 'microSD Card 256GB', 'Archive Storage Box', 'LTO-9 Tape Cartridge',
               'NVMe SSD 2TB'],
         array['Pro', 'Rugged', 'Slim', 'Max', 'Edge', 'Vault'],
         array['Reliable storage media with hardware encryption support.',
               'High-endurance storage rated for continuous backup workloads.',
               'Compact storage for field teams and remote offices.',
               'Approved storage device for regulated data handling.']),
        (7::smallint, 'TLS', 0.93::float8, 40::numeric, 5000::numeric,
         array['18V Cordless Drill', 'Precision Screwdriver Set', 'Cable Tester', 'RJ45 Crimping Tool',
               'Digital Multimeter', 'Tool Bag', 'Handheld Label Printer', 'Laser Measure',
               'Socket Wrench Set', 'Utility Knife', 'Heat Gun'],
         array['Pro', 'Compact', 'Heavy Duty', 'Field', 'Workshop', 'Kit'],
         array['Field tool kept in regional maintenance kits.',
               'Professional-grade tool with ergonomic grip and safety lock.',
               'Calibrated tool supplied with carry case and spare parts.',
               'Standard equipment for on-site installation teams.']),
        (8::smallint, 'APL', 1.00::float8, 200::numeric, 20000::numeric,
         array['Espresso Machine', 'Water Dispenser', 'Microwave Oven', 'Compact Refrigerator', 'Air Purifier',
               'Electric Kettle', 'Slimline Dishwasher', 'Standing Fan', 'Paper Shredder', 'Split Air Conditioner'],
         array['Pro', 'Eco', 'Compact', 'Office', 'Plus', '2000'],
         array['Break-room appliance certified for commercial use.',
               'Energy-rated appliance with a two-year service plan.',
               'Office appliance included in the facilities refresh programme.',
               'Low-noise appliance suitable for open-plan workspaces.'])
    ) as catalog(category_id, code, cum_weight, min_price, max_price, items, variants, descriptions)
    where catalog.cum_weight > d.r_category
    order by catalog.cum_weight
    limit 1
) c
order by d.n;


-- -----------------------------------------------------------------------------
-- 5. Inventory (25,000) = every product in every warehouse
-- Status mix per record (approx.): 6% empty, 1% fully reserved, 12% low stock
-- (1..reorder_level available), remainder normal stock. Larger hubs hold more.
-- Inactive products are empty in about half of their warehouses.
-- -----------------------------------------------------------------------------
insert into public.inventory (id, product_id, warehouse_id, quantity, reserved_quantity, updated_at)
select
    (p.id - 1) * 5 + w.id,
    p.id,
    w.id,
    q.available + q.reserved,
    q.reserved,
    timestamptz '2026-09-01 07:00:00+00'
        + make_interval(days => floor(r.r_upd * 60)::int, secs => floor(r.r_time * 43200)::int)
from public.products p
cross join public.warehouses w
cross join lateral (
    select
        pg_temp.sf_rand('inventory:' || p.id || ':' || w.id || ':status')   as r_status,
        pg_temp.sf_rand('inventory:' || p.id || ':' || w.id || ':level')    as r_level,
        pg_temp.sf_rand('inventory:' || p.id || ':' || w.id || ':reserved') as r_reserved,
        pg_temp.sf_rand('inventory:' || p.id || ':' || w.id || ':update')   as r_upd,
        pg_temp.sf_rand('inventory:' || p.id || ':' || w.id || ':time')     as r_time,
        case w.id when 2 then 1.6 when 1 then 1.3 when 3 then 1.0 when 4 then 0.6 else 0.4 end as scale
) r
cross join lateral (
    select
        case
            when (not p.is_active and r.r_status < 0.5) or r.r_status < 0.06 then 0
            when r.r_status < 0.07 then 0
            when r.r_status < 0.19 then 1 + floor(r.r_level * p.reorder_level)::int
            else p.reorder_level + 1 + floor(r.r_level * p.reorder_level * 12 * r.scale)::int
        end as available,
        case
            when (not p.is_active and r.r_status < 0.5) or r.r_status < 0.06 then 0
            when r.r_status < 0.07 then 1 + floor(r.r_reserved * 20)::int
            when r.r_status < 0.19 then floor(r.r_reserved * 6)::int
            else floor(r.r_reserved * (p.reorder_level + 1) * 1.5)::int
        end as reserved
) q
order by p.id, w.id;


-- -----------------------------------------------------------------------------
-- 6. Stock movements (100,000)
-- Window: 2024-11-01 .. 2026-10-31 (UTC), business hours 06:30-19:00.
-- * Products: power-law popularity. A small set of products accounts for a
--   large share of movements; popular ids are scattered across the catalog.
-- * Warehouses: Tema 32%, Accra 28%, Kumasi 22%, Takoradi 11%, Tamale 7%.
-- * Types: sale 45%, purchase 18%, transfer_in 9%, transfer_out 9%,
--   return 7%, adjustment_in 6%, adjustment_out 6%.
-- * Dates: volume grows over time, plus peaks in mid-Nov to Dec and
--   March to mid-April.
-- * Ids follow chronological order (created_at, then draw number).
-- -----------------------------------------------------------------------------
insert into public.stock_movements (
    id, product_id, warehouse_id, movement_type, quantity, unit_cost,
    reference_number, notes, created_at
)
select
    row_number() over (order by m.created_at, m.n),
    m.product_id,
    m.warehouse_id,
    m.movement_type,
    m.quantity,
    case m.movement_type
        when 'purchase' then round(p.unit_price * (0.55 + m.r_cost * 0.20)::numeric, 2)
        when 'sale'     then p.unit_price
        when 'return'   then p.unit_price
        else round(p.unit_price * 0.65, 2)
    end::numeric(12,2),
    case m.movement_type
        when 'purchase' then 'PO-'
        when 'sale'     then 'SO-'
        when 'return'   then 'RMA-'
        when 'transfer_in'  then 'TRF-'
        when 'transfer_out' then 'TRF-'
        else 'ADJ-'
    end || to_char(m.created_at at time zone 'UTC', 'YYYY') || '-' || lpad(m.n::text, 6, '0'),
    case m.movement_type
        when 'adjustment_in'  then (array['Cycle count correction', 'Found during stock audit', 'Supplier over-shipment accepted'])[1 + floor(m.r_note * 3)::int]
        when 'adjustment_out' then (array['Damaged in handling', 'Cycle count correction', 'Obsolete stock written off'])[1 + floor(m.r_note * 3)::int]
        when 'return'         then 'Customer return: ' || (array['unopened', 'damaged packaging', 'wrong item shipped', 'faulty on arrival'])[1 + floor(m.r_note * 4)::int]
        when 'transfer_in'    then 'Inter-warehouse transfer received'
        when 'transfer_out'   then 'Inter-warehouse transfer dispatched'
        when 'purchase'       then case when m.r_note < 0.1 then 'Partial delivery' end
        else null
    end,
    m.created_at
from (
    select
        d.n,
        d.r_cost,
        d.r_note,
        1 + ((floor(5000 * power(d.r_product, 2.5))::int * 2039) % 5000) as product_id,
        case
            when d.r_warehouse < 0.32 then 2
            when d.r_warehouse < 0.60 then 1
            when d.r_warehouse < 0.82 then 3
            when d.r_warehouse < 0.93 then 4
            else 5
        end::smallint as warehouse_id,
        t.movement_type,
        case t.movement_type
            when 'sale'           then 1 + floor(power(d.r_qty, 2) * 40)::int
            when 'purchase'       then 50 + 10 * floor(d.r_qty * 56)::int
            when 'transfer_in'    then 10 + floor(d.r_qty * 191)::int
            when 'transfer_out'   then 10 + floor(d.r_qty * 191)::int
            when 'return'         then 1 + floor(d.r_qty * 15)::int
            else 1 + floor(d.r_qty * 25)::int
        end as quantity,
        (
            case
                when d.r_season < 0.22 then
                    case floor(d.r_peak * 4)::int
                        when 0 then date '2024-11-15' + floor(d.r_day * 47)::int
                        when 1 then date '2025-11-15' + floor(d.r_day * 47)::int
                        when 2 then date '2025-03-01' + floor(d.r_day * 46)::int
                        else        date '2026-03-01' + floor(d.r_day * 46)::int
                    end
                else date '2024-11-01' + floor(730 * power(d.r_day, 0.85))::int
            end
            + make_interval(secs => 23400 + floor(d.r_time * 45000)::int)
        ) at time zone 'UTC' as created_at
    from (
        select
            n,
            pg_temp.sf_rand('movement:' || n || ':product')   as r_product,
            pg_temp.sf_rand('movement:' || n || ':warehouse') as r_warehouse,
            pg_temp.sf_rand('movement:' || n || ':type')      as r_type,
            pg_temp.sf_rand('movement:' || n || ':quantity')  as r_qty,
            pg_temp.sf_rand('movement:' || n || ':season')    as r_season,
            pg_temp.sf_rand('movement:' || n || ':peak')      as r_peak,
            pg_temp.sf_rand('movement:' || n || ':day')       as r_day,
            pg_temp.sf_rand('movement:' || n || ':time')      as r_time,
            pg_temp.sf_rand('movement:' || n || ':cost')      as r_cost,
            pg_temp.sf_rand('movement:' || n || ':note')      as r_note
        from generate_series(1, 100000) as n
    ) d
    cross join lateral (
        select case
            when d.r_type < 0.45 then 'sale'
            when d.r_type < 0.63 then 'purchase'
            when d.r_type < 0.72 then 'transfer_in'
            when d.r_type < 0.81 then 'transfer_out'
            when d.r_type < 0.88 then 'return'
            when d.r_type < 0.94 then 'adjustment_in'
            else 'adjustment_out'
        end as movement_type
    ) t
) m
join public.products p on p.id = m.product_id
order by m.created_at, m.n;

    drop function pg_temp.sf_rand(text);
end;
$seed$;


-- -----------------------------------------------------------------------------
-- 7. Move identity sequences past the explicit ids
-- -----------------------------------------------------------------------------
select setval(pg_get_serial_sequence('public.categories', 'id'),      (select max(id) from public.categories));
select setval(pg_get_serial_sequence('public.suppliers', 'id'),       (select max(id) from public.suppliers));
select setval(pg_get_serial_sequence('public.warehouses', 'id'),      (select max(id) from public.warehouses));
select setval(pg_get_serial_sequence('public.products', 'id'),        (select max(id) from public.products));
select setval(pg_get_serial_sequence('public.inventory', 'id'),       (select max(id) from public.inventory));
select setval(pg_get_serial_sequence('public.stock_movements', 'id'), (select max(id) from public.stock_movements));


-- -----------------------------------------------------------------------------
-- 8. Refresh planner statistics
-- -----------------------------------------------------------------------------
analyze public.categories, public.suppliers, public.warehouses,
        public.products, public.inventory, public.stock_movements;


-- -----------------------------------------------------------------------------
-- 9. Load summary
-- -----------------------------------------------------------------------------
select 'categories' as table_name, count(*) as row_count from public.categories
union all select 'suppliers',       count(*) from public.suppliers
union all select 'warehouses',      count(*) from public.warehouses
union all select 'products',        count(*) from public.products
union all select 'inventory',       count(*) from public.inventory
union all select 'stock_movements', count(*) from public.stock_movements;
