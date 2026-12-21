// Sseddume Labs: "admin-stats" Edge Function. Read-only numbers for YOUR monitoring dashboard (tools/admin_dashboard.html).
// Deploy as a function named exactly "admin-stats" with "Verify JWT" OFF. It asks for your installer password every time.
import { createClient } from "npm:@supabase/supabase-js@2";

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
const admin = createClient(Deno.env.get("SUPABASE_URL")!, serviceKey(), { auth: { persistSession: false, autoRefreshToken: false } });
const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Content-Type": "application/json",
};
const send = (b: unknown, status = 200) => new Response(JSON.stringify(b), { status, headers: cors });
const DAY = 86400000;

// deno-lint-ignore no-explicit-any
type Row = Record<string, any>;

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const body = await req.json().catch(() => ({}));
    const ip = (req.headers.get("x-forwarded-for") ?? "").split(",")[0].trim();
    const { data: bad, error: e0 } = await admin.rpc("installer_check", {
      p_pw: String(body.installer_password ?? ""),
      p_license: "dashboard",
      p_ip: ip,
    });
    if (e0) return send({ error: "server_error" }, 500);
    if (bad) return send({ error: bad === "TOO_MANY_ATTEMPTS" ? "too_many_attempts" : "bad_installer_password" }, 401);

    const now = Date.now();
    const [lic, shops, mem, dev, pay, paid, sms, ef] = await Promise.all([
      admin.from("licenses").select("*").order("created_at", { ascending: false }).limit(1000),
      admin.from("shops").select("id,code,name").limit(2000),
      admin.from("members").select("shop_id,role,active").limit(10000),
      admin.from("devices").select("shop_id,last_seen").limit(10000),
      admin.from("payments").select("tx_ref,license_key,months,amount_ugx,status,provider,paid_at,created_at,claim_tid,note")
        .order("created_at", { ascending: false }).limit(60),
      admin.from("payments").select("paid_at,amount_ugx").eq("status", "PAID")
        .gte("paid_at", new Date(now - 30 * DAY).toISOString()).limit(5000),
      admin.from("momo_sms").select("tid,amount_ugx,network,from_phone,received_at").is("used_ref", null)
        .order("received_at", { ascending: false }).limit(30),
      admin.from("efris_log").select("shop_id,at,interface,ref,code,message").eq("ok", false)
        .order("at", { ascending: false }).limit(30),
    ]);
    const shopBy: Record<string, Row> = {};
    for (const s of (shops.data ?? []) as Row[]) shopBy[s.id] = s;
    const workers: Record<string, number> = {};
    for (const m of (mem.data ?? []) as Row[]) if (m.active && m.role !== "owner") workers[m.shop_id] = (workers[m.shop_id] ?? 0) + 1;
    const seen: Record<string, number> = {};
    const devs: Record<string, number> = {};
    for (const d of (dev.data ?? []) as Row[]) {
      seen[d.shop_id] = Math.max(seen[d.shop_id] ?? 0, Date.parse(d.last_seen));
      devs[d.shop_id] = (devs[d.shop_id] ?? 0) + 1;
    }

    const by_state: Record<string, number> = { lifetime: 0, active: 0, expiring: 0, expired: 0, suspended: 0, awaiting: 0 };
    const attention: { level: string; text: string }[] = [];
    const licences = ((lic.data ?? []) as Row[]).map((l) => {
      const sh = l.shop_id ? shopBy[l.shop_id] : undefined;
      const name = sh?.name ?? l.shop_name ?? l.note ?? "(not claimed yet)";
      const left = l.expires_at ? Math.ceil((Date.parse(l.expires_at) - now) / DAY) : null;
      let state = "active";
      if (l.awaiting_payment) state = "awaiting";
      else if (l.status !== "ACTIVE") state = "suspended";
      else if (left === null) state = "lifetime";
      else if (left <= 0) state = "expired";
      else if (left <= 3) state = "expiring";
      by_state[state] = (by_state[state] ?? 0) + 1;
      const last = l.shop_id ? seen[l.shop_id] ?? null : null;
      if (state === "expiring") attention.push({ level: "warn", text: `${name}: ${left} day(s) left` });
      if (state === "expired" && left !== null && left > -14) attention.push({ level: "bad", text: `${name}: expired ${-left} day(s) ago` });
      if ((state === "active" || state === "lifetime" || state === "expiring") && l.shop_id && (!last || now - last > 3 * DAY)) {
        attention.push({ level: "warn", text: `${name}: no phone online for ${last ? Math.floor((now - last) / DAY) + " days" : "ever"}` });
      }
      return {
        key: l.license_key, shop: name, code: sh?.code ?? null, plan: l.plan, status: l.status, state,
        expires_at: l.expires_at, days_left: left, workers_max: l.max_workers, workers: l.shop_id ? workers[l.shop_id] ?? 0 : 0,
        devices: l.shop_id ? devs[l.shop_id] ?? 0 : 0, last_seen: last ? new Date(last).toISOString() : null,
        note: l.note ?? null, created_at: l.created_at,
      };
    });

    const revenue_days: Record<string, number> = {};
    let rev7 = 0, rev30 = 0;
    for (const p of (paid.data ?? []) as Row[]) {
      const t = Date.parse(p.paid_at);
      rev30 += p.amount_ugx;
      if (now - t <= 7 * DAY) rev7 += p.amount_ugx;
      const day = new Date(t).toISOString().slice(0, 10);
      revenue_days[day] = (revenue_days[day] ?? 0) + p.amount_ugx;
    }
    const unclaimed = (sms.data ?? []) as Row[];
    if (unclaimed.length) attention.push({ level: "warn", text: `${unclaimed.length} MoMo/Airtel payment(s) received but not claimed by a client yet` });
    const shortPays = ((pay.data ?? []) as Row[]).filter((p) => p.status === "PENDING" && p.note);
    for (const p of shortPays) attention.push({ level: "bad", text: `Payment ${p.tx_ref}: ${p.note}` });
    const efErr: Row[] = ((ef.data ?? []) as Row[]).map((e) => ({ ...e, shop: shopBy[e.shop_id]?.name ?? "?" }));
    const efDay = efErr.filter((e) => now - Date.parse(e.at) < DAY).length;
    if (efDay) attention.push({ level: "warn", text: `${efDay} URA (EFRIS) error(s) in the last 24 hours` });

    return send({
      ok: true, now: new Date(now).toISOString(),
      totals: { licences: licences.length, shops: (shops.data ?? []).length, by_state, revenue_7d: rev7, revenue_30d: rev30, unclaimed: unclaimed.length },
      attention, licences, payments: pay.data ?? [], revenue_days, unclaimed, efris_errors: efErr,
    });
  } catch (e) {
    return send({ error: "server_error", detail: e instanceof Error ? e.message : String(e) }, 500);
  }
});
