// Sseddume Labs: "pay" Edge Function.
// Takes payments for licences (MTN MoMo, Airtel Money, card) through the provider's HOSTED checkout page,
// then switches the licence on by itself when the provider says the money arrived.
//
// Nothing about payments runs on the phones: the app only asks this function for a link and later asks
// "did it work?". The provider's secret key never leaves this server.
//
// Deploy as a function named exactly "pay" with "Verify JWT" switched OFF (like team-admin and efris).
// The function does its own checks:
//   * the provider's webhook must carry your secret hash (header "verif-hash"), AND the payment is then
//     checked again directly with the provider before anything is switched on;
//   * the price is worked out here from your price list, never taken from the phone.
//
// Secrets to add (Edge Functions > Secrets):
//   FLW_SECRET_KEY   = the provider's secret key (Flutterwave: Settings > API keys; use the TEST one first)
//   FLW_SECRET_HASH  = any long random text YOU make up; type the same text in Flutterwave > Settings > Webhooks
//   PAY_REDIRECT_URL = (optional) where the customer's browser lands after paying, e.g. your website page
//
// The provider is hidden behind createLink() and verifyTx() below. To use a different one
// (Pesapal, DPO...) change only those two functions.
import { createClient } from "npm:@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;

function serviceKey(): string {
  const custom = Deno.env.get("SB_SERVICE_KEY");
  if (custom) return custom;
  try {
    const keys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}");
    if (typeof keys.default === "string") return keys.default;
    const first = Object.values(keys)[0];
    if (typeof first === "string") return first;
  } catch (_e) {
    // fall through to the older name
  }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
}

const admin = createClient(SUPABASE_URL, serviceKey(), {
  auth: { persistSession: false, autoRefreshToken: false },
});

const FLW_SECRET_KEY = Deno.env.get("FLW_SECRET_KEY") ?? "";
const FLW_SECRET_HASH = Deno.env.get("FLW_SECRET_HASH") ?? "";
const REDIRECT_URL = Deno.env.get("PAY_REDIRECT_URL") ?? "https://wa.me/256702925555";
const MOMO_MTN = Deno.env.get("MOMO_MTN_NUMBER") ?? "";
const MOMO_AIRTEL = Deno.env.get("MOMO_AIRTEL_NUMBER") ?? "";
const MOMO_NAME = Deno.env.get("MOMO_NAME") ?? "SSEDDUME LABS";
const CURRENCY = "UGX";
const FLW = "https://api.flutterwave.com/v3";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};
const reply = (body: Record<string, unknown>) =>
  new Response(JSON.stringify(body), {
    status: 200,
    headers: { ...cors, "Content-Type": "application/json" },
  });
const fail = (code: string) => reply({ error: code });

// ------------------------------------------------------------------ helpers

function clientIp(req: Request): string {
  return (req.headers.get("x-forwarded-for") ?? "unknown").split(",")[0].trim();
}

// Same-length, same-time comparison so the secret hash cannot be guessed letter by letter.
function safeEq(a: string, b: string): boolean {
  const x = new TextEncoder().encode(a);
  const y = new TextEncoder().encode(b);
  let diff = x.length ^ y.length;
  const n = Math.max(x.length, y.length);
  for (let i = 0; i < n; i++) diff |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return diff === 0;
}

// 25 payment starts / price looks per 15 minutes per phone address.
async function throttled(req: Request): Promise<boolean> {
  const key = "pay:" + clientIp(req);
  const since = new Date(Date.now() - 15 * 60 * 1000).toISOString();
  const { count } = await admin.from("throttle_log").select("key", { count: "exact", head: true })
    .eq("key", key).gte("at", since);
  if ((count ?? 0) >= 25) return true;
  await admin.from("throttle_log").insert({ key });
  return false;
}

// The signed-in owner making the request, if any (an owner may pay without typing the licence key).
// deno-lint-ignore no-explicit-any
async function ownerOf(req: Request): Promise<any | null> {
  const token = (req.headers.get("Authorization") ?? "").replace("Bearer ", "");
  if (!token) return null;
  const { data, error } = await admin.auth.getUser(token);
  if (error || !data.user) return null;
  const { data: m } = await admin.from("members").select("*").eq("user_id", data.user.id).maybeSingle();
  return m && m.active && m.role === "owner" ? m : null;
}

// deno-lint-ignore no-explicit-any
async function findLicense(b: any, req: Request): Promise<any | string> {
  let key = "";
  const me = await ownerOf(req);
  if (me) {
    const { data: s } = await admin.from("shops").select("license_key").eq("id", me.shop_id).maybeSingle();
    key = s?.license_key ?? "";
  } else {
    key = String(b.license_key ?? "").trim().toUpperCase();
  }
  if (!key) return "not_allowed";
  const { data: lic } = await admin.from("licenses").select("*").eq("license_key", key).maybeSingle();
  return lic ?? "invalid_license";
}

// What this licence can pay for: [{months, amount}] from your price list (or its own monthly price).
// deno-lint-ignore no-explicit-any
async function priceOptions(lic: any): Promise<{ months: number; amount: number }[]> {
  // months: 0 = one week, 1 = one month, 12 = one year. Prices are per shop.
  if (lic.monthly_price) {
    return [{ months: 1, amount: lic.monthly_price }, { months: 12, amount: lic.monthly_price * 11 }];
  }
  const w = lic.max_workers ?? (lic.plan === "PRO_6" ? 5 : 2);
  const week = w <= 2 ? 5000 : w <= 5 ? 10000 : 10000 + 2000 * (w - 5);
  return [{ months: 0, amount: week }, { months: 1, amount: week * 4 }, { months: 3, amount: week * 11 }, { months: 12, amount: week * 44 }];
}

// deno-lint-ignore no-explicit-any
function payProblem(lic: any): string | null {
  const lifetime = !lic.expires_at && lic.status === "ACTIVE" && !lic.awaiting_payment;
  if (lifetime) return "pay_lifetime";
  // Suspended by you on purpose (not "awaiting payment"): the client must talk to you first.
  if (lic.status !== "ACTIVE" && !lic.awaiting_payment) return "license_suspended";
  return null;
}

function newRef(): string {
  const chars = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
  const bytes = crypto.getRandomValues(new Uint8Array(12));
  let s = "";
  for (const x of bytes) s += chars[x % chars.length];
  return "SSLP-" + s;
}

// ------------------------------------------------------------------ the provider (Flutterwave v3)

// Makes the hosted checkout page. The customer chooses MTN or Airtel (or card) on the provider's own page.
async function createLink(p: {
  ref: string; amount: number; email: string; name: string; phone: string; title: string; note: string;
}): Promise<string | null> {
  if (!FLW_SECRET_KEY) return null;
  const res = await fetch(`${FLW}/payments`, {
    method: "POST",
    headers: { Authorization: `Bearer ${FLW_SECRET_KEY}`, "Content-Type": "application/json" },
    body: JSON.stringify({
      tx_ref: p.ref,
      amount: p.amount,
      currency: CURRENCY,
      redirect_url: REDIRECT_URL,
      payment_options: "mobilemoneyuganda,card",
      customer: { email: p.email, name: p.name, phonenumber: p.phone || undefined },
      customizations: { title: p.title, description: p.note },
    }),
  });
  const j = await res.json().catch(() => null);
  const link = j?.data?.link;
  return j?.status === "success" && typeof link === "string" ? link : null;
}

// Asks the provider directly what happened to this payment. This, not the webhook body, is what we trust.
async function verifyTx(ref: string): Promise<{ state: "successful" | "other"; amount: number; currency: string; id: string }> {
  const res = await fetch(`${FLW}/transactions/verify_by_reference?tx_ref=${encodeURIComponent(ref)}`, {
    headers: { Authorization: `Bearer ${FLW_SECRET_KEY}` },
  });
  const j = await res.json().catch(() => null);
  const d = j?.data;
  if (j?.status === "success" && d && d.tx_ref === ref && d.status === "successful") {
    return { state: "successful", amount: Number(d.amount), currency: String(d.currency), id: String(d.id ?? "") };
  }
  return { state: "other", amount: 0, currency: "", id: "" };
}

// ------------------------------------------------------------------ settle: check with the provider, then switch on

type Settled = { status: "PAID" | "PENDING" | "REVIEW" | "UNKNOWN"; expires_at?: string | null };

async function settle(ref: string, force = false): Promise<Settled> {
  const { data: p } = await admin.from("payments").select("*").eq("tx_ref", ref).maybeSingle();
  if (!p) return { status: "UNKNOWN" };
  if (p.status === "PAID") return { status: "PAID", expires_at: p.new_expires_at };
  if (p.provider === "momo_sms") return { status: "PENDING" }; // settled by the momo-sms function

  // Do not hammer the provider when the app asks every few seconds.
  if (!force && p.checked_at && Date.now() - new Date(p.checked_at).getTime() < 4000) return { status: "PENDING" };
  await admin.from("payments").update({ checked_at: new Date().toISOString() }).eq("tx_ref", ref);

  if (!FLW_SECRET_KEY) return { status: "PENDING" };
  const v = await verifyTx(ref);
  if (v.state !== "successful") return { status: "PENDING" };
  if (v.currency !== CURRENCY || v.amount < p.amount_ugx) {
    await admin.from("payments").update({
      note: `Provider says ${v.amount} ${v.currency} but ${p.amount_ugx} ${CURRENCY} was expected: check by hand`,
    }).eq("tx_ref", ref);
    return { status: "REVIEW" };
  }
  const { data, error } = await admin.rpc("apply_payment", { p_ref: ref, p_provider_id: v.id });
  if (error || !data || data.error) return { status: "PENDING" };
  return { status: "PAID", expires_at: data.expires_at ?? null };
}

// ------------------------------------------------------------------ actions

// Any signed-in owner or worker: when does this shop's paid time end?
async function subState(req: Request) {
  const token = (req.headers.get("Authorization") ?? "").replace("Bearer ", "");
  const { data } = await admin.auth.getUser(token);
  if (!data?.user) return fail("not_allowed");
  const { data: m } = await admin.from("members").select("shop_id,active").eq("user_id", data.user.id).maybeSingle();
  if (!m?.active) return fail("not_allowed");
  const { data: s } = await admin.from("shops").select("license_key").eq("id", m.shop_id).maybeSingle();
  const { data: info } = await admin.rpc("license_info", { p_key: s?.license_key ?? "" });
  if (!info?.found) return fail("invalid_license");
  return reply({ ok: true, expires_at: info.expires_at, blocked: info.blocked, now: new Date().toISOString() });
}

// deno-lint-ignore no-explicit-any
async function quote(b: any, req: Request) {
  if (await throttled(req)) return fail("too_many_attempts");
  const lic = await findLicense(b, req);
  if (typeof lic === "string") return fail(lic);
  const info = await admin.rpc("license_info", { p_key: lic.license_key });
  const options = await priceOptions(lic);
  return reply({
    ok: true,
    plan: lic.plan,
    status: lic.status,
    awaiting: !!lic.awaiting_payment,
    expires_at: lic.expires_at,
    blocked: info.data?.blocked ?? true,
    workers: info.data?.max_workers ?? null,
    devices: info.data?.max_devices ?? null,
    problem: payProblem(lic),
    options,
  });
}

// deno-lint-ignore no-explicit-any
async function start(b: any, req: Request) {
  if (await throttled(req)) return fail("too_many_attempts");
  const manual = String(b.method ?? "") === "momo";
  if (manual ? !MOMO_MTN && !MOMO_AIRTEL : !FLW_SECRET_KEY) return fail("pay_not_set_up");
  const lic = await findLicense(b, req);
  if (typeof lic === "string") return fail(lic);
  const prob = payProblem(lic);
  if (prob) return fail(prob);

  const months = Math.trunc(Number(b.months));
  const option = (await priceOptions(lic)).find((o) => o.months === months);
  if (!option) return fail("pay_no_price");

  const ref = newRef();
  const { error: e1 } = await admin.from("payments").insert({
    tx_ref: ref, license_key: lic.license_key, months, amount_ugx: option.amount,
    provider: manual ? "momo_sms" : "flutterwave",
  });
  if (e1) return fail("create_failed");
  if (manual) {
    return reply({ ok: true, tx_ref: ref, amount: option.amount, months, momo: { mtn: MOMO_MTN, airtel: MOMO_AIRTEL, name: MOMO_NAME } });
  }

  const email = /^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(String(b.email ?? ""))
    ? String(b.email)
    : `pay+${lic.license_key.toLowerCase()}@sseddume.app`;
  const phone = String(b.phone ?? "").replace(/[^\d+]/g, "").slice(0, 16);
  const link = await createLink({
    ref,
    amount: option.amount,
    email,
    name: String(lic.shop_name ?? lic.note ?? "Sseddume Labs client").slice(0, 60),
    phone,
    title: "SSEDDUME LABS licence",
    note: `${months === 0 ? "1 week" : months + " month(s)"} of Sseddume Labs`,
  });
  if (!link) {
    await admin.from("payments").delete().eq("tx_ref", ref).eq("status", "PENDING");
    return fail("pay_provider_failed");
  }
  return reply({ ok: true, tx_ref: ref, link, amount: option.amount, months });
}

// The client typed the transaction ID from the SMS they got. If our phone already saw that SMS, this pays now.
// deno-lint-ignore no-explicit-any
async function claim(b: any, req: Request) {
  if (await throttled(req)) return fail("too_many_attempts");
  const ref = String(b.tx_ref ?? "");
  const tid = String(b.tid ?? "").toUpperCase().replace(/[^A-Z0-9]/g, "");
  if (!/^SSLP-[A-Z0-9]{12}$/.test(ref) || tid.length < 6 || tid.length > 24) return fail("bad_input");
  const { data: p } = await admin.from("payments").select("provider,status").eq("tx_ref", ref).maybeSingle();
  if (!p || p.provider !== "momo_sms") return fail("bad_input");
  if (p.status === "PENDING") {
    await admin.from("payments").update({ claim_tid: tid }).eq("tx_ref", ref);
    await admin.rpc("momo_match", { p_tid: tid });
  }
  return reply({ ok: true });
}

// Any signed-in member: this shop's recent payments, newest first.
async function history(req: Request) {
  const token = (req.headers.get("Authorization") ?? "").replace("Bearer ", "");
  const { data } = await admin.auth.getUser(token);
  if (!data?.user) return fail("not_allowed");
  const { data: m } = await admin.from("members").select("shop_id,active").eq("user_id", data.user.id).maybeSingle();
  if (!m?.active) return fail("not_allowed");
  const { data: s } = await admin.from("shops").select("license_key").eq("id", m.shop_id).maybeSingle();
  const { data: rows } = await admin.from("payments")
    .select("tx_ref,months,amount_ugx,status,provider,paid_at,created_at,new_expires_at")
    .eq("license_key", s?.license_key ?? "").order("created_at", { ascending: false }).limit(30);
  return reply({ ok: true, payments: rows ?? [] });
}

// deno-lint-ignore no-explicit-any
async function status(b: any) {
  const ref = String(b.tx_ref ?? "");
  if (!/^SSLP-[A-Z0-9]{12}$/.test(ref)) return fail("bad_input");
  const r = await settle(ref);
  if (r.status === "UNKNOWN") return fail("bad_input");
  return reply({ ok: true, status: r.status, expires_at: r.expires_at ?? null });
}

// The provider calls this when a payment finishes. We never trust its body: we only read the reference,
// then ask the provider ourselves.
async function webhook(req: Request, hash: string) {
  if (!FLW_SECRET_HASH || !safeEq(hash, FLW_SECRET_HASH)) return new Response("no", { status: 401 });
  try {
    const ev = await req.json();
    const ref = String(ev?.data?.tx_ref ?? ev?.txRef ?? "");
    if (/^SSLP-[A-Z0-9]{12}$/.test(ref)) await settle(ref, true);
  } catch (_e) {
    // Always answer 200 so the provider does not keep retrying a body we cannot read.
  }
  return new Response("ok", { status: 200 });
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const hash = req.headers.get("verif-hash");
    if (hash !== null) return await webhook(req, hash);
    const body = await req.json();
    if (body.action === "ping") return reply({ ok: true, ready: !!FLW_SECRET_KEY && !!FLW_SECRET_HASH });
    if (body.action === "sub") return await subState(req);
    if (body.action === "history") return await history(req);
    if (body.action === "quote") return await quote(body, req);
    if (body.action === "start") return await start(body, req);
    if (body.action === "claim") return await claim(body, req);
    if (body.action === "status") return await status(body);
    return fail("bad_input");
  } catch (_e) {
    return fail("server_error");
  }
});
