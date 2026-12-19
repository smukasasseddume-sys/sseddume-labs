-- =====================================================================
-- Sseddume Labs: cloud setup.  Run ONCE in Supabase > SQL Editor > New query > paste all > Run.
-- Safe to run again (it only creates what is missing).
-- =====================================================================

create extension if not exists pgcrypto;

-- One row per shop. Workers log in with the shop code + username + password.
create table if not exists public.shops (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  name text not null,
  created_at timestamptz not null default now()
);

-- The people of a shop (owner and workers). Written only by the team-admin function.
create table if not exists public.members (
  user_id uuid primary key references auth.users(id) on delete cascade,
  shop_id uuid not null references public.shops(id) on delete cascade,
  local_id text not null,                 -- the id the app uses for this person in every record
  username text not null,
  display_name text not null,
  role text not null check (role in ('owner','manager','cashier','stock')),
  perms text,                             -- null = the role's default permissions
  active boolean not null default true,
  created_at timestamptz not null default now(),
  unique (shop_id, local_id),
  unique (shop_id, username)
);

-- All shop data (products, sales, stock moves, payments...) as one record per row.
create table if not exists public.sync_records (
  shop_id uuid not null references public.shops(id) on delete cascade,
  tbl text not null,
  id text not null,
  data jsonb,
  deleted boolean not null default false,
  client_ts bigint not null,              -- when the phone made the change (the newest change wins)
  device text,
  server_seq bigint not null default 0,   -- order in which the server received it; phones pull by this
  primary key (shop_id, tbl, id)
);
create index if not exists sync_records_pull on public.sync_records (shop_id, server_seq);
create sequence if not exists public.sync_seq;

create or replace function public.sync_records_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  -- an older change never overwrites a newer one
  if tg_op = 'UPDATE' and new.client_ts < old.client_ts then
    return null;
  end if;
  new.server_seq := nextval('public.sync_seq');
  return new;
end $$;

grant usage, select on sequence public.sync_seq to authenticated;

drop trigger if exists sync_records_guard on public.sync_records;
create trigger sync_records_guard
  before insert or update on public.sync_records
  for each row execute function public.sync_records_guard();

-- Which shop does the logged-in person belong to?
create or replace function public.my_shop() returns uuid
language sql stable security definer set search_path = public as $$
  select shop_id from public.members where user_id = auth.uid() and active limit 1
$$;

-- Row level security: a person can only ever see and change their own shop's data.
alter table public.shops        enable row level security;
alter table public.members      enable row level security;
alter table public.sync_records enable row level security;

drop policy if exists shops_read on public.shops;
create policy shops_read on public.shops for select using (id = public.my_shop());

drop policy if exists members_read on public.members;
create policy members_read on public.members for select using (shop_id = public.my_shop());

drop policy if exists members_self on public.members;
create policy members_self on public.members for select using (user_id = auth.uid());

drop policy if exists sync_read on public.sync_records;
create policy sync_read on public.sync_records for select using (shop_id = public.my_shop());

drop policy if exists sync_insert on public.sync_records;
create policy sync_insert on public.sync_records for insert with check (shop_id = public.my_shop());

drop policy if exists sync_update on public.sync_records;
create policy sync_update on public.sync_records for update
  using (shop_id = public.my_shop()) with check (shop_id = public.my_shop());

-- Live updates: phones are told at once when another phone saves something.
do $$
begin
  alter publication supabase_realtime add table public.sync_records;
exception when duplicate_object then null;
end $$;
