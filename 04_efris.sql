-- =====================================================================
-- Sseddume Labs: URA EFRIS (fiscal receipts).  Run ONCE in Supabase > SQL Editor > New query > paste all > Run.
-- Safe to run again.
-- =====================================================================

-- One row per shop: its URA taxpayer details and its (encrypted) signing key.
-- Row level security is ON and there is NO policy, so phones can never read this table.
-- Only the "efris" Edge Function (which uses the secret service key) can.
create table if not exists public.efris_config (
  shop_id        uuid primary key references public.shops(id) on delete cascade,
  enabled        boolean not null default false,
  mode           text not null default 'test' check (mode in ('test','live')),
  tin            text not null default '',
  device_no      text not null default '',
  legal_name     text not null default '',
  business_name  text not null default '',
  address        text not null default '',
  phone          text not null default '',
  email          text not null default '',
  branch_id      text not null default '',
  default_unit   text not null default '',     -- URA measure-unit code used when a product has none
  default_category text not null default '',   -- URA commodity category id used when a product has none
  industry_code  text not null default '101',  -- 101 = general industry
  invoice_kind   text not null default '1',    -- 1 = invoice, 2 = receipt (use what your URA profile says)
  data_source    text not null default '103',  -- 103 = web service (API)
  key_enc        text,                          -- the private key, encrypted with EFRIS_MASTER_KEY
  key_hint       text,                          -- e.g. the certificate's name, so the owner can see what was saved
  aes_enc        text,                          -- URA's session key (encrypted the same way), refreshed when URA asks
  aes_at         timestamptz,
  updated_at     timestamptz not null default now()
);
alter table public.efris_config enable row level security;
revoke all on public.efris_config from anon, authenticated;

-- A short history of what was sent to URA and what came back (no keys, no secrets).
create table if not exists public.efris_log (
  id        bigint generated always as identity primary key,
  shop_id   uuid not null references public.shops(id) on delete cascade,
  at        timestamptz not null default now(),
  interface text not null,
  ref       text,
  ok        boolean not null,
  code      text,
  message   text
);
create index if not exists efris_log_shop on public.efris_log (shop_id, at desc);
alter table public.efris_log enable row level security;
revoke all on public.efris_log from anon, authenticated;

-- Keep the log small: drop entries older than 90 days whenever a new one is written.
create or replace function public.efris_log_trim() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  delete from public.efris_log where shop_id = new.shop_id and at < now() - interval '90 days';
  return null;
end $$;
drop trigger if exists efris_log_trim on public.efris_log;
create trigger efris_log_trim after insert on public.efris_log
  for each row execute function public.efris_log_trim();
