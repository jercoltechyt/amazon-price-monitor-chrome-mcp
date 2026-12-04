-- ============================================================================
-- Seed 2 Real Amazon Tech SKUs for Live End-to-End Monitoring
-- Baseline values represent yesterday's recorded prices so the first live
-- Chrome MCP run triggers real deterministic Postgres alerts when prices drop
-- or stock runs out.
-- ============================================================================

insert into public.tracked_products (
    asin,
    product_name,
    url,
    target_price,
    min_drop_amount,
    last_price,
    last_in_stock,
    is_active
) values
(
    'B09HM94VDS',
    'Logitech MX Master 3S Wireless Mouse',
    'https://www.amazon.com/dp/B09HM94VDS',
    105.00,
    2.00,
    119.99,
    true,
    true
),
(
    'B07G4MNFS1',
    'Sony WH-1000XM3 Wireless Headphones',
    'https://www.amazon.com/dp/B07G4MNFS1',
    260.00,
    5.00,
    299.00,
    true,
    true
)
on conflict (asin) do update
set product_name    = excluded.product_name,
    url             = excluded.url,
    target_price    = excluded.target_price,
    min_drop_amount = excluded.min_drop_amount,
    last_price      = excluded.last_price,
    last_in_stock   = excluded.last_in_stock,
    is_active       = true;
