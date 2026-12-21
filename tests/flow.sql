-- Money flow: a client pays by number and ID, in every order it can happen.
do $$
declare r jsonb;
begin
  insert into licenses(license_key, plan, status, expires_at) values ('T1', 'CUSTOM', 'ACTIVE', now() - interval '1 day');
  insert into licenses(license_key, plan, status, expires_at) values ('T2', 'CUSTOM', 'ACTIVE', now() + interval '1 day');
  insert into payments(tx_ref, license_key, months, amount_ugx, provider, claim_tid) values
    ('P1', 'T1', 0, 500, 'momo_sms', '164121758728'),
    ('P2', 'T2', 0, 5000, 'momo_sms', 'APCUG999'),
    ('P3', 'T1', 1, 500, 'momo_sms', '164121758728'),
    ('P4', 'T2', 1, 20000, 'momo_sms', '164999000002');

  r := momo_match('164121758728');
  assert (r->>'ok')::boolean is not true, 'nothing is paid before the SMS arrives';
  insert into momo_sms(tid, amount_ugx, alt_id, body) values ('164121758728', 500, 'APCUG1', 'x');
  r := momo_match('164121758728');
  assert (r->>'ok')::boolean, 'paid once the SMS has arrived';
  assert (select status from payments where tx_ref = 'P1') = 'PAID', 'P1 is PAID';
  assert (select new_expires_at from payments where tx_ref = 'P1') > now() + interval '6 days', 'a week was added';
  assert (select expires_at from licenses where license_key = 'T1') > now() + interval '6 days', 'the licence was extended';

  r := momo_match('164121758728');
  assert (r->>'ok')::boolean is not true, 'the same ID cannot pay twice';
  assert (select status from payments where tx_ref = 'P3') = 'PENDING', 'a second claim on a used ID stays unpaid';

  insert into momo_sms(tid, amount_ugx, alt_id, body) values ('164999000001', 5000, 'APCUG999', 'y');
  r := momo_match('APCUG999');
  assert (r->>'ok')::boolean, 'the longer reference code works too';

  insert into momo_sms(tid, amount_ugx, body) values ('164999000002', 5000, 'z');
  r := momo_match('164999000002');
  assert (r->>'ok')::boolean is not true and (r->>'short')::boolean, 'too little money is refused';
end $$;
do $$ begin
  assert (select note from payments where tx_ref = 'P4') like '%5000%20000%', 'the shortfall is written on the payment';
end $$;
-- the columns the control room reads
select license_key, plan, status, expires_at, max_workers, shop_id, shop_name, note, created_at, awaiting_payment from licenses limit 1;
select id, code, name from shops limit 1;
select shop_id, role, active from members limit 1;
select shop_id, last_seen from devices limit 1;
select tx_ref, license_key, months, amount_ugx, status, provider, paid_at, created_at, claim_tid, note from payments limit 1;
select tid, amount_ugx, network, from_phone, received_at, used_ref from momo_sms limit 1;
select shop_id, at, interface, ref, code, message, ok from efris_log limit 1;
do $$ begin assert (select count(distinct proname) from pg_proc where proname in ('installer_check', 'license_info', 'apply_payment', 'momo_match')) = 4, 'the server functions exist'; end $$;

-- Licences that never end: only the listed ones stay lifetime; the rest get the trial and must pay.
do $$
declare n int;
begin
  insert into licenses(license_key, plan, status, expires_at) values
    ('N1', 'CUSTOM', 'ACTIVE', null), ('N2', 'CUSTOM', 'ACTIVE', null), ('N3', 'CUSTOM', 'SUSPENDED', null), ('N4', 'CUSTOM', 'ACTIVE', now() + interval '30 days');
  assert (select count(*) from licences_without_end_date() where license_key in ('N1', 'N2', 'N3', 'N4')) = 2, 'the list shows N1 and N2 only';
  select count(*) into n from move_to_paid_plans(array['N2'], 3) where license_key like 'N%';
  assert n = 1, 'only N1 is moved';
  assert (select expires_at from licenses where license_key = 'N1') between now() + interval '2 days' and now() + interval '4 days', 'N1 got 3 days';
  assert (select expires_at from licenses where license_key = 'N2') is null, 'N2 stays lifetime';
  assert (select expires_at from licenses where license_key = 'N3') is null, 'a suspended licence is not touched';
  assert (select count(*) from move_to_paid_plans(array['N2'], 3) where license_key like 'N%') = 0, 'running it twice changes nothing more';
end $$;
