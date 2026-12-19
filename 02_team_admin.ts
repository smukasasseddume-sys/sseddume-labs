// Sseddume Labs: "team-admin" Edge Function.
// Creates shops and worker accounts, resets passwords, disables workers.
// It runs on Supabase's servers, where the secret service key is available automatically.
// The phones never see that key.
import { createClient } from "npm:@supabase/supabase-js@2";

// IMPORTANT: deploy this function with "Verify JWT" switched OFF. Newer Supabase projects use
// publishable keys (sb_publishable_...), which the platform's JWT check does not understand.
// The function does its own checks: create_shop and recover_owner need a LICENCE KEY plus your INSTALLER
// PASSWORD (both checked in the database, see 03_licenses.sql), and every other action needs a valid,
// active login from a shop whose licence is still good.
const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;

// The secret (service) key is supplied to the function by Supabase. Newer projects provide it as
// SUPABASE_SECRET_KEYS, older ones as SUPABASE_SERVICE_ROLE_KEY. You may also add your own
// secret named SB_SERVICE_KEY to override both.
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

const USER_RE = /^[a-z0-9._-]{2,30}$/;
const ROLES = ["manager", "cashier", "stock"];
const PERMS = [
  "sell", "voidSale", "viewCost", "editProducts", "stockIn", "adjustStock", "customers",
  "creditOverride", "reports", "profit", "orders", "expenses", "deleteData", "suppliers", "closeCash", "discount",
];

const emailFor = (username: string, code: string) => `${username}@${code.toLowerCase()}.sseddume.app`;

function randomCode(): string {
  const chars = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"; // no 0/O/1/I to avoid mistakes
  const bytes = crypto.getRandomValues(new Uint8Array(6));
  let s = "";
  for (const b of bytes) s += chars[b % chars.length];
  return s;
}

function normPerms(v: unknown): string | null {
  if (v === null || v === undefined) return null;
  const list = Array.isArray(v) ? v.map(String) : String(v).split(",");
  return list.filter((p) => PERMS.includes(p)).join(",");
}

// The logged-in person making the request (must be an active member).
// deno-lint-ignore no-explicit-any
async function caller(req: Request): Promise<any | null> {
  const token = (req.headers.get("Authorization") ?? "").replace("Bearer ", "");
  const { data, error } = await admin.auth.getUser(token);
  if (error || !data.user) return null;
  const { data: m } = await admin.from("members").select("*").eq("user_id", data.user.id).maybeSingle();
  return m && m.active ? m : null;
}

function clientIp(req: Request): string {
  return (req.headers.get("x-forwarded-for") ?? "unknown").split(",")[0].trim();
}

// Installer password check (hashed, throttled, in the database). Returns an error code or null when OK.
async function installerErr(pw: unknown, license: string, req: Request): Promise<string | null> {
  const { data, error } = await admin.rpc("installer_check", {
    p_pw: String(pw ?? ""),
    p_license: license,
    p_ip: clientIp(req),
  });
  if (error) return "server_error";
  if (!data) return null;
  return data === "TOO_MANY_ATTEMPTS" ? "too_many_attempts" : "bad_installer_password";
}

// deno-lint-ignore no-explicit-any
async function licenseInfo(key: string): Promise<any> {
  const { data } = await admin.rpc("license_info", { p_key: key });
  return data ?? { found: false, blocked: true };
}

// deno-lint-ignore no-explicit-any
function licenseProblem(info: any): string | null {
  if (!info.found) return "invalid_license";
  if (info.status !== "ACTIVE") return "license_suspended";
  if (info.expires_at && new Date(info.expires_at).getTime() < Date.now()) return "license_expired";
  return null;
}

// deno-lint-ignore no-explicit-any
async function licenseOfShop(shopId: string): Promise<any> {
  const { data: shop } = await admin.from("shops").select("license_key").eq("id", shopId).single();
  return await licenseInfo(shop?.license_key ?? "");
}

async function workerCount(shopId: string): Promise<number> {
  const { count } = await admin.from("members").select("user_id", { count: "exact", head: true })
    .eq("shop_id", shopId).neq("role", "owner").eq("active", true);
  return count ?? 0;
}

// ---- plain-words plans: "1 owner two workers", "owner and 5 staff, 8 phones, 1 year" ----
const NUM: Record<string, number> = {
  zero: 0, no: 0, none: 0, one: 1, a: 1, an: 1, single: 1, two: 2, three: 3, four: 4, five: 5, six: 6,
  seven: 7, eight: 8, nine: 9, ten: 10, eleven: 11, twelve: 12, thirteen: 13, fourteen: 14, fifteen: 15,
  sixteen: 16, seventeen: 17, eighteen: 18, nineteen: 19, twenty: 20,
};
const NUMRE = "(\\d+|" + Object.keys(NUM).join("|") + ")";
const toNum = (w: string) => (/^\d+$/.test(w) ? parseInt(w, 10) : NUM[w]);
function countBefore(text: string, nouns: string): number | null {
  const m = new RegExp("\\b" + NUMRE + "\\s+(?:more\\s+|extra\\s+|additional\\s+)?(?:" + nouns + ")\\b").exec(text);
  return m ? toNum(m[1]) : null;
}

function parsePlan(raw: string): { workers: number; devices: number; expiresAt: string | null; shops: number; lifetime: boolean } | string {
  const t = raw.toLowerCase().replace(/[,.;+&]/g, " ").replace(/\band\b/g, " ").replace(/\s+/g, " ").trim();
  if (!t) return "plan_unclear";
  const owners = countBefore(t, "owners?");
  if (owners !== null && owners > 1) return "plan_one_owner";
  let workers = countBefore(t, "workers?|staff|employees?|cashiers?|attendants?|sellers?|assistants?|helpers?");
  if (workers === null) {
    if (/\bowner\b|\balone\b|\bjust\b|\bonly\b/.test(t)) workers = 0;
    else return "plan_unclear";
  }
  const phones = countBefore(t, "phones?|devices?|seats?");
  const devices = phones ?? workers + 1; // everyone gets a phone
  if (workers > 50 || devices > 60 || devices < 1) return "plan_too_big";
  let expiresAt: string | null = null;
  const d = new RegExp("\\b" + NUMRE + "\\s+(day|week|month|year)s?\\b").exec(t);
  if (d) {
    const n = toNum(d[1]);
    const when = new Date();
    if (d[2] === "day") when.setDate(when.getDate() + n);
    else if (d[2] === "week") when.setDate(when.getDate() + 7 * n);
    else if (d[2] === "month") when.setMonth(when.getMonth() + n);
    else when.setFullYear(when.getFullYear() + n);
    expiresAt = when.toISOString();
  }
  const shops = countBefore(t, "shops?|branch(?:es)?") ?? 1;
  if (shops < 1 || shops > 10) return "plan_too_big";
  const lifetime = /\b(lifetime|life time|forever)\b/.test(t);
  if (lifetime) expiresAt = null;
  return { workers, devices, expiresAt, shops, lifetime };
}

// Reads "1 year", "6 months", "2 weeks", "forever" -> a date counted from `base` (null date = no end date).
function durationFrom(raw: string, base: Date): { found: boolean; date: Date | null } {
  const t = raw.toLowerCase().replace(/[,.;+&]/g, " ").replace(/\s+/g, " ").trim();
  if (/\b(forever|lifetime|never|no expiry|no end)\b/.test(t)) return { found: true, date: null };
  const d = new RegExp("\\b" + NUMRE + "\\s+(day|week|month|year)s?\\b").exec(t);
  if (!d) return { found: false, date: null };
  const n = toNum(d[1]);
  const when = new Date(base);
  if (d[2] === "day") when.setDate(when.getDate() + n);
  else if (d[2] === "week") when.setDate(when.getDate() + 7 * n);
  else if (d[2] === "month") when.setMonth(when.getMonth() + n);
  else when.setFullYear(when.getFullYear() + n);
  return { found: true, date: when };
}

function randomLicenseKey(): string {
  const chars = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
  const bytes = crypto.getRandomValues(new Uint8Array(8));
  let s = "";
  for (const b of bytes) s += chars[b % chars.length];
  return "SSL-" + s.slice(0, 4) + "-" + s.slice(4);
}

// Installer password + plan in words -> a new licence key (one use: one business).
// deno-lint-ignore no-explicit-any
async function issueLicense(b: any, req: Request) {
  const text = String(b.plan_text ?? "").trim().slice(0, 200);
  const pwErr = await installerErr(b.installer_password, "issue", req);
  if (pwErr) return fail(pwErr);
  const plan = parsePlan(text);
  if (typeof plan === "string") return fail(plan);
  // "pay first" / "unpaid" / "awaiting payment": the licence starts switched off and the client's first
  // payment (see 05_pay.ts) switches it on and sets its end date. Needs 05_payments.sql to have been run.
  const payFirst = !plan.lifetime && /\b(pay first|payment first|pay before|unpaid|awaiting payment)\b/i.test(text);
  // No "lifetime" and no stated period: 3 free days, then the client pays.
  const expiresAt = plan.lifetime || payFirst ? null : plan.expiresAt ?? new Date(Date.now() + 3 * 86400000).toISOString();
  const keys: string[] = []; // one key per shop, each paid for by itself
  for (let shop = 1; shop <= plan.shops; shop++) {
    for (let i = 0; i < 6 && keys.length < shop; i++) {
      const key = randomLicenseKey();
      const { error } = await admin.from("licenses").insert({
        license_key: key,
        plan: "CUSTOM",
        max_workers: plan.workers,
        max_devices: plan.devices,
        expires_at: expiresAt,
        ...(payFirst ? { status: "SUSPENDED", awaiting_payment: true } : {}),
        note: `Shop ${shop}/${plan.shops}. Made in app: ${text}`.slice(0, 240),
      });
      if (!error) keys.push(key);
      else if (error.code !== "23505") break;
    }
    if (keys.length < shop) return fail("create_failed");
  }
  return reply({ ok: true, license_key: keys[0], extra_keys: keys.slice(1), workers: plan.workers, devices: plan.devices, expires_at: expiresAt, awaiting_payment: payFirst });
}

// deno-lint-ignore no-explicit-any
async function createShop(b: any, req: Request) {
  const username = String(b.username ?? "").toLowerCase();
  const password = String(b.password ?? "");
  const shopName = String(b.shop_name ?? "").trim();
  const displayName = String(b.display_name ?? "").trim();
  const localId = String(b.local_id ?? "");
  const lk = String(b.license_key ?? "").trim().toUpperCase();
  if (!USER_RE.test(username) || password.length < 6 || !shopName || !displayName || !localId || !lk) {
    return fail("bad_input");
  }

  // 1) your installer password, 2) the licence key must exist, be active, not expired, and unused
  const pwErr = await installerErr(b.installer_password, lk, req);
  if (pwErr) return fail(pwErr);
  const info = await licenseInfo(lk);
  const prob = licenseProblem(info);
  if (prob) return fail(prob);
  const { data: lic } = await admin.from("licenses").select("shop_id").eq("license_key", lk).single();
  if (lic?.shop_id) return fail("license_used");

  let code = "";
  for (let i = 0; i < 10; i++) {
    code = randomCode();
    const { data } = await admin.from("shops").select("id").eq("code", code).maybeSingle();
    if (!data) break;
  }
  const { data: shop, error: e1 } = await admin.from("shops").insert({ code, name: shopName, license_key: lk }).select().single();
  if (e1 || !shop) return fail("create_failed");

  // Take the licence. If two phones race for it, only one wins.
  const { data: got } = await admin.from("licenses")
    .update({ shop_id: shop.id, shop_name: shopName, claimed_at: new Date().toISOString() })
    .eq("license_key", lk).is("shop_id", null).select("license_key");
  const release = async () => {
    await admin.from("shops").delete().eq("id", shop.id); // also frees the licence
    await admin.from("licenses").update({ shop_name: null, claimed_at: null }).eq("license_key", lk).is("shop_id", null);
  };
  if (!got || !got.length) {
    await admin.from("shops").delete().eq("id", shop.id);
    return fail("license_used");
  }

  const { data: created, error: e2 } = await admin.auth.admin.createUser({
    email: emailFor(username, code),
    password,
    email_confirm: true,
  });
  if (e2 || !created.user) {
    await release();
    return fail("create_failed");
  }
  const { error: e3 } = await admin.from("members").insert({
    user_id: created.user.id,
    shop_id: shop.id,
    local_id: localId,
    username,
    display_name: displayName,
    role: "owner",
    active: true,
  });
  if (e3) {
    await admin.auth.admin.deleteUser(created.user.id);
    await release();
    return fail("create_failed");
  }
  return reply({ ok: true, shop_id: shop.id, shop_code: code });
}

// Installer support: forgot owner password / re-install on a new phone.
// Needs the licence key + your installer password. Sets a new owner password.
// deno-lint-ignore no-explicit-any
async function recoverOwner(b: any, req: Request) {
  const lk = String(b.license_key ?? "").trim().toUpperCase();
  const newPassword = String(b.new_password ?? "");
  if (!lk || newPassword.length < 6) return fail("bad_input");
  const pwErr = await installerErr(b.installer_password, lk, req);
  if (pwErr) return fail(pwErr);
  const { data: lic } = await admin.from("licenses").select("shop_id").eq("license_key", lk).maybeSingle();
  if (!lic) return fail("invalid_license");
  if (!lic.shop_id) return fail("not_claimed");
  const { data: shop } = await admin.from("shops").select("code").eq("id", lic.shop_id).single();
  const { data: owner } = await admin.from("members").select("*").eq("shop_id", lic.shop_id).eq("role", "owner").maybeSingle();
  if (!owner || !shop) return fail("create_failed");
  const { error } = await admin.auth.admin.updateUserById(owner.user_id, { password: newPassword, ban_duration: "none" });
  if (error) return fail("update_failed");
  await admin.from("members").update({ active: true }).eq("user_id", owner.user_id);
  return reply({ ok: true, username: owner.username, shop_code: shop.code });
}

// ---- Installer console: your installer password manages every business ----
// deno-lint-ignore no-explicit-any
async function installerList(b: any, req: Request) {
  const pwErr = await installerErr(b.installer_password, "console", req);
  if (pwErr) return fail(pwErr);
  const { data: lics } = await admin.from("licenses").select("*").order("created_at", { ascending: false }).limit(200);
  const list = lics ?? [];
  const shopIds = list.map((l) => l.shop_id).filter((x) => !!x);
  // deno-lint-ignore no-explicit-any
  const shops: Record<string, any> = {};
  const workers: Record<string, number> = {};
  const devices: Record<string, number> = {};
  if (shopIds.length) {
    const { data: sh } = await admin.from("shops").select("id,code,name").in("id", shopIds);
    for (const x of sh ?? []) shops[x.id] = x;
    const { data: mem } = await admin.from("members").select("shop_id,role,active").in("shop_id", shopIds);
    for (const m of mem ?? []) if (m.role !== "owner" && m.active) workers[m.shop_id] = (workers[m.shop_id] ?? 0) + 1;
    const since = new Date(Date.now() - 14 * 24 * 3600 * 1000).toISOString();
    const { data: dev } = await admin.from("devices").select("shop_id").in("shop_id", shopIds).gte("last_seen", since);
    for (const d of dev ?? []) devices[d.shop_id] = (devices[d.shop_id] ?? 0) + 1;
  }
  const items = list.map((l) => {
    const sh = l.shop_id ? shops[l.shop_id] : null;
    const expired = !!l.expires_at && new Date(l.expires_at).getTime() < Date.now();
    return {
      license_key: l.license_key,
      plan: l.plan,
      status: l.status,
      blocked: l.status !== "ACTIVE" || expired,
      expires_at: l.expires_at,
      note: l.note,
      shop_name: sh?.name ?? l.shop_name ?? null,
      shop_code: sh?.code ?? null,
      has_shop: !!l.shop_id,
      max_workers: l.max_workers ?? (l.plan === "PRO_6" ? 5 : 2),
      max_devices: l.max_devices ?? (l.plan === "PRO_6" ? 6 : 3),
      workers_used: l.shop_id ? workers[l.shop_id] ?? 0 : 0,
      devices_used: l.shop_id ? devices[l.shop_id] ?? 0 : 0,
    };
  });
  return reply({ ok: true, items });
}

// op: suspend | activate | extend | plan | free_phones | reset_owner | delete_unused
// deno-lint-ignore no-explicit-any
async function installerAct(b: any, req: Request) {
  const pwErr = await installerErr(b.installer_password, "console", req);
  if (pwErr) return fail(pwErr);
  const lk = String(b.license_key ?? "").trim().toUpperCase();
  const op = String(b.op ?? "");
  const text = String(b.text ?? "").slice(0, 200);
  const { data: lic } = await admin.from("licenses").select("*").eq("license_key", lk).maybeSingle();
  if (!lic) return fail("invalid_license");

  if (op === "suspend" || op === "activate") {
    await admin.from("licenses").update({ status: op === "suspend" ? "SUSPENDED" : "ACTIVE" }).eq("license_key", lk);
    return reply({ ok: true });
  }
  if (op === "extend") {
    const now = new Date();
    const base = lic.expires_at && new Date(lic.expires_at).getTime() > now.getTime() ? new Date(lic.expires_at) : now;
    const r = durationFrom(text, base);
    if (!r.found) return fail("plan_unclear");
    await admin.from("licenses").update({ expires_at: r.date ? r.date.toISOString() : null }).eq("license_key", lk);
    return reply({ ok: true });
  }
  if (op === "plan") {
    const plan = parsePlan(text);
    if (typeof plan === "string") return fail(plan);
    const upd: Record<string, unknown> = { plan: "CUSTOM", max_workers: plan.workers, max_devices: plan.devices };
    if (plan.expiresAt || plan.lifetime) upd.expires_at = plan.expiresAt;
    await admin.from("licenses").update(upd).eq("license_key", lk);
    return reply({ ok: true });
  }
  if (op === "free_phones") {
    if (!lic.shop_id) return fail("not_claimed");
    await admin.from("devices").delete().eq("shop_id", lic.shop_id);
    return reply({ ok: true });
  }
  if (op === "reset_owner") {
    if (!lic.shop_id) return fail("not_claimed");
    if (text.length < 6) return fail("bad_input");
    const { data: owner } = await admin.from("members").select("*").eq("shop_id", lic.shop_id).eq("role", "owner").maybeSingle();
    if (!owner) return fail("create_failed");
    const { error } = await admin.auth.admin.updateUserById(owner.user_id, { password: text, ban_duration: "none" });
    if (error) return fail("update_failed");
    await admin.from("members").update({ active: true }).eq("user_id", owner.user_id);
    return reply({ ok: true });
  }
  if (op === "delete_unused") {
    if (lic.shop_id) return fail("license_used");
    await admin.from("licenses").delete().eq("license_key", lk);
    return reply({ ok: true });
  }
  return fail("bad_input");
}

// A phone says "I am this phone". Refuses when the licence is blocked or the plan's phones are all taken.
// deno-lint-ignore no-explicit-any
async function registerDevice(me: any, b: any) {
  const device = String(b.device_id ?? "");
  if (!/^[A-Za-z0-9_-]{4,64}$/.test(device)) return fail("bad_input");
  const { data, error } = await admin.rpc("register_device", {
    p_shop: me.shop_id,
    p_role: me.role,
    p_device: device,
    p_label: me.display_name ?? me.username ?? "",
  });
  if (error) return fail("server_error");
  if (data === "LICENSE_BLOCKED") return fail("license_blocked");
  if (data === "DEVICE_LIMIT") return fail("device_limit");
  return reply({ ok: true });
}

// Create a worker, or change one (password, permissions, role, disable). Owner only.
// deno-lint-ignore no-explicit-any
async function upsertMember(me: any, b: any) {
  if (me.role !== "owner") return fail("not_allowed");
  const localId = String(b.local_id ?? "");
  if (!localId) return fail("bad_input");
  const lic = await licenseOfShop(me.shop_id);
  if (lic.blocked) return fail("license_blocked");

  const { data: shop } = await admin.from("shops").select("code").eq("id", me.shop_id).single();
  const { data: ex } = await admin.from("members").select("*").eq("shop_id", me.shop_id).eq("local_id", localId).maybeSingle();

  if (!ex) {
    const username = String(b.username ?? "").toLowerCase();
    const password = String(b.password ?? "");
    const role = String(b.role ?? "");
    const displayName = String(b.display_name ?? "").trim();
    if (!USER_RE.test(username) || password.length < 6 || !ROLES.includes(role) || !displayName) {
      return fail("bad_input");
    }
    const { data: dup } = await admin.from("members").select("user_id").eq("shop_id", me.shop_id).eq("username", username).maybeSingle();
    if (dup) return fail("username_taken");
    if (b.active !== false && (await workerCount(me.shop_id)) >= lic.max_workers) return fail("worker_limit");
    const { data: created, error } = await admin.auth.admin.createUser({
      email: emailFor(username, shop!.code),
      password,
      email_confirm: true,
    });
    if (error || !created.user) return fail("create_failed");
    const { error: e2 } = await admin.from("members").insert({
      user_id: created.user.id,
      shop_id: me.shop_id,
      local_id: localId,
      username,
      display_name: displayName,
      role,
      perms: normPerms(b.perms),
      active: b.active !== false,
    });
    if (e2) {
      await admin.auth.admin.deleteUser(created.user.id);
      return fail("create_failed");
    }
    return reply({ ok: true });
  }

  const upd: Record<string, unknown> = {};
  const authUpd: Record<string, unknown> = {};
  const isOwner = ex.role === "owner";
  if (b.display_name) upd.display_name = String(b.display_name).trim();
  if ("perms" in b && !isOwner) upd.perms = normPerms(b.perms);
  if (b.role && !isOwner) {
    if (!ROLES.includes(String(b.role))) return fail("bad_input");
    upd.role = String(b.role);
  }
  if (b.password) {
    if (String(b.password).length < 6) return fail("bad_input");
    authUpd.password = String(b.password);
  }
  if (typeof b.active === "boolean" && !isOwner) {
    if (b.active && !ex.active && (await workerCount(me.shop_id)) >= lic.max_workers) return fail("worker_limit");
    upd.active = b.active;
    authUpd.ban_duration = b.active ? "none" : "876000h";
  }
  if (Object.keys(authUpd).length) {
    const { error } = await admin.auth.admin.updateUserById(ex.user_id, authUpd);
    if (error) return fail("update_failed");
  }
  if (Object.keys(upd).length) {
    const { error } = await admin.from("members").update(upd).eq("user_id", ex.user_id);
    if (error) return fail("update_failed");
  }
  return reply({ ok: true });
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const body = await req.json();
    if (body.action === "ping") return reply({ ok: true });
    if (body.action === "issue_license") return await issueLicense(body, req);
    if (body.action === "installer_list") return await installerList(body, req);
    if (body.action === "installer_act") return await installerAct(body, req);
    if (body.action === "create_shop") return await createShop(body, req);
    if (body.action === "recover_owner") return await recoverOwner(body, req);
    const me = await caller(req);
    if (!me) return fail("not_allowed");
    if (body.action === "register_device") return await registerDevice(me, body);
    if (body.action === "upsert_member") return await upsertMember(me, body);
    return fail("bad_input");
  } catch (_e) {
    return fail("server_error");
  }
});
