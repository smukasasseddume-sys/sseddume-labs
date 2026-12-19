-- Sseddume Labs 1.9.1: pay by sending money to your MTN / Airtel number, then typing the transaction ID.
-- Run once in Supabase > SQL Editor (after 05_payments.sql). Safe to run again.
alter table public.payments add column if not exists claim_tid text;
create index if not exists payments_claim_tid_idx on public.payments (claim_tid) where claim_tid is not null;

create table if not exists public.momo_sms (
  tid         text primary key,          -- the operator's transaction ID, upper case, letters and digits only
  amount_ugx  int  not null,
  network     text,
  from_phone  text,
  body        text not null,
  used_ref    text,                      -- the payment it paid for; an ID can pay only once
  received_at timestamptz not null default now()
);
alter table public.momo_sms enable row level security;
revoke all on public.momo_sms from anon, authenticated;
alter table public.momo_sms add column if not exists alt_id text;   -- Airtel's longer reference code, accepted too
create index if not exists momo_sms_alt_idx on public.momo_sms (alt_id) where alt_id is not null;

-- A received SMS and a client's claim with the same ID, and enough money: switch the licence on.
create or replace function public.momo_match(p_tid text) returns jsonb
language plpgsql security definer set search_path = public, extensions as $$
declare s public.momo_sms; p public.payments;
begin
  select * into s from public.momo_sms where tid = p_tid or alt_id = p_tid order by (tid = p_tid) desc limit 1 for update;
  if not found or s.used_ref is not null then return jsonb_build_object('ok', false); end if;
  select * into p from public.payments where claim_tid = p_tid and status = 'PENDING' and provider = 'momo_sms'
    order by created_at limit 1 for update;
  if not found then return jsonb_build_object('ok', false); end if;
  if s.amount_ugx < p.amount_ugx then
    update public.payments set note = 'ID ' || p_tid || ': received ' || s.amount_ugx || ' but ' || p.amount_ugx || ' is needed'
    where tx_ref = p.tx_ref;
    return jsonb_build_object('ok', false, 'short', true);
  end if;
  update public.momo_sms set used_ref = p.tx_ref where tid = s.tid;
  return public.apply_payment(p.tx_ref, 'momo:' || p_tid);
end $$;
revoke all on function public.momo_match(text) from public, anon, authenticated;
