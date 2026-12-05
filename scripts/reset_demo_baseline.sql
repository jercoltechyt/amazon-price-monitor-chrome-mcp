-- Resets live demo tables back to a clean baseline before re-running a fresh capture.

TRUNCATE TABLE public.price_alerts RESTART IDENTITY;
TRUNCATE TABLE public.price_snapshots RESTART IDENTITY;

DELETE FROM public.tracked_products
WHERE asin NOT IN ('B0863TXGM3', 'B09HM94VDS');

INSERT INTO public.tracked_products (
    asin, product_name, url, target_price, min_drop_amount, last_price, last_in_stock, last_checked_at, is_active
)
VALUES
    (
        'B0863TXGM3',
        'Sony WH-1000XM4 Wireless Noise Cancelling Headphones',
        'https://www.amazon.com/dp/B0863TXGM3',
        220.00,
        5.00,
        248.00,
        true,
        NULL,
        true
    ),
    (
        'B09HM94VDS',
        'Logitech MX Master 3S Wireless Mouse',
        'https://www.amazon.com/dp/B09HM94VDS',
        105.00,
        2.00,
        119.99,
        true,
        NULL,
        true
    )
ON CONFLICT (asin) DO UPDATE
SET
    product_name    = EXCLUDED.product_name,
    url             = EXCLUDED.url,
    target_price    = EXCLUDED.target_price,
    min_drop_amount = EXCLUDED.min_drop_amount,
    last_price      = EXCLUDED.last_price,
    last_in_stock   = EXCLUDED.last_in_stock,
    last_checked_at = NULL,
    is_active       = true;
