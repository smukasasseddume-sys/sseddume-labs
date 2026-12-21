#!/usr/bin/env python3
"""Server tests. Run:  python3 tests/run_tests.py     (needs node, npx and a local PostgreSQL; in CI set PGURL)"""
import os, subprocess, sys, tempfile, shutil, re

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PGURL = os.environ.get("PGURL", "")  # e.g. postgresql://postgres:postgres@localhost:5432
failed = 0

def sh(cmd, **kw):
    return subprocess.run(cmd, capture_output=True, text=True, **kw)

def check(name, ok, detail=""):
    global failed
    print(("PASS  " if ok else "FAIL  ") + name + ("" if ok else "\n" + detail))
    failed += 0 if ok else 1

def read(p): return open(os.path.join(ROOT, p)).read()

# ---- 1. logic taken straight out of the Edge Functions
def js_test(name, code, expect):
    d = tempfile.mkdtemp(); f = os.path.join(d, "t.ts"); open(f, "w").write(code)
    b = sh(["npx", "-y", "esbuild@0.24.0", f, "--log-level=error"])
    if b.returncode: return check(name, False, b.stderr)
    r = sh(["node", "-e", b.stdout]); ok = r.returncode == 0 and expect in r.stdout
    check(name, ok, r.stdout + r.stderr); shutil.rmtree(d)

sms = read("server/06_momo_sms.ts"); sms = sms[sms.index("export function parseSms"):sms.index("Deno.serve")].replace("export ", "")
js_test("SMS reader", sms + """
const assert = require('node:assert'); const S = '1<4;<9>56673?=>>27>1';
assert.deepStrictEqual(parseSms(S, 'RECEIVED. TID164121758728 UGX 500 from 755882770 referenceAPCUG224991319437824. BalUGX 500.'),
  { tid: '164121758728', amount: 500, network: 'AIRTEL', from: '0755882770', alt: 'APCUG224991319437824' });
assert.strictEqual(parseSms(S, 'RECEIVED. TID 164121750200. UGX 1,000 from 702925555, NAME. Bal UGX 1,289.').amount, 1000);
assert.strictEqual(parseSms(S, 'PAID.TID 164121758728. UGX 500 to SSEDDUME LABS Charge UGX 100. Bal UGX 689.'), null);
assert.strictEqual(parseSms(S, 'FAILED. TID 164121735092 Amount entered is not allowed.'), null);
assert.strictEqual(parseSms('0772000000', 'You have received UGX 5,000. Transaction ID: 12345678901'), null);
assert.strictEqual(parseSms('MTN', 'You have received UGX 300. Transaction ID: 12345678901'), null);
console.log('ok');""", "ok")

pay = read("server/05_pay.ts"); a = pay.index("function priceOptions"); b = pay.index("function payProblem"); b = pay.rfind("// deno-lint-ignore", 0, b)
js_test("Prices", pay[a:b].replace("async function", "function") + """
const assert = require('node:assert'); const amounts = w => priceOptions({ max_workers: w, plan: 'CUSTOM' }).map(x => x.amount);
assert.deepStrictEqual(amounts(2), [5000, 20000, 55000, 220000]); assert.deepStrictEqual(amounts(5), [10000, 40000, 110000, 440000]);
assert.deepStrictEqual(amounts(8), [16000, 64000, 176000, 704000]);
assert.deepStrictEqual(priceOptions({ monthly_price: 500 }).map(x => x.months), [1, 12]); console.log('ok');""", "ok")

ef = read("server/04_efris.ts"); ef = ef[ef.index("function creditBody"):ef.index("// First call applies")]
js_test("Credit note from a discounted invoice", ef.replace("// deno-lint-ignore no-explicit-any\n", "") + """
const assert = require('node:assert');
const r = creditBody({}, { basicInformation: { invoiceId: '1', invoiceNo: 'F' }, goodsDetails: [
  { qty: '2', total: '2000.00', tax: '305.08', discountFlag: '1', orderNumber: '0' }, { total: '-200.00', tax: '-30.51', discountFlag: '0' }],
  summary: { netAmount: '1525.43', taxAmount: '274.57', grossAmount: '1800.00' } }, 'x', '', 't');
assert.strictEqual(r.goodsDetails.length, 1); assert.strictEqual(r.goodsDetails[0].qty, '-2'); assert.strictEqual(r.goodsDetails[0].total, '-1800.00');
assert.strictEqual(r.summary.grossAmount, '-1800.00'); assert.strictEqual(r.payWay[0].paymentAmount, '1800.00'); console.log('ok');""", "ok")

# ---- 1b. the Dart code: message keys and function names
r = sh(["python3", os.path.join(ROOT, "tests/dart_checks.py")]); check("Dart names and message keys", r.returncode == 0, r.stdout + r.stderr)

# ---- 2. the database scripts, in order, on an empty database
def psql(db, *args):
    if PGURL: return sh(["psql", f"{PGURL}/{db}", "-q", "-v", "ON_ERROR_STOP=1", *args])
    return sh(["runuser", "-u", "postgres", "--", "psql", "-d", db, "-q", "-v", "ON_ERROR_STOP=1", *args])

if shutil.which("psql"):
    psql("postgres", "-c", "drop database if exists sseddume_test"); psql("postgres", "-c", "create database sseddume_test")
    files = ["tests/stub.sql", "server/01_setup.sql", "server/03_licenses.sql", "server/04_efris.sql", "server/05_payments.sql",
             "server/06_momo.sql", "server/07_realtime_members.sql", "server/09_licence_cleanup.sql", "server/06_momo.sql"]  # 06 twice: must be safe to re-run
    for f in files:
        r = psql("sseddume_test", "-f", os.path.join(ROOT, f)); check("SQL " + f, r.returncode == 0, r.stderr)
    r = psql("sseddume_test", "-f", os.path.join(ROOT, "tests/flow.sql")); check("Payment flow and dashboard columns", r.returncode == 0, r.stderr)
else:
    print("SKIP  database tests (psql not found)")

print("\n%d failed" % failed); sys.exit(1 if failed else 0)
