-- ============================================================================
-- Autonomous Amazon Competitor Price Monitor (Chrome MCP + Supabase Realtime)
-- Deterministic Postgres Schema, AFTER INSERT Alert Trigger, RLS & Realtime
-- Safe to run multiple times (idempotent DDL).
-- ============================================================================

create extension if not exists pgcrypto;

-- 1. Tracked competitor SKUs
create table if not exists public.tracked_products (
    id uuid primary key default gen_random_uuid(),
    asin text not null unique check (asin ~ '^[A-Z0-9]{10}$'),
    product_name text not null,
    url text not null,
    target_price numeric(10, 2) check (target_price is null or target_price > 0),
    min_drop_amount numeric(10, 2) not null default 1.00 check (min_drop_amount >= 0),
    last_price numeric(10, 2) check (last_price is null or last_price > 0),
    last_in_stock boolean not null default true,
    last_checked_at timestamptz,
    is_active boolean not null default true,
    created_at timestamptz not null default now()
);

-- 2. Raw point-in-time extraction snapshots written by the AI agent
create table if not exists public.price_snapshots (
    id bigint generated always as identity primary key,
    product_id uuid not null references public.tracked_products(id) on delete cascade,
    price_numeric numeric(10, 2),
    currency text not null default 'USD',
    in_stock boolean not null default false,
    stock_label text,
    status text not null check (status in ('ok', 'parse_error', 'captcha_blocked')),
    token_count integer check (token_count is null or token_count >= 0),
    checked_at timestamptz not null default now()
);

create index if not exists idx_price_snapshots_product_checked
    on public.price_snapshots (product_id, checked_at desc);

-- 3. Deterministic alerts generated ONLY by Postgres (zero LLM arithmetic)
create table if not exists public.price_alerts (
    id bigint generated always as identity primary key,
    product_id uuid not null references public.tracked_products(id) on delete cascade,
    alert_type text not null check (
        alert_type in ('price_drop', 'out_of_stock', 'back_in_stock', 'below_target')
    ),
    previous_price numeric(10, 2),
    new_price numeric(10, 2),
    delta_amount numeric(10, 2),
    delta_pct numeric(6, 2),
    created_at timestamptz not null default now(),
    notified boolean not null default false
);

create index if not exists idx_price_alerts_created
    on public.price_alerts (created_at desc);

-- ============================================================================
-- Deterministic Trigger: Validates inputs, blocks false zeros, computes deltas
-- ============================================================================
create or replace function public.handle_price_snapshot()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
    v_product public.tracked_products%rowtype;
    v_valid_price boolean;
    v_delta_amount numeric(10, 2);
    v_delta_pct numeric(6, 2);
begin
    -- Lock the parent row so concurrent snapshot inserts stay serialized
    select *
      into v_product
      from public.tracked_products
     where id = new.product_id
     for update;

    if not found then
        return new;
    end if;

    -- Guard 1: Never mutate baseline price/stock or emit alerts on parse/CAPTCHA errors
    if new.status <> 'ok' then
        update public.tracked_products
           set last_checked_at = new.checked_at
         where id = new.product_id;
        return new;
    end if;

    -- Guard 2: Only trust strictly positive prices (blocks NULL, 0.00, and negative values)
    v_valid_price := (new.price_numeric is not null and new.price_numeric > 0);

    -- Rule A: Stock-out transition (TRUE -> FALSE)
    if v_product.last_in_stock is true and new.in_stock is false then
        insert into public.price_alerts (
            product_id, alert_type, previous_price, new_price, delta_amount, delta_pct
        ) values (
            new.product_id,
            'out_of_stock',
            v_product.last_price,
            case when v_valid_price then new.price_numeric else null end,
            null,
            null
        );
    -- Rule B: Back-in-stock transition (FALSE -> TRUE)
    elsif v_product.last_in_stock is false and new.in_stock is true then
        insert into public.price_alerts (
            product_id, alert_type, previous_price, new_price, delta_amount, delta_pct
        ) values (
            new.product_id,
            'back_in_stock',
            v_product.last_price,
            case when v_valid_price then new.price_numeric else null end,
            null,
            null
        );
    end if;

    -- Rule C & D: Price drop and target threshold checks (ONLY with valid positive price)
    if v_valid_price then
        if v_product.last_price is not null and new.price_numeric < v_product.last_price then
            v_delta_amount := round(new.price_numeric - v_product.last_price, 2);
            v_delta_pct := round(((new.price_numeric - v_product.last_price) / v_product.last_price) * 100.0, 2);

            if abs(v_delta_amount) >= coalesce(v_product.min_drop_amount, 1.00) then
                insert into public.price_alerts (
                    product_id, alert_type, previous_price, new_price, delta_amount, delta_pct
                ) values (
                    new.product_id,
                    'price_drop',
                    v_product.last_price,
                    new.price_numeric,
                    v_delta_amount,
                    v_delta_pct
                );
            end if;
        end if;

        if v_product.target_price is not null
           and new.price_numeric <= v_product.target_price
           and (v_product.last_price is null or v_product.last_price > v_product.target_price) then
            v_delta_amount := case
                when v_product.last_price is not null then round(new.price_numeric - v_product.last_price, 2)
                else round(new.price_numeric - v_product.target_price, 2)
            end;
            v_delta_pct := case
                when v_product.last_price is not null and v_product.last_price > 0
                    then round(((new.price_numeric - v_product.last_price) / v_product.last_price) * 100.0, 2)
                else round(((new.price_numeric - v_product.target_price) / v_product.target_price) * 100.0, 2)
            end;

            insert into public.price_alerts (
                product_id, alert_type, previous_price, new_price, delta_amount, delta_pct
            ) values (
                new.product_id,
                'below_target',
                v_product.last_price,
                new.price_numeric,
                v_delta_amount,
                v_delta_pct
            );
        end if;
    end if;

    -- Safe state update: preserve previous last_price whenever current snapshot has no valid price
    update public.tracked_products
       set last_price = case when v_valid_price then new.price_numeric else v_product.last_price end,
           last_in_stock = new.in_stock,
           last_checked_at = new.checked_at
     where id = new.product_id;

    return new;
end;
$$;

drop trigger if exists trg_price_snapshots_after_insert on public.price_snapshots;

create trigger trg_price_snapshots_after_insert
after insert on public.price_snapshots
for each row
execute function public.handle_price_snapshot();

-- ============================================================================
-- Row Level Security + Read-Only Grants (Dashboard Publishable/Anon Key)
-- ============================================================================
grant usage on schema public to anon, authenticated;
grant select on public.tracked_products, public.price_snapshots, public.price_alerts to anon, authenticated;

alter table public.tracked_products enable row level security;
alter table public.price_snapshots enable row level security;
alter table public.price_alerts enable row level security;

drop policy if exists "dashboard_read_tracked_products" on public.tracked_products;
create policy "dashboard_read_tracked_products"
    on public.tracked_products for select
    to anon, authenticated
    using (true);

drop policy if exists "dashboard_read_price_snapshots" on public.price_snapshots;
create policy "dashboard_read_price_snapshots"
    on public.price_snapshots for select
    to anon, authenticated
    using (true);

drop policy if exists "dashboard_read_price_alerts" on public.price_alerts;
create policy "dashboard_read_price_alerts"
    on public.price_alerts for select
    to anon, authenticated
    using (true);

-- ============================================================================
-- Supabase Realtime Publication (Idempotent)
-- ============================================================================
do $$
declare
    tbl text;
begin
    foreach tbl in array array['tracked_products', 'price_snapshots', 'price_alerts'] loop
        if not exists (
            select 1
              from pg_publication_tables
             where pubname = 'supabase_realtime'
               and schemaname = 'public'
               and tablename = tbl
        ) then
            execute format('alter publication supabase_realtime add table public.%I', tbl);
        end if;
    end loop;
end;
$$;
