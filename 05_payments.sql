-- =====================================================================
-- Sseddume Labs: PAYMENTS (MTN MoMo / Airtel Money / card) that switch licences on by themselves.
-- How it works: the client taps Pay -> a hosted checkout page opens (the provider shows the MoMo / Airtel
-- prompt) -> the provider tells your server "paid" -> the server checks it with the provider and
-- extends the licence here. No payment code runs on the phones.
-- Run ONCE in Supabase > SQL Editor > New query > paste all > Run. Safe to run again.
-- Run it AFTER 03_licenses.sql.
-- =====================================================================

-- A licence can be made "awaiting payment": it starts switched off and the first payment switches it on.
alter table public.licenses add column if not exists awaiting_payment boolean not null default false;
-- Optional price per month for ONE licence (UGX). Beats the price list below. Handy for CUSTOM plans.
alter table public.licenses add column if not exists monthly_price int check (monthly_price is null or monthly_price >= 500);

-- ---- price list: what each plan costs for 1, 3, 6, 12 months (UGX). YOU decide the numbers. ----
create table if not exists public.pay_prices (
  plan       text not null,
  months     int  not null check (months between 1 and 36),
  amount_ugx int  not null check (amount_ugx >= 500),
  primary key (plan, months)
);

-- ---- every payment attempt and its result. Kept even if a licence is deleted (it is money). ----
create table if not exists public.payments (
  tx_ref         text primary key,
  license_key    text not null,
  months         int  not null,
  amount_ugx     int  not null,
  status         text not null default 'PENDING' check (status in ('PENDING', 'PAID')),
  provider       text not null default 'flutterwave',
  provider_id    text,
  paid_at        timestamptz,
  new_expires_at timestamptz,
  checked_at     timestamptz,
  note           text,
  created_at     timestamptz not null default now()
);
create index if not exists payments_license_idx on public.payments (license_key, created_at desc);

-- Locked from phones completely: only the server function (service key) can touch these.
alter table public.pay_prices enable row level security;
alter table public.payments   enable row level security;
revoke all on public.pay_prices, public.payments from anon, authenticated;

-- ---- the one place a paid payment becomes licence time. Safe to call twice for the same payment. ----
create or replace function public.apply_payment(p_ref text, p_provider_id text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare
  p public.payments;
  l public.licenses;
  base timestamptz;
  newexp timestamptz;
  held boolean := false;
begin
  select * into p from public.payments where tx_ref = p_ref for update;
  if not found then return jsonb_build_object('error', 'unknown_payment'); end if;
  if p.status = 'PAID' then
    return jsonb_build_object('ok', true, 'already', true, 'expires_at', p.new_expires_at);
  end if;

  select * into l from public.licenses where license_key = p.license_key for update;
  if not found then
    update public.payments set status = 'PAID', provider_id = p_provider_id, paid_at = now(),
      note = 'PAID but the licence no longer exists: refund the client or make a new licence'
    where tx_ref = p_ref;
    return jsonb_build_object('error', 'license_gone');
  end if;

  -- A licence with no end date (lifetime) is never turned into a dated one by a payment.
  if l.expires_at is null and l.status = 'ACTIVE' and not l.awaiting_payment then
    update public.payments set status = 'PAID', provider_id = p_provider_id, paid_at = now(),
      note = 'PAID but this licence has no end date, so nothing was extended: refund or adjust by hand'
    where tx_ref = p_ref;
    return jsonb_build_object('ok', true, 'expires_at', null);
  end if;

  -- Time is added on top of what is left, so paying early never wastes days.
  base := greatest(coalesce(l.expires_at, now()), now());
  newexp := base + make_interval(months => p.months, weeks => case when p.months = 0 then 1 else 0 end);

  if l.status = 'ACTIVE' or l.awaiting_payment then
    update public.licenses set expires_at = newexp, status = 'ACTIVE', awaiting_payment = false
    where license_key = l.license_key;
  else
    -- YOU suspended this licence on purpose: money is kept, time is added, but it stays suspended.
    held := true;
    update public.licenses set expires_at = newexp where license_key = l.license_key;
  end if;

  update public.payments set status = 'PAID', provider_id = p_provider_id, paid_at = now(), new_expires_at = newexp,
    note = case when held then 'Paid, but you had SUSPENDED this licence, so it was NOT switched back on' else null end
  where tx_ref = p_ref;
  return jsonb_build_object('ok', true, 'expires_at', newexp, 'held', held);
end $$;
revoke all on function public.apply_payment(text, text) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- WHAT YOU DO NOW (each in its own new query):
--
-- 1) SET YOUR PRICES (UGX). The numbers below are EXAMPLES ONLY: change them before you run this.
--      insert into public.pay_prices (plan, months, amount_ugx) values
--        ('STARTER_3', 1,  30000), ('STARTER_3', 3,  80000), ('STARTER_3', 6, 150000), ('STARTER_3', 12, 280000),
--        ('PRO_6',     1,  60000), ('PRO_6',     3, 165000), ('PRO_6',     6, 310000), ('PRO_6',     12, 580000)
--      on conflict (plan, months) do update set amount_ugx = excluded.amount_ugx;
--
--    A CUSTOM licence (made from words like "1 owner 3 workers") has no list price. Give it a price per month:
--      update public.licenses set monthly_price = 45000 where license_key = 'SSL-XXXX-XXXX';
--
-- 2) SEE WHO PAID:
--      select p.created_at, p.license_key, l.note as client, p.months, p.amount_ugx, p.status, p.paid_at, p.note
--      from public.payments p left join public.licenses l on l.license_key = p.license_key
--      order by p.created_at desc limit 50;
--
-- 3) A LICENCE THAT SWITCHES ON WHEN PAID: in the installer console tap New licence and add "pay first", e.g.
--      1 owner 2 workers, pay first
--    or by hand:
--      update public.licenses set status = 'SUSPENDED', awaiting_payment = true, expires_at = null where license_key = 'SSL-XXXX-XXXX';
-- ---------------------------------------------------------------------
