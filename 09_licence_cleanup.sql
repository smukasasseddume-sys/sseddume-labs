-- Sseddume Labs 1.9.4: put licences that never end onto the paying plans.
-- Older licences were created with no end date, so they never expire. From now on a licence with no end date
-- is only for the ones you really mean as "lifetime".
--
-- STEP 1. See which licences have no end date (read this list carefully):
--     select * from public.licences_without_end_date();
-- STEP 2. Move every one of them to the paid plans, EXCEPT the keys you list as lifetime. Each moved shop gets
--         3 days (change the 3) and then has to choose a week, month, 3-month or year plan on the Pay screen:
--     select * from public.move_to_paid_plans(array['KEY-OF-A-LIFETIME-SHOP', 'ANOTHER-LIFETIME-KEY'], 3);
--     (use array[]::text[] if none of them is lifetime)
-- Run it once. Suspended licences and licences that already end on a date are never touched.

create or replace function public.licences_without_end_date()
returns table(license_key text, shop text, plan text, created_at timestamptz)
language sql security definer set search_path = public as $$
  select l.license_key,
         coalesce((select s.name from public.shops s where s.id = l.shop_id), l.shop_name, l.note, '(not used yet)'),
         l.plan, l.created_at
    from public.licenses l
   where l.expires_at is null and l.status = 'ACTIVE' and coalesce(l.awaiting_payment, false) = false
   order by l.created_at
$$;

create or replace function public.move_to_paid_plans(keep text[] default '{}', grace_days int default 3)
returns table(license_key text, shop text, ends_at timestamptz)
language sql security definer set search_path = public as $$
  update public.licenses l
     set expires_at = now() + make_interval(days => grace_days),
         note = left(coalesce(l.note, '') || ' [moved to paid plans ' || to_char(now(), 'YYYY-MM-DD') || ']', 240)
   where l.expires_at is null and l.status = 'ACTIVE' and coalesce(l.awaiting_payment, false) = false
     and not (l.license_key = any(keep))
  returning l.license_key,
            coalesce((select s.name from public.shops s where s.id = l.shop_id), l.shop_name, '(not used yet)'),
            l.expires_at
$$;

revoke all on function public.licences_without_end_date() from public, anon, authenticated;
revoke all on function public.move_to_paid_plans(text[], int) from public, anon, authenticated;
