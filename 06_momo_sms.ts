// Sseddume Labs: "momo-sms" Edge Function. Receives the "money received" SMS from the phone that holds your
// MTN / Airtel SIM (through any SMS-to-URL forwarder app), stores it, and switches on the licence whose client
// typed the same transaction ID.
// Deploy as a function named exactly "momo-sms" with "Verify JWT" OFF. Secret to add: MOMO_LISTENER_KEY (long random text).
// Forwarder app: POST (JSON or form) to  https://YOUR-PROJECT-REF.supabase.co/functions/v1/momo-sms?k=MOMO_LISTENER_KEY
// with the sender as "from" and the message as "text" (also accepted: sender/address, message/body/content).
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
const KEY = Deno.env.get("MOMO_LISTENER_KEY") ?? "";
const json = (b: Record<string, unknown>, status = 200) =>
  new Response(JSON.stringify(b), { status, headers: { "Content-Type": "application/json" } });

function safeEq(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let d = 0;
  for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return d === 0;
}

// Reads a "you have received" message. Returns null for anything else (sent money, airtime, a person's SMS...).
export function parseSms(sender: string, body: string) {
  if (/^\+?[\d\s-]{7,}$/.test(sender.trim())) return null; // a person's number, not the operator
  if (!/\breceived\b/i.test(body)) return null;
  const amt = body.match(/(?:UGX|USH|UShs?)\.?\s*([\d,]+(?:\.\d+)?)/i);
  const id = body.match(/(?:transaction|trans|txn|trx)\.?\s*(?:id|no|ref)\.?\s*[:#-]?\s*([A-Za-z0-9.]{6,})/i) ??
    body.match(/\bTID\s*[:#.-]?\s*([A-Za-z0-9.]{6,})/i);
  if (!amt || !id) return null;
  const amount = Math.round(Number(amt[1].replace(/,/g, "")));
  const tid = id[1].toUpperCase().replace(/[^A-Z0-9]/g, "");
  if (!(amount >= 500) || tid.length < 6) return null;
  const f = body.match(/\bfrom\b[^0-9+]{0,40}(?:\+?256|0)?(\d{9})\b/i);
  // Airtel also prints a longer "reference..." code; the client may see that one instead of the TID.
  const ref = body.match(/\breference\s*:?\s*([A-Za-z0-9]{8,})/i);
  return {
    tid, amount, network: /mtn|momo/i.test(sender + body) ? "MTN" : "AIRTEL",
    from: f ? "0" + f[1] : "", alt: ref ? ref[1].toUpperCase() : "",
  };
}

Deno.serve(async (req: Request) => {
  const url = new URL(req.url);
  const key = url.searchParams.get("k") ?? req.headers.get("x-listener-key") ?? "";
  if (!KEY || !safeEq(key, KEY)) return new Response("no", { status: 401 });
  let raw: Record<string, unknown> = {};
  try {
    const txt = await req.text();
    try { raw = JSON.parse(txt); } catch { raw = Object.fromEntries(new URLSearchParams(txt)); }
  } catch (_e) {
    // an empty body is fine: ping
  }
  const pick = (...names: string[]) => {
    for (const n of names) {
      const v = raw?.[n] ?? url.searchParams.get(n);
      if (v != null && String(v) !== "") return String(v);
    }
    return "";
  };
  const body = pick("text", "message", "body", "content", "msg", "sms");
  if (!body) return json({ ok: true, ping: true });
  const p = parseSms(pick("from", "sender", "address", "phone", "number"), body);
  if (!p) return json({ ok: true, parsed: false });
  const { error } = await admin.from("momo_sms").upsert(
    { tid: p.tid, amount_ugx: p.amount, network: p.network, from_phone: p.from, alt_id: p.alt || null, body: body.slice(0, 600) },
    { onConflict: "tid", ignoreDuplicates: true },
  );
  if (error) return json({ ok: false, error: "db" }, 500);
  let { data: m } = await admin.rpc("momo_match", { p_tid: p.tid });
  if (m?.ok !== true && p.alt) ({ data: m } = await admin.rpc("momo_match", { p_tid: p.alt }));
  return json({ ok: true, parsed: true, matched: m?.ok === true });
});
