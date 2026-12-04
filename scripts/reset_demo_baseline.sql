-- ============================================================================
-- Reset Demo Baseline (Run before re-recording or re-running live checks)
-- ============================================================================

truncate table public.price_alerts, public.price_snapshots restart identity;

update public.tracked_products
   set last_price = 119.99,
       last_in_stock = true,
       last_checked_at = null
 where asin = 'B09HM94VDS';

update public.tracked_products
   set last_price = 299.00,
       last_in_stock = true,
       last_checked_at = null
 where asin = 'B07G4MNFS1';
