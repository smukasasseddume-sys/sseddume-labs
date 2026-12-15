import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';

const _uuid = Uuid();
String newId() => _uuid.v4();
int nowMs() => DateTime.now().millisecondsSinceEpoch;

// ---------- money ----------
// All money is a whole number of Uganda shillings (UGX). No decimals, no float errors.

String fmtNum(int v) {
  final s = v.abs().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return (v < 0 ? '-' : '') + b.toString();
}

String fmtMoney(int v) => 'UGX ${fmtNum(v)}';

/// Round to the nearest [step] shillings (e.g. 50). A positive amount never rounds down to 0.
int roundTo(int v, int step) {
  if (step <= 1) return v;
  final r = ((v + step ~/ 2) ~/ step) * step;
  return (v > 0 && r == 0) ? step : r;
}

/// Price for [qty] base units when [price] is charged per [priceQty] base units.
int lineTotal(int qty, int price, int priceQty, int rounding) {
  if (priceQty <= 0 || qty <= 0) return 0;
  final raw = (qty * price + priceQty ~/ 2) ~/ priceQty;
  return roundTo(raw, rounding);
}

/// "Give me 2,000 worth": how many base units does that money buy?
int qtyForMoney(int money, int price, int priceQty) {
  if (price <= 0 || money <= 0) return 0;
  return (money * priceQty) ~/ price;
}

// ---------- quantities ----------
// Quantities are whole numbers of the smallest unit: grams (g), millilitres (ml) or pieces (pc).

String _dec(int q, int div) {
  final neg = q < 0;
  final a = q.abs();
  final whole = a ~/ div;
  final frac = a % div;
  final sign = neg ? '-' : '';
  if (frac == 0) return '$sign$whole';
  final f = frac.toString().padLeft(3, '0').replaceFirst(RegExp(r'0+$'), '');
  return '$sign$whole.$f';
}

/// Smallest-unit words offered besides g, ml and pc. The last five are for services (a room night, an hour...).
const List<String> kCountUnits = [
  'bottle', 'tin', 'packet', 'sachet', 'tray', 'roll', 'bag', 'bunch', 'box', 'plate', 'cup', 'glass', 'tot',
  'portion', 'night', 'hour', 'day', 'session', 'trip',
];

/// Everything except weight (g) and volume (ml) is counted one by one.
bool isCountUnit(String u) => u != 'g' && u != 'ml';

/// "1 bottle", "12 bottles". Only the words we know get an s; a word the shop typed itself stays as typed.
String _unitWord(int q, String u) {
  if (q.abs() == 1 || (u != 'pc' && !kCountUnits.contains(u))) return u;
  if (u.endsWith('x') || u.endsWith('s') || u.endsWith('ch') || u.endsWith('sh')) return '${u}es';
  return '${u}s';
}

String fmtQty(int q, String base) {
  if (base == 'g' && q.abs() >= 1000) return '${_dec(q, 1000)} kg';
  if (base == 'ml' && q.abs() >= 1000) return '${_dec(q, 1000)} L';
  return '$q ${_unitWord(q, base)}';
}

/// Turn what the user typed ("1.5") in a unit worth [baseQty] base units (kg = 1000) into base units.
int? parseUnits(String text, int baseQty) {
  final d = double.tryParse(text.trim().replaceAll(',', '.'));
  if (d == null || d <= 0) return null;
  final r = (d * baseQty).round();
  return r <= 0 ? null : r;
}

// ---------- codes ----------

int _ean13Check(String twelve) {
  var sum = 0;
  for (var i = 0; i < 12; i++) {
    final d = int.parse(twelve[i]);
    sum += (i % 2 == 0) ? d : d * 3;
  }
  return (10 - sum % 10) % 10;
}

/// In-store EAN-13 code. Prefix 20-29 is reserved worldwide for shop-internal use,
/// so it can never clash with a real manufacturer barcode.
String newInternalCode() {
  final r = Random.secure();
  final b = StringBuffer('20');
  for (var i = 0; i < 10; i++) {
    b.write(r.nextInt(10));
  }
  final s = b.toString();
  return s + _ean13Check(s).toString();
}

// ---------- phone ----------

String normPhone(String raw) {
  var d = raw.replaceAll(RegExp(r'[^0-9]'), '');
  if (d.startsWith('0')) d = '256${d.substring(1)}';
  return d;
}

// ---------- dates ----------

const _mon = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

String fmtDate(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${d.day} ${_mon[d.month - 1]} ${d.year}';
}

String fmtDateTime(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.day} ${_mon[d.month - 1]} ${two(d.hour)}:${two(d.minute)}';
}

// ---------- passwords (local phase; replaced by server accounts when sync arrives) ----------

String newSalt() {
  final r = Random.secure();
  return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}

String hashPassword(String password, String salt) {
  final bytes = utf8.encode('$salt:$password');
  var digest = sha256.convert(bytes);
  for (var i = 0; i < 20000; i++) {
    digest = sha256.convert([...digest.bytes, ...bytes]);
  }
  return digest.toString();
}
