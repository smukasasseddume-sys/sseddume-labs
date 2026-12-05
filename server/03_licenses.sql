-- =====================================================================
-- Sseddume Labs: LICENCES + INSTALLER PASSWORD (owner control).
-- Copies the way TUKOLE v10 does it:
--   * every business needs a LICENCE KEY you made   AND   your INSTALLER MASTER PASSWORD
--   * one licence = one business; plan sets the worker and phone limits
--   * you can suspend or let a licence expire: that business's phones stop syncing
--   * wrong tries are throttled; the password is stored hashed and can never be read back
-- Run ONCE in Supabase > SQL Editor > New query > paste all > Run. Safe to run again.
-- Run it AFTER 01_setup.sql. (It replaces the earlier 03_install_control.sql.)
-- =====================================================================

create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;

-- ---- installer master password (hashed; the phones can never read it) ----
create table if not exists public.config (
  id text primary key default 'MAIN',
  installer_hash text not null
);

create or replace function public.set_installer_password(p_password text) returns void
language plpgsql security definer set search_path = public, extensions as $$
begin
  if p_password is null or length(p_password) < 8 then
    raise exception 'Use at least 8 characters (a long phrase is best).';
  end if;
  insert into public.config (id, installer_hash) values ('MAIN', crypt(p_password, gen_salt('bf', 12)))
  on conflict (id) do update set installer_hash = excluded.installer_hash;
end $$;

-- Start with a random, unusable password until you set your own (step 2 below).
do $$ begin
  perform set_config('search_path', 'public, extensions', true);
  if not exists (select 1 from public.config where id = 'MAIN') then
    perform public.set_installer_password(encode(gen_random_bytes(24), 'hex'));
  end if;
end $$;

-- ---- licences ----
create table if not exists public.licenses (
  license_key text primary key,
  plan        text not null default 'STARTER_3' check (plan in ('STARTER_3','PRO_6')),
  status      text not null default 'ACTIVE'    check (status in ('ACTIVE','SUSPENDED')),
  expires_at  timestamptz,
  max_workers int,                       -- leave empty to use the plan's number
  max_devices int,
  shop_id     uuid unique references public.shops(id) on delete set null,
  shop_name   text,
  claimed_at  timestamptz,
  note        text,                      -- who you gave it to
  created_at  timestamptz not null default now()
);
-- Plans made from plain words ("1 owner 2 workers") are stored as CUSTOM with their own limits.
alter table public.licenses drop constraint if exists licenses_plan_check;
alter table public.licenses add constraint licenses_plan_check check (plan in ('STARTER_3','PRO_6','CUSTOM'));
alter table public.shops add column if not exists license_key text references public.licenses(license_key);

-- Shops made before licences existed get a LEGACY licence (Pro plan) so nobody is locked out.
insert into public.licenses (license_key, plan, shop_id, shop_name, claimed_at, note)
select 'LEGACY-' || s.code, 'PRO_6', s.id, s.name, s.created_at, 'Created before licences existed'
from public.shops s where s.license_key is null
on conflict (license_key) do nothing;
update public.shops s set license_key = 'LEGACY-' || s.code where s.license_key is null;

-- ---- phones (seats) and wrong-try log ----
create table if not exists public.devices (
  shop_id   uuid not null references public.shops(id) on delete cascade,
  device_id text not null,
  label     text,
  role      text,
  last_seen timestamptz not null default now(),
  primary key (shop_id, device_id)
);
create table if not exists public.throttle_log (
  key text not null,
  at  timestamptz not null default now()
);
create index if not exists throttle_log_key_at on public.throttle_log (key, at);

-- Locked from phones completely: no policies, so only the server function can touch them.
alter table public.config        enable row level security;
alter table public.licenses      enable row level security;
alter table public.devices       enable row level security;
alter table public.throttle_log  enable row level security;
revoke all on public.config, public.licenses, public.devices, public.throttle_log from anon, authenticated;

-- ---- functions ----
create or replace function public.license_info(p_key text) returns jsonb
language sql stable security definer set search_path = public, extensions as $$
  select coalesce(
    (select jsonb_build_object(
        'found', true, 'plan', l.plan, 'status', l.status, 'expires_at', l.expires_at,
        'max_workers', coalesce(l.max_workers, case when l.plan = 'PRO_6' then 5 else 2 end),
        'max_devices', coalesce(l.max_devices, case when l.plan = 'PRO_6' then 6 else 3 end),
        'blocked', (l.status <> 'ACTIVE' or (l.expires_at is not null and l.expires_at < now())))
     from public.licenses l where l.license_key = p_key),
    jsonb_build_object('found', false, 'blocked', true))
$$;

create or replace function public.license_blocked(p_key text) returns boolean
language sql stable security definer set search_path = public, extensions as $$
  select coalesce((public.license_info(p_key) ->> 'blocked')::boolean, true)
$$;

-- Returns NULL when the installer password is right, otherwise an error code.
-- Limits: 30 wrong tries in 15 minutes for everyone, 8 per licence key, 8 per phone address.
create or replace function public.installer_check(p_pw text, p_license text, p_ip text) returns text
language plpgsql security definer set search_path = public, extensions as $$
declare
  h text;
  k1 text := 'inst:*';
  k2 text := 'inst:' || lower(coalesce(p_license, ''));
  k3 text := 'ip:' || coalesce(p_ip, 'unknown');
  w interval := interval '15 minutes';
begin
  if random() < 0.02 then delete from public.throttle_log where at < now() - interval '1 day'; end if;
  if (select count(*) from public.throttle_log where key = k1 and at > now() - w) >= 30
     or (select count(*) from public.throttle_log where key = k2 and at > now() - w) >= 8
     or (select count(*) from public.throttle_log where key = k3 and at > now() - w) >= 8 then
    return 'TOO_MANY_ATTEMPTS';
  end if;
  select installer_hash into h from public.config where id = 'MAIN';
  if h is null or p_pw is null or p_pw = '' or crypt(p_pw, h) <> h then
    insert into public.throttle_log (key) values (k1), (k2), (k3);
    return 'INVALID_INSTALLER_PASSWORD';
  end if;
  return null;
end $$;

-- Phone seats: a phone counts while it was seen in the last 14 days. The owner may always sign in.
create or replace function public.register_device(p_shop uuid, p_role text, p_device text, p_label text) returns text
language plpgsql security definer set search_path = public, extensions as $$
declare lk text; maxd int; n int; seat boolean := true;
begin
  select license_key into lk from public.shops where id = p_shop;
  if public.license_blocked(lk) then return 'LICENSE_BLOCKED'; end if;
  maxd := (public.license_info(lk) ->> 'max_devices')::int;
  if not exists (select 1 from public.devices where shop_id = p_shop and device_id = p_device) then
    select count(*) into n from public.devices where shop_id = p_shop and last_seen > now() - interval '14 days';
    if n >= maxd then seat := false; end if;
  end if;
  if not seat then
    return case when p_role = 'owner' then null else 'DEVICE_LIMIT' end;
  end if;
  insert into public.devices (shop_id, device_id, label, role, last_seen)
  values (p_shop, p_device, left(coalesce(p_label, ''), 80), p_role, now())
  on conflict (shop_id, device_id) do update set label = excluded.label, role = excluded.role, last_seen = now();
  return null;
end $$;

-- Only the server function (service key) may call these. Phones may not.
revoke all on function public.set_installer_password(text)                from public, anon, authenticated;
revoke all on function public.license_info(text)                          from public, anon, authenticated;
revoke all on function public.license_blocked(text)                       from public, anon, authenticated;
revoke all on function public.installer_check(text, text, text)           from public, anon, authenticated;
revoke all on function public.register_device(uuid, text, text, text)     from public, anon, authenticated;

-- A shop whose licence is suspended or expired can no longer read or write cloud data.
create or replace function public.my_shop() returns uuid
language sql stable security definer set search_path = public, extensions as $$
  select m.shop_id
  from public.members m
  join public.shops s on s.id = m.shop_id
  where m.user_id = auth.uid() and m.active and not public.license_blocked(s.license_key)
  limit 1
$$;

-- Clean up the earlier (v0.7) install-key tables if you had run that file.
alter table public.shops drop column if exists install_key_id;
alter table public.shops drop column if exists suspended;
drop table if exists public.install_keys;
drop table if exists public.activation_attempts;

-- ---------------------------------------------------------------------
-- WHAT YOU DO NOW (run each on its own, in a new query):
--
-- 1) SET YOUR INSTALLER MASTER PASSWORD (only you know it; give it only to people who install).
--    Do NOT save the real password in this file or in GitHub; type it in the SQL Editor only:
--      select public.set_installer_password('PUT-A-LONG-PASSWORD-HERE');
--
-- 2) MAKE A LICENCE. The easy way is in the app: on the "Create a shop" screen type the installer password
--    and the plan in words ("1 owner 2 workers") and the licence key is made for you. Or by hand:
--      insert into public.licenses (license_key, plan, note) values ('SSL-S01', 'STARTER_3', 'Kato Hardware');  -- owner + 2 workers, 3 phones
--      insert into public.licenses (license_key, plan, note) values ('SSL-P01', 'PRO_6',     'Nabirye Agro-vet'); -- owner + 5 workers, 6 phones
--    Give the customer: the LICENCE KEY and the INSTALLER PASSWORD. One licence = one business.
--
-- 3) SUSPEND, RENEW, EXPIRE:
--      update public.licenses set status = 'SUSPENDED' where license_key = 'SSL-S01';
--      update public.licenses set status = 'ACTIVE', expires_at = now() + interval '1 year' where license_key = 'SSL-S01';
--
-- 4) SEE EVERYONE:
--      select l.license_key, l.plan, l.status, l.expires_at, l.note, s.name as shop, s.code as shop_code
--      from public.licenses l left join public.shops s on s.id = l.shop_id order by l.created_at desc;
--
-- 5) FREE A PHONE SEAT (a phone also frees itself after 14 days unused):
--      delete from public.devices where shop_id = (select id from public.shops where code = 'ABC123');
-- ---------------------------------------------------------------------
