// Sseddume Labs: "efris" Edge Function.
// Sends each sale to URA's EFRIS (Electronic Fiscal Receipting and Invoicing Solution) and returns the
// FDN (fiscal document number), the verification code and the QR text to print on the receipt.
//
// WHY ON THE SERVER: URA needs every request signed with the shop's private key. That key must never sit on
// phones, so it is kept here, encrypted (AES-256-GCM, key = the EFRIS_MASTER_KEY secret), and phones only
// ever send "this sale" and receive "this FDN".
//
// DEPLOY: name the function exactly `efris`, switch "Verify JWT" OFF (same as team-admin: this function checks
// the login itself), and add ONE secret:  EFRIS_MASTER_KEY  = a long random text (40+ characters). Keep a copy
// of it somewhere safe: if you lose it, every shop must upload its certificate again.
//
// ABOUT THE URA PROTOCOL: written from URA's published S2S interface (envelope data / globalInfo /
// returnStateInfo, AES-ECB content, SHA1withRSA signature, T104 session key, T103 login, T109 invoice upload,
// T130 goods upload). It has NOT been run against URA from here. The few values that differ between taxpayers
// are columns of efris_config (invoice kind, industry code, data source) or constants in the block marked
// "URA CONSTANTS". Run the "Test connection" button against URA's TEST server first.
import { createClient } from "npm:@supabase/supabase-js@2";
import { Buffer } from "node:buffer";
import {
  constants,
  createCipheriv,
  createDecipheriv,
  createHash,
  createSign,
  privateDecrypt,
  randomBytes,
  randomUUID,
} from "node:crypto";
import { gunzipSync } from "node:zlib";
import forge from "npm:node-forge@1.3.1";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const MASTER = Deno.env.get("EFRIS_MASTER_KEY") ?? "";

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
  new Response(JSON.stringify(body), { status: 200, headers: { ...cors, "Content-Type": "application/json" } });
const fail = (code: string, message?: string) => reply({ error: code, ...(message ? { message } : {}) });

// ---------------------------------------------------------------------------------------------------------
// URA CONSTANTS
// ---------------------------------------------------------------------------------------------------------
const URL_TEST = "https://efristest.ura.go.ug/efrisws/ws/taapp/getInformation";
const URL_LIVE = "https://efris.ura.go.ug/efrisws/ws/taapp/getInformation";
const APP_ID = "AP04";
const APP_VERSION = "1.1.20191201";
const VAT_RATE = 0.18;
// dataDescription: codeType 0 = plain, 1 = encrypted; encryptCode 2 = AES; zipCode 0 = not zipped.
const DESC_PLAIN = { codeType: "0", encryptCode: "0", zipCode: "0" };
const DESC_AES = { codeType: "1", encryptCode: "2", zipCode: "0" };
// How the app's payment methods are called in URA's table (101 credit, 102 cash, 105 mobile money, 107 EFT).
const PAY_MODE: Record<string, string> = {
  cash: "102",
  mtn_momo: "105",
  airtel_money: "105",
  bank: "107",
  credit: "101",
};
const REQUEST_TIMEOUT_MS = 25000;

// ---------------------------------------------------------------------------------------------------------
// Secrets at rest
// ---------------------------------------------------------------------------------------------------------
function masterKey(): Buffer {
  if (MASTER.length < 24) throw new Error("master_key_missing");
  return createHash("sha256").update(MASTER).digest();
}
function seal(plain: string): string {
  const iv = randomBytes(12);
  const c = createCipheriv("aes-256-gcm", masterKey(), iv);
  const enc = Buffer.concat([c.update(plain, "utf8"), c.final()]);
  return Buffer.concat([iv, c.getAuthTag(), enc]).toString("base64");
}
function unseal(b64: string): string {
  const raw = Buffer.from(b64, "base64");
  const d = createDecipheriv("aes-256-gcm", masterKey(), raw.subarray(0, 12));
  d.setAuthTag(raw.subarray(12, 28));
  return Buffer.concat([d.update(raw.subarray(28)), d.final()]).toString("utf8");
}

// ---------------------------------------------------------------------------------------------------------
// Who is calling
// ---------------------------------------------------------------------------------------------------------
// deno-lint-ignore no-explicit-any
async function caller(req: Request): Promise<any | null> {
  const token = (req.headers.get("Authorization") ?? "").replace("Bearer ", "");
  const { data, error } = await admin.auth.getUser(token);
  if (error || !data.user) return null;
  const { data: m } = await admin.from("members").select("*").eq("user_id", data.user.id).maybeSingle();
  return m && m.active ? m : null;
}

// deno-lint-ignore no-explicit-any
async function licenceBlocked(shopId: string): Promise<boolean> {
  const { data: shop } = await admin.from("shops").select("license_key").eq("id", shopId).single();
  const { data } = await admin.rpc("license_info", { p_key: shop?.license_key ?? "" });
  if (!data || !data.found) return true;
  if (data.blocked) return true;
  if (data.status !== "ACTIVE") return true;
  if (data.expires_at && new Date(data.expires_at).getTime() < Date.now()) return true;
  return false;
}

// deno-lint-ignore no-explicit-any
async function loadConfig(shopId: string): Promise<any | null> {
  const { data } = await admin.from("efris_config").select("*").eq("shop_id", shopId).maybeSingle();
  return data ?? null;
}

async function logCall(shopId: string, iface: string, ref: string | null, ok: boolean, code: string, message: string) {
  try {
    await admin.from("efris_log").insert({
      shop_id: shopId,
      interface: iface,
      ref,
      ok,
      code: code.slice(0, 20),
      message: message.slice(0, 300),
    });
  } catch (_e) {
    // the log is a convenience, never a reason to fail a sale
  }
}

// ---------------------------------------------------------------------------------------------------------
// Talking to URA
// ---------------------------------------------------------------------------------------------------------
// deno-lint-ignore no-explicit-any
type Cfg = any;

function kampalaNow(): string {
  return new Date(Date.now() + 3 * 3600 * 1000).toISOString().slice(0, 19).replace("T", " ");
}

function aesAlg(key: Buffer): string {
  if (key.length === 16) return "aes-128-ecb";
  if (key.length === 24) return "aes-192-ecb";
  if (key.length === 32) return "aes-256-ecb";
  throw new Error("bad_session_key");
}
function aesEncrypt(text: string, key: Buffer): string {
  const c = createCipheriv(aesAlg(key), key, null);
  return Buffer.concat([c.update(text, "utf8"), c.final()]).toString("base64");
}
function aesDecryptToBytes(b64: string, key: Buffer): Buffer {
  const d = createDecipheriv(aesAlg(key), key, null);
  return Buffer.concat([d.update(Buffer.from(b64, "base64")), d.final()]);
}

function envelope(cfg: Cfg, code: string, content: string, signature: string, desc: Record<string, string>) {
  return {
    data: { content, signature, dataDescription: desc },
    globalInfo: {
      appId: APP_ID,
      version: APP_VERSION,
      dataExchangeId: randomUUID().replace(/-/g, ""),
      interfaceCode: code,
      requestCode: "TP",
      requestTime: kampalaNow(),
      responseCode: "TA",
      userName: "admin",
      deviceMac: "FFFFFFFFFFFF",
      deviceNo: cfg.device_no,
      tin: cfg.tin,
      brn: "",
      taxpayerID: "1",
      longitude: "0",
      latitude: "0",
      agentType: "0",
      extendField: { responseDateFormat: "dd/MM/yyyy", responseTimeFormat: "dd/MM/yyyy HH24:mi:ss" },
    },
    returnStateInfo: { returnCode: "", returnMessage: "" },
  };
}

class UraError extends Error {
  code: string;
  constructor(code: string, message: string) {
    super(message);
    this.code = code;
  }
}

async function post(cfg: Cfg, env: unknown): Promise<any> {
  const url = cfg.mode === "live" ? URL_LIVE : URL_TEST;
  const ctl = new AbortController();
  const timer = setTimeout(() => ctl.abort(), REQUEST_TIMEOUT_MS);
  try {
    const res = await fetch(url, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(env),
      signal: ctl.signal,
    });
    const text = await res.text();
    try {
      return JSON.parse(text);
    } catch (_e) {
      throw new UraError("bad_response", `URA answered with something unreadable (HTTP ${res.status}).`);
    }
  } catch (e) {
    if (e instanceof UraError) throw e;
    throw new UraError("unreachable", "Could not reach URA. Check the internet and try again.");
  } finally {
    clearTimeout(timer);
  }
}

// Reads the answer: checks URA's return code, decrypts the content when it is encrypted.
// deno-lint-ignore no-explicit-any
function readAnswer(resp: any, aesKey: Buffer | null): any {
  const st = resp?.returnStateInfo ?? {};
  const rc = String(st.returnCode ?? "");
  if (rc !== "00") throw new UraError(rc || "no_code", String(st.returnMessage ?? "URA refused the request."));
  const content = resp?.data?.content;
  if (!content) return {};
  const d = resp?.data?.dataDescription ?? {};
  let bytes: Buffer;
  if (String(d.codeType) === "1") {
    if (!aesKey) throw new UraError("no_key", "URA sent an encrypted answer but there is no session key.");
    bytes = aesDecryptToBytes(content, aesKey);
  } else {
    bytes = Buffer.from(content, "base64");
  }
  if (String(d.zipCode) === "1") bytes = gunzipSync(bytes);
  const s = bytes.toString("utf8");
  try {
    return JSON.parse(s);
  } catch (_e) {
    return { raw: s };
  }
}

// T104: URA gives the session key, locked with the shop's own public certificate.
async function fetchSessionKey(cfg: Cfg): Promise<Buffer> {
  const pem = unseal(cfg.key_enc);
  const resp = await post(cfg, envelope(cfg, "T104", "", "", DESC_PLAIN));
  const out = readAnswer(resp, null);
  const locked = String(out?.passowrdDes ?? out?.passwordDes ?? "");
  if (!locked) throw new UraError("no_key", "URA did not return a session key. Is the certificate the one URA has for this device?");
  const opened = privateDecrypt({ key: pem, padding: constants.RSA_PKCS1_PADDING }, Buffer.from(locked, "base64"));
  // URA locks the base64 text of the key; fall back to the raw bytes if that does not give an AES size.
  let key = Buffer.from(opened.toString("utf8").trim(), "base64");
  if (![16, 24, 32].includes(key.length)) key = opened;
  if (![16, 24, 32].includes(key.length)) throw new UraError("bad_key", "The session key from URA has an unexpected size.");
  await admin.from("efris_config").update({ aes_enc: seal(key.toString("base64")), aes_at: new Date().toISOString() })
    .eq("shop_id", cfg.shop_id);
  cfg.aes_enc = seal(key.toString("base64"));
  return key;
}

async function sessionKey(cfg: Cfg, force = false): Promise<Buffer> {
  if (!force && cfg.aes_enc) {
    try {
      return Buffer.from(unseal(cfg.aes_enc), "base64");
    } catch (_e) {
      // unreadable: get a new one
    }
  }
  return await fetchSessionKey(cfg);
}

// One encrypted, signed call. Gets a fresh session key once when URA says the old one is no good (401/402).
async function ura(cfg: Cfg, code: string, payload: unknown, tryAgain = true): Promise<any> {
  if (!cfg.key_enc) throw new UraError("no_certificate", "No certificate saved yet.");
  const key = await sessionKey(cfg);
  const content = aesEncrypt(JSON.stringify(payload), key);
  const sig = createSign("RSA-SHA1").update(content).sign(unseal(cfg.key_enc), "base64");
  const resp = await post(cfg, envelope(cfg, code, content, sig, DESC_AES));
  try {
    return readAnswer(resp, key);
  } catch (e) {
    if (tryAgain && e instanceof UraError && (e.code === "401" || e.code === "402")) {
      await sessionKey(cfg, true);
      return await ura(cfg, code, payload, false);
    }
    throw e;
  }
}

// ---------------------------------------------------------------------------------------------------------
// Money. Prices in the app are tax-INCLUSIVE whole UGX; URA wants net, tax and gross with 2 decimals.
// ---------------------------------------------------------------------------------------------------------
const cents = (n: number) => Math.round(n * 100);
const fix2 = (c: number) => (c / 100).toFixed(2);

function taxCents(grossUgx: number, cat: string): number {
  if (cat !== "01") return 0;
  // gross * 18 / 118, in cents, rounded half up
  return Math.round((grossUgx * 100 * 18) / 118);
}
const rateText = (cat: string) => (cat === "01" ? String(VAT_RATE) : cat === "02" ? "0" : "-");
const rateName = (cat: string) => (cat === "01" ? "Standard" : cat === "02" ? "Zero" : "Exempt");

// ---------------------------------------------------------------------------------------------------------
// Goods (T130) and invoice (T109)
// ---------------------------------------------------------------------------------------------------------
// deno-lint-ignore no-explicit-any
async function registerGoods(cfg: Cfg, goods: any[]): Promise<{ done: string[]; problems: Record<string, string> }> {
  const done: string[] = [];
  const problems: Record<string, string> = {};
  for (const g of goods) {
    const code = String(g.code ?? "");
    const category = String(g.cat || cfg.default_category || "");
    const unit = String(g.unit || cfg.default_unit || "");
    if (!code || !g.name) continue;
    if (!category) {
      problems[code] = "No URA commodity category. Set one on the product or a default in EFRIS settings.";
      continue;
    }
    if (!unit) {
      problems[code] = "No URA measure-unit code. Set one on the product or a default in EFRIS settings.";
      continue;
    }
    const row = (op: string) => ({
      operationType: op,
      goodsName: String(g.name).slice(0, 200),
      goodsCode: code,
      measureUnit: unit,
      unitPrice: String(g.price ?? 0),
      currency: "101",
      commodityCategoryId: category,
      haveExciseTax: "102",
      description: "",
      stockPrewarning: "0",
      pieceMeasureUnit: "",
      havePieceUnit: "102",
      pieceUnitPrice: "",
      packageScaledValue: "",
      pieceScaledValue: "",
      exciseDutyCode: "",
      haveOtherUnit: "102",
      goodsTypeCode: g.service ? "102" : "101", // 101 goods, 102 service
    });
    try {
      let out = await ura(cfg, "T130", [row("101")]);
      let r = Array.isArray(out) ? out[0] : null;
      let rc = String(r?.returnCode ?? "00");
      let rm = String(r?.returnMessage ?? "");
      if (rc !== "00" && /exist|already|duplicate/i.test(rm)) {
        out = await ura(cfg, "T130", [row("102")]);
        r = Array.isArray(out) ? out[0] : null;
        rc = String(r?.returnCode ?? "00");
        rm = String(r?.returnMessage ?? "");
      }
      if (rc === "00") done.push(code);
      else problems[code] = rm || `URA code ${rc}`;
    } catch (e) {
      problems[code] = e instanceof Error ? e.message : "failed";
    }
  }
  return { done, problems };
}

// deno-lint-ignore no-explicit-any
function buildT109(cfg: Cfg, s: any) {
  // deno-lint-ignore no-explicit-any
  const items: any[] = Array.isArray(s.items) ? s.items : [];
  if (!items.length) throw new UraError("bad_input", "The sale has no items.");

  const goods = [];
  const byCat: Record<string, { gross: number; tax: number }> = {};
  let grossAll = 0;
  let taxAll = 0;
  let n = 0;
  for (const it of items) {
    const cat = ["01", "02", "03"].includes(String(it.tax_cat)) ? String(it.tax_cat) : "01";
    const grossUgx = Math.round(Number(it.total)); // what the customer paid for this line
    const listUgx = Math.round(Number(it.list_total ?? it.total)); // the price before any discount
    const qty = Number(it.qty);
    if (!(grossUgx > 0) || !(qty > 0) || listUgx < grossUgx) throw new UraError("bad_input", "A line has no quantity or no amount.");
    const gc = cents(grossUgx);
    const tc = taxCents(grossUgx, cat);
    const category = String(it.cat || cfg.default_category || "");
    const unit = String(it.unit || cfg.default_unit || "");
    if (!category || !unit) {
      throw new UraError("bad_input", `"${it.name}" has no URA commodity category or measure unit.`);
    }
    byCat[cat] ??= { gross: 0, tax: 0 };
    byCat[cat].gross += gc;
    byCat[cat].tax += tc;
    grossAll += gc;
    taxAll += tc;
    const row = {
      item: String(it.name).slice(0, 200),
      itemCode: String(it.code),
      qty: String(qty),
      unitOfMeasure: unit,
      unitPrice: (listUgx / qty).toFixed(4),
      total: fix2(cents(listUgx)),
      taxRate: rateText(cat),
      tax: fix2(taxCents(listUgx, cat)),
      discountTotal: "",
      discountTaxRate: "",
      orderNumber: String(n),
      discountFlag: "2", // 2 = no discount, 1 = discounted item, 0 = the discount line itself
      deemedFlag: "2",
      exciseFlag: "2",
      categoryId: "",
      categoryName: "",
      goodsCategoryId: category,
      goodsCategoryName: "",
      exciseRate: "",
      exciseRule: "",
      exciseTax: "",
      pack: "",
      stick: "",
      exciseUnit: "",
      exciseCurrency: "",
      exciseRateName: "",
    };
    n++;
    if (listUgx > grossUgx) {
      // URA wants a discount as two rows: the item at its full price (flag 1) and a negative row (flag 0).
      const discC = cents(listUgx - grossUgx);
      const discTaxC = taxCents(listUgx, cat) - tc; // so the two rows add up to the tax of what was really charged
      goods.push({ ...row, discountTotal: "-" + fix2(discC), discountTaxRate: rateText(cat), discountFlag: "1" });
      goods.push({
        ...row,
        item: (String(it.name).slice(0, 190) + " (discount)"),
        qty: "",
        unitOfMeasure: "",
        unitPrice: "",
        total: "-" + fix2(discC),
        tax: "-" + fix2(discTaxC),
        discountTotal: "",
        discountTaxRate: "",
        orderNumber: String(n),
        discountFlag: "0",
      });
      n++;
    } else {
      goods.push(row);
    }
  }

  const taxDetails = Object.entries(byCat).map(([cat, v]) => ({
    taxCategoryCode: cat,
    netAmount: fix2(v.gross - v.tax),
    taxRate: rateText(cat),
    taxAmount: fix2(v.tax),
    grossAmount: fix2(v.gross),
    exciseUnit: "",
    exciseCurrency: "",
    taxRateName: rateName(cat),
  }));

  // Payments: what was paid by method, and what stays on credit.
  const pays: { paymentMode: string; paymentAmount: string; orderNumber: string }[] = [];
  let paid = 0;
  // deno-lint-ignore no-explicit-any
  for (const p of (Array.isArray(s.pays) ? s.pays : []) as any[]) {
    const a = Math.round(Number(p.amount));
    if (!(a > 0)) continue;
    paid += a;
    pays.push({ paymentMode: PAY_MODE[String(p.method)] ?? "102", paymentAmount: fix2(cents(a)), orderNumber: "a" });
  }
  const credit = Math.round(grossAll / 100) - paid;
  if (credit > 0) pays.push({ paymentMode: PAY_MODE.credit, paymentAmount: fix2(cents(credit)), orderNumber: "a" });

  const tin = String(s.buyer_tin ?? "").trim();
  return {
    sellerDetails: {
      tin: cfg.tin,
      ninBrn: "",
      legalName: cfg.legal_name,
      businessName: cfg.business_name || cfg.legal_name,
      address: cfg.address,
      mobilePhone: cfg.phone,
      linePhone: "",
      emailAddress: cfg.email,
      placeOfBusiness: cfg.address,
      referenceNo: String(s.ref),
      branchId: cfg.branch_id,
      isCheckReferenceNo: "1",
    },
    basicInformation: {
      invoiceNo: "",
      antifakeCode: "",
      deviceNo: cfg.device_no,
      issuedDate: kampalaNow(),
      operator: String(s.cashier ?? "").slice(0, 60),
      currency: "UGX",
      oriInvoiceId: "",
      invoiceType: "1",
      invoiceKind: cfg.invoice_kind || "1",
      dataSource: cfg.data_source || "103",
      invoiceIndustryCode: cfg.industry_code || "101",
      isBatch: "0",
    },
    buyerDetails: {
      buyerTin: tin,
      buyerNinBrn: "",
      buyerPassportNum: "",
      buyerLegalName: String(s.buyer_name ?? "").slice(0, 100),
      buyerBusinessName: "",
      buyerAddress: "",
      buyerEmail: "",
      buyerMobilePhone: "",
      buyerLinePhone: "",
      buyerPlaceOfBusi: "",
      buyerType: tin ? "0" : "1",
      buyerCitizenship: "",
      buyerSector: "",
      buyerReferenceNo: "",
    },
    goodsDetails: goods,
    taxDetails,
    summary: {
      netAmount: fix2(grossAll - taxAll),
      taxAmount: fix2(taxAll),
      grossAmount: fix2(grossAll),
      itemCount: String(goods.length),
      modeCode: "1",
      remarks: "",
      qrCode: "",
    },
    payWay: pays,
  };
}

// ---------------------------------------------------------------------------------------------------------
// Actions
// ---------------------------------------------------------------------------------------------------------
const publicCfg = (c: Cfg | null) => ({
  configured: !!c && !!c.tin && !!c.device_no,
  enabled: !!c?.enabled,
  mode: c?.mode ?? "test",
  tin: c?.tin ?? "",
  device_no: c?.device_no ?? "",
  legal_name: c?.legal_name ?? "",
  business_name: c?.business_name ?? "",
  address: c?.address ?? "",
  phone: c?.phone ?? "",
  email: c?.email ?? "",
  branch_id: c?.branch_id ?? "",
  default_unit: c?.default_unit ?? "",
  default_category: c?.default_category ?? "",
  industry_code: c?.industry_code ?? "101",
  invoice_kind: c?.invoice_kind ?? "1",
  data_source: c?.data_source ?? "103",
  has_key: !!c?.key_enc,
  key_hint: c?.key_hint ?? "",
});

// deno-lint-ignore no-explicit-any
async function status(me: any) {
  const c = await loadConfig(me.shop_id);
  return reply({ ok: true, ...publicCfg(c) });
}

function keyFromP12(b64: string, password: string): { pem: string; hint: string } {
  let p12;
  try {
    const der = forge.util.decode64(b64);
    p12 = forge.pkcs12.pkcs12FromAsn1(forge.asn1.fromDer(der), false, password);
  } catch (_e) {
    throw new UraError("bad_certificate", "The certificate file or its password is not right.");
  }
  // deno-lint-ignore no-explicit-any
  let key: any = null;
  for (const t of [forge.pki.oids.pkcs8ShroudedKeyBag, forge.pki.oids.keyBag]) {
    const bags = p12.getBags({ bagType: t })[t as string];
    if (bags && bags.length && bags[0].key) {
      key = bags[0].key;
      break;
    }
  }
  if (!key) throw new UraError("bad_certificate", "No private key was found in that file.");
  let hint = "private key";
  const cb = p12.getBags({ bagType: forge.pki.oids.certBag })[forge.pki.oids.certBag as string];
  if (cb && cb.length && cb[0].cert) {
    const cn = cb[0].cert.subject.getField("CN");
    if (cn) hint = String(cn.value);
  }
  return { pem: forge.pki.privateKeyToPem(key), hint };
}

// deno-lint-ignore no-explicit-any
async function save(me: any, b: any) {
  if (me.role !== "owner") return fail("not_allowed");
  if (await licenceBlocked(me.shop_id)) return fail("license_blocked");
  if (MASTER.length < 24) return fail("master_key_missing", "The EFRIS_MASTER_KEY secret is not set on the server.");
  const old = await loadConfig(me.shop_id);
  const s = (v: unknown, max = 200) => String(v ?? "").trim().slice(0, max);
  const tin = s(b.tin, 20);
  const device = s(b.device_no, 60);
  const mode = b.mode === "live" ? "live" : "test";
  if (b.enabled && (!tin || !device)) return fail("bad_input", "Enter the TIN and the device number first.");
  const row: Record<string, unknown> = {
    shop_id: me.shop_id,
    enabled: !!b.enabled,
    mode,
    tin,
    device_no: device,
    legal_name: s(b.legal_name),
    business_name: s(b.business_name),
    address: s(b.address),
    phone: s(b.phone, 40),
    email: s(b.email, 100),
    branch_id: s(b.branch_id, 40),
    default_unit: s(b.default_unit, 10),
    default_category: s(b.default_category, 30),
    industry_code: s(b.industry_code, 10) || "101",
    invoice_kind: ["1", "2"].includes(s(b.invoice_kind, 2)) ? s(b.invoice_kind, 2) : "1",
    data_source: s(b.data_source, 10) || "103",
    updated_at: new Date().toISOString(),
  };
  try {
    if (b.p12_b64) {
      const k = keyFromP12(String(b.p12_b64), String(b.p12_password ?? ""));
      row.key_enc = seal(k.pem);
      row.key_hint = k.hint;
      row.aes_enc = null; // a new certificate means a new session key
      row.aes_at = null;
    } else if (b.key_pem) {
      const pem = String(b.key_pem).trim();
      if (!/-----BEGIN [A-Z ]*PRIVATE KEY-----/.test(pem)) throw new UraError("bad_certificate", "That is not a private key.");
      row.key_enc = seal(pem);
      row.key_hint = "private key (PEM)";
      row.aes_enc = null;
      row.aes_at = null;
    }
  } catch (e) {
    if (e instanceof UraError) return fail(e.code, e.message);
    return fail("server_error");
  }
  // Changing the TIN, the device or the test/live switch also means a new session.
  if (old && (old.tin !== tin || old.device_no !== device || old.mode !== mode)) {
    row.aes_enc = null;
    row.aes_at = null;
  }
  if (b.enabled && !(row.key_enc ?? old?.key_enc)) return fail("bad_input", "Upload the certificate before switching EFRIS on.");
  const { error } = await admin.from("efris_config").upsert(row, { onConflict: "shop_id" });
  if (error) return fail("server_error");
  return await status(me);
}

// deno-lint-ignore no-explicit-any
async function test(me: any) {
  if (me.role !== "owner") return fail("not_allowed");
  if (await licenceBlocked(me.shop_id)) return fail("license_blocked");
  const cfg = await loadConfig(me.shop_id);
  if (!cfg || !cfg.tin || !cfg.device_no || !cfg.key_enc) return fail("bad_input", "Save the TIN, device number and certificate first.");
  try {
    await sessionKey(cfg, true); // T104
    await logCall(me.shop_id, "T104", null, true, "00", "session key");
    const out = await ura(cfg, "T103", {}); // login: returns the taxpayer and device details
    await logCall(me.shop_id, "T103", null, true, "00", "login");
    const t = out?.taxpayer ?? {};
    const d = out?.device ?? {};
    return reply({
      ok: true,
      legal_name: String(t.legalName ?? ""),
      business_name: String(t.businessName ?? ""),
      taxpayer_type: String(t.taxpayerType ?? ""),
      device_status: String(d.deviceStatus ?? d.status ?? ""),
      mode: cfg.mode,
    });
  } catch (e) {
    const code = e instanceof UraError ? e.code : "error";
    const msg = e instanceof Error ? e.message : "failed";
    await logCall(me.shop_id, "TEST", null, false, code, msg);
    return fail(code === "unreachable" ? "unreachable" : "efris_rejected", msg);
  }
}

// deno-lint-ignore no-explicit-any
async function register(me: any, b: any) {
  if (await licenceBlocked(me.shop_id)) return fail("license_blocked");
  const cfg = await loadConfig(me.shop_id);
  if (!cfg?.enabled) return fail("efris_off");
  // deno-lint-ignore no-explicit-any
  const goods: any[] = Array.isArray(b.goods) ? b.goods.slice(0, 40) : [];
  try {
    const r = await registerGoods(cfg, goods);
    await logCall(me.shop_id, "T130", null, Object.keys(r.problems).length === 0, "00", `${r.done.length} ok`);
    return reply({ ok: true, done: r.done, problems: r.problems });
  } catch (e) {
    return fail(e instanceof UraError && e.code === "unreachable" ? "unreachable" : "efris_rejected",
      e instanceof Error ? e.message : "failed");
  }
}

// A full-cancellation credit note, built from the invoice exactly as URA holds it (T108).
// deno-lint-ignore no-explicit-any
function creditBody(cfg: any, inv: any, ref: string, note: string, now: string) {
  const neg = (v: unknown) => (-Math.abs(Number(v))).toFixed(2);
  // deno-lint-ignore no-explicit-any
  const lines: any[] = [];
  for (const g of inv.goodsDetails ?? []) {
    if (String(g.discountFlag) === "0") { // a discount row: net it into the item above it
      const p = lines[lines.length - 1];
      p.total = Number(p.total) + Number(g.total);
      p.tax = Number(p.tax) + Number(g.tax);
    } else lines.push({ ...g });
  }
  const goodsDetails = lines.map((g) => ({
    ...g,
    qty: String(-Math.abs(Number(g.qty))),
    unitPrice: (Math.abs(Number(g.total)) / Math.abs(Number(g.qty))).toFixed(4),
    total: neg(g.total),
    tax: neg(g.tax),
    discountTotal: "",
    discountTaxRate: "",
    discountFlag: "2",
  }));
  // deno-lint-ignore no-explicit-any
  const taxDetails = (inv.taxDetails ?? []).map((t: any) => ({
    ...t, netAmount: neg(t.netAmount), taxAmount: neg(t.taxAmount), grossAmount: neg(t.grossAmount),
  }));
  const sum = inv.summary ?? {};
  return {
    oriInvoiceId: String(inv.basicInformation?.invoiceId ?? ""),
    oriInvoiceNo: String(inv.basicInformation?.invoiceNo ?? ""),
    reasonCode: "102", // cancellation of the purchase
    reason: "",
    applicationTime: now,
    invoiceApplyCategoryCode: "101",
    currency: "UGX",
    contactName: "",
    contactMobileNum: "",
    contactEmail: "",
    source: "103",
    remarks: note.slice(0, 200) || "Sale voided",
    sellersReferenceNo: ("CN" + ref).slice(0, 50),
    goodsDetails,
    taxDetails,
    summary: {
      netAmount: neg(sum.netAmount), taxAmount: neg(sum.taxAmount), grossAmount: neg(sum.grossAmount),
      itemCount: String(goodsDetails.length), modeCode: "0", qrCode: "",
    },
    payWay: [{ paymentMode: inv.payWay?.[0]?.paymentMode ?? "102", paymentAmount: Math.abs(Number(sum.grossAmount)).toFixed(2), orderNumber: "a" }],
    buyerDetails: inv.buyerDetails ?? {},
    importServicesSeller: {},
    basicInformation: {
      operator: String(cfg.business_name || cfg.legal_name || "Owner"),
      invoiceKind: cfg.invoice_kind, invoiceIndustryCode: cfg.industry_code, branchId: cfg.branch_id,
    },
  };
}

// First call applies for the credit note (T110); later calls ask whether URA approved it (T111).
// deno-lint-ignore no-explicit-any
async function credit(me: any, b: any) {
  if (me.role !== "owner" && me.role !== "manager") return fail("not_allowed");
  if (await licenceBlocked(me.shop_id)) return fail("license_blocked");
  const cfg = await loadConfig(me.shop_id);
  if (!cfg?.enabled) return fail("efris_off");
  const ref = String(b.ref ?? ""), fdn = String(b.fdn ?? "");
  if (!ref || !fdn) return fail("bad_input");
  let iface = "T111";
  try {
    const { data: log } = await admin.from("efris_log").select("message")
      .eq("shop_id", me.shop_id).eq("interface", "T110").eq("ref", ref).eq("ok", true)
      .order("at", { ascending: false }).limit(1).maybeSingle();
    let appRef = String(log?.message ?? "");
    if (!appRef) {
      iface = "T110";
      const inv = await ura(cfg, "T108", { invoiceNo: fdn });
      const out = await ura(cfg, "T110", creditBody(cfg, inv, ref, String(b.reason ?? ""), kampalaNow()));
      appRef = String(out?.referenceNo ?? "");
      if (!appRef) throw new UraError("no_ref", "URA gave no application reference.");
      await logCall(me.shop_id, "T110", ref, true, "00", appRef);
      return reply({ ok: true, state: "pending", reference: appRef });
    }
    const q = await ura(cfg, "T111", {
      referenceNo: appRef, oriInvoiceNo: "", invoiceNo: "", combineKeywords: "", approveStatus: "",
      queryType: "1", invoiceApplyCategoryCode: "101", startDate: "", endDate: "", pageNo: "1", pageSize: "10",
    });
    const rec = q?.records?.[0] ?? {};
    const code = String(rec.approveStatus ?? "102");
    const state = code === "101" ? "approved" : code === "103" || code === "104" ? "rejected" : "pending";
    return reply({ ok: true, state, reference: appRef, credit_fdn: String(rec.invoiceNo ?? "") });
  } catch (e) {
    const msg = e instanceof Error ? e.message : "failed";
    await logCall(me.shop_id, iface, ref, false, e instanceof UraError ? e.code : "error", msg);
    return fail("efris_rejected", msg);
  }
}

// deno-lint-ignore no-explicit-any
async function submit(me: any, b: any) {
  if (await licenceBlocked(me.shop_id)) return fail("license_blocked");
  const cfg = await loadConfig(me.shop_id);
  if (!cfg?.enabled) return fail("efris_off");
  const sale = b.sale;
  if (!sale || !sale.ref) return fail("bad_input");
  const ref = String(sale.ref);
  try {
    // Items URA does not know yet are uploaded first (T130).
    let registered: string[] = [];
    // deno-lint-ignore no-explicit-any
    const toRegister: any[] = Array.isArray(sale.register) ? sale.register : [];
    if (toRegister.length) {
      const r = await registerGoods(cfg, toRegister);
      registered = r.done;
      const bad = Object.entries(r.problems);
      if (bad.length) {
        const first = bad[0];
        const name = toRegister.find((g) => String(g.code) === first[0])?.name ?? first[0];
        throw new UraError("goods", `"${name}": ${first[1]}`);
      }
    }
    const out = await ura(cfg, "T109", buildT109(cfg, sale));
    const bi = out?.basicInformation ?? {};
    const fdn = String(bi.invoiceNo ?? "");
    if (!fdn) throw new UraError("no_fdn", "URA accepted the request but returned no fiscal document number.");
    await logCall(me.shop_id, "T109", ref, true, "00", fdn);
    return reply({
      ok: true,
      fdn,
      code: String(bi.antifakeCode ?? ""),
      invoice_id: String(bi.invoiceId ?? ""),
      qr: String(out?.summary?.qrCode ?? ""),
      registered,
    });
  } catch (e) {
    const code = e instanceof UraError ? e.code : "error";
    const msg = e instanceof Error ? e.message : "failed";
    await logCall(me.shop_id, "T109", ref, false, code, msg);
    if (code === "unreachable" || code === "bad_response") return fail("unreachable", msg);
    // The reference number was already used: the first attempt reached URA but its answer was lost.
    if (/reference/i.test(msg) && /(exist|duplicate|repeat|already)/i.test(msg)) {
      return fail("duplicate", "URA already has this sale. Open it on the EFRIS portal to copy its FDN, or void the sale.");
    }
    return fail("efris_rejected", `${msg}${/^\d+$/.test(code) ? ` (URA ${code})` : ""}`);
  }
}

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  try {
    const body = await req.json();
    if (body.action === "ping") return reply({ ok: true });
    const me = await caller(req);
    if (!me) return fail("not_allowed");
    if (body.action === "status") return await status(me);
    if (body.action === "save") return await save(me, body);
    if (body.action === "test") return await test(me);
    if (body.action === "register") return await register(me, body);
    if (body.action === "credit") return await credit(me, body);
    if (body.action === "submit") return await submit(me, body);
    return fail("bad_input");
  } catch (_e) {
    return fail("server_error");
  }
});
