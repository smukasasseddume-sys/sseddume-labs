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

/// Units the shop can pick as a product's smallest unit. g and ml are measured (they show as kg / L when large);
/// all the others are simply counted. Any other name can be typed too.
const List<String> kBaseUnits = ['pc', 'g', 'ml', 'bottle', 'tin', 'sachet', 'packet', 'sack', 'bag', 'box', 'bunch'];

/// Units that make sense for services.
const List<String> kServiceUnits = ['job', 'hour', 'day', 'session'];

/// A unit that is counted (pieces, bottles, tins...) rather than weighed or poured.
bool isCountUnit(String base) => base != 'g' && base != 'ml';

const Map<String, String> _plurals = {
  'bottle': 'bottles',
  'tin': 'tins',
  'sachet': 'sachets',
  'packet': 'packets',
  'sack': 'sacks',
  'bag': 'bags',
  'box': 'boxes',
  'bunch': 'bunches',
  'job': 'jobs',
  'hour': 'hours',
  'day': 'days',
  'session': 'sessions',
};

String fmtQty(int q, String base) {
  if (base == 'g' && q.abs() >= 1000) return '${_dec(q, 1000)} kg';
  if (base == 'ml' && q.abs() >= 1000) return '${_dec(q, 1000)} L';
  if (q.abs() != 1 && _plurals.containsKey(base)) return '$q ${_plurals[base]}';
  return '$q $base';
}

/// A cleaned-up unit name typed by the user: lower case, one word-ish, at most 12 characters.
String cleanUnit(String raw) {
  final s = raw.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  return s.length > 12 ? s.substring(0, 12).trim() : s;
}

/// Discount in UGX from an amount or a percentage of [full]; the price left to pay is rounded to [rounding].
/// Never takes the price below 1 UGX.
int discountFrom({required int full, int? amount, double? percent, required int rounding}) {
  if (full <= 1) return 0;
  var net = full;
  if (amount != null) {
    net = full - amount;
  } else if (percent != null) {
    net = full - ((full * percent) / 100).round();
  }
  net = roundTo(net, rounding);
  if (net < 1) net = 1;
  if (net > full) net = full;
  return full - net;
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
