import 'package:sqflite/sqflite.dart';
import '../core/util.dart';
import 'db.dart';
import 'sync_repo.dart';

/// Local side of EFRIS: what a sale looks like for URA, and where each sale stands.
///
/// Sale states (column sales.efris_state):
///   null         the sale never needed EFRIS (EFRIS was off, or the sale was voided before URA saw it)
///   pending      waiting to be sent to URA (this phone, [sales.efris_dev], keeps trying)
///   done         URA accepted it: FDN + verification code are saved
///   failed       URA refused it (see efris_err). Fix the cause, then Retry.
///   credit_todo  the sale was voided after URA accepted it: a credit note is needed on URA's side
class EfrisRepo {
  /// The sale as the "efris" Edge Function wants it. Null if the sale is gone.
  static Future<Map<String, Object?>?> payloadFor(String saleId) async {
    final db = await AppDb.get();
    final rows = await db.rawQuery('''
      SELECT s.*, u.display_name AS cashier, c.name AS customer
      FROM sales s
      LEFT JOIN users u ON u.id = s.user_id
      LEFT JOIN customers c ON c.id = s.customer_id
      WHERE s.id=?''', [saleId]);
    if (rows.isEmpty) return null;
    final s = rows.first;
    final items = await db.rawQuery('''
      SELECT p.id AS pid, p.name AS name, p.code AS code, p.tax_cat AS tax_cat, p.efris_cat AS cat,
             p.efris_unit AS unit, p.efris_reg AS reg, p.price AS price, p.price_qty AS price_qty, p.kind AS kind,
             i.qty AS qty, i.line_total AS total, COALESCE(i.list_total, i.line_total) AS list_total
      FROM sale_items i JOIN products p ON p.id = i.product_id WHERE i.sale_id=?''', [saleId]);
    final pays = await db.query('payments', where: 'sale_id=?', whereArgs: [saleId]);
    return {
      'ref': saleId,
      'cashier': s['cashier'],
      'buyer_name': (s['buyer_name'] as String?) ?? (s['customer'] as String?) ?? '',
      'buyer_tin': s['buyer_tin'] ?? '',
      'items': [
        for (final i in items)
          {
            'name': i['name'],
            'code': i['code'],
            'qty': i['qty'],
            // what was charged, and the price before any discount (the difference is sent to URA as a discount)
            'total': i['total'],
            'list_total': i['list_total'],
            'tax_cat': i['tax_cat'] ?? '01',
            'cat': i['cat'] ?? '',
            'unit': i['unit'] ?? '',
          }
      ],
      'pays': [
        for (final p in pays) {'method': p['method'], 'amount': p['amount']}
      ],
      // Products URA has not accepted yet are sent along; the server uploads them first.
      'register': [
        for (final i in items)
          if (i['reg'] == null) _goods(i)
      ],
    };
  }

  static Map<String, Object?> _goods(Map<String, Object?> i) {
    final price = (i['price'] as int) / ((i['price_qty'] as int) <= 0 ? 1 : (i['price_qty'] as int));
    return {
      'code': i['code'],
      'name': i['name'],
      'cat': i['cat'] ?? '',
      'unit': i['unit'] ?? '',
      'service': i['kind'] == 'service',
      'price': double.parse(price.toStringAsFixed(4)),
    };
  }

  /// Products that URA has not accepted yet (for the "Register products" button).
  static Future<List<Map<String, Object?>>> unregistered() async {
    final db = await AppDb.get();
    final r = await db.rawQuery('''
      SELECT id AS pid, name, code, efris_cat AS cat, efris_unit AS unit, price, price_qty, kind
      FROM products WHERE active=1 AND efris_reg IS NULL ORDER BY name COLLATE NOCASE''');
    return r;
  }

  static Future<void> markRegistered(Iterable<String> codes) async {
    final list = codes.toList();
    if (list.isEmpty) return;
    final db = await AppDb.get();
    final ms = nowMs();
    final b = db.batch();
    for (final c in list) {
      b.update('products', {'efris_reg': ms}, where: 'code=?', whereArgs: [c]);
    }
    await b.commit(noResult: true);
  }

  static Future<void> saveDone(String saleId,
      {required String fdn, required String code, String? qr, String? invoiceId}) async {
    final db = await AppDb.get();
    await db.rawUpdate('''
      UPDATE sales SET efris_state=CASE WHEN status='void' THEN 'credit_todo' ELSE 'done' END, efris_fdn=?, efris_code=?, efris_qr=?, efris_id=?,
        efris_err=NULL, efris_at=?, efris_tries=efris_tries+1
      WHERE id=?''', [fdn, code, qr, invoiceId, nowMs(), saleId]);
  }

  /// [permanent] = URA answered and said no (state failed). Otherwise the sale just keeps waiting.
  static Future<void> saveProblem(String saleId, String message, {required bool permanent}) async {
    final db = await AppDb.get();
    await db.rawUpdate('''
      UPDATE sales SET efris_state=?, efris_err=?, efris_tries=efris_tries+1
      WHERE id=? AND efris_state IN ('pending','failed')''', [permanent ? 'failed' : 'pending', message, saleId]);
  }

  /// "Try again": this phone takes the sale over and sends it.
  static Future<void> retry(String saleId) async {
    final db = await AppDb.get();
    final dev = await SyncRepo.deviceId();
    await db.rawUpdate(
        "UPDATE sales SET efris_state='pending', efris_dev=?, efris_err=NULL WHERE id=? AND efris_state IN ('pending','failed')",
        [dev, saleId]);
  }

  /// Sales waiting for URA that THIS phone is responsible for (oldest first).
  static Future<List<String>> pendingHere({int limit = 20}) async {
    final db = await AppDb.get();
    final dev = await SyncRepo.deviceId();
    final r = await db.rawQuery(
        "SELECT id FROM sales WHERE efris_state='pending' AND status='done' AND (efris_dev=? OR efris_dev IS NULL) ORDER BY created_at LIMIT ?",
        [dev, limit]);
    return r.map((e) => e['id'] as String).toList();
  }

  /// Voided sales URA still has: a credit note to apply for, or waiting for approval.
  static Future<List<Map<String, Object?>>> creditQueue() async {
    final db = await AppDb.get();
    return db.rawQuery('''
      SELECT s.id, s.efris_fdn AS fdn,
        (SELECT note FROM stock_moves m WHERE m.ref_id=s.id AND m.kind='void' LIMIT 1) AS reason
      FROM sales s WHERE s.status='void' AND s.efris_state IN ('credit_todo','credit_wait')
      ORDER BY s.created_at LIMIT 20''');
  }

  static Future<void> saveCredit(String saleId, String? state, String note) async {
    final db = await AppDb.get();
    await db.rawUpdate('UPDATE sales SET efris_state=COALESCE(?, efris_state), efris_err=? WHERE id=?', [state, note, saleId]);
  }

  /// For the EFRIS screen: everything that is not finished yet, plus the count already done.
  static Future<List<Map<String, Object?>>> queue({int limit = 100}) async {
    final db = await AppDb.get();
    return db.rawQuery('''
      SELECT s.id, s.total, s.created_at, s.status, s.efris_state, s.efris_err, s.efris_tries, s.efris_fdn
      FROM sales s WHERE s.efris_state IN ('pending','failed','credit_todo','credit_wait','credit_failed')
      ORDER BY s.created_at DESC LIMIT ?''', [limit]);
  }

  static Future<int> doneCount() async {
    final db = await AppDb.get();
    return Sqflite.firstIntValue(await db.rawQuery("SELECT COUNT(*) FROM sales WHERE efris_state='done'")) ?? 0;
  }

  /// The fiscal columns of one sale (used right after sending, to build the receipt).
  static Future<Map<String, Object?>?> fiscalRow(String saleId) async {
    final db = await AppDb.get();
    final r = await db.query('sales',
        columns: ['efris_state', 'efris_fdn', 'efris_code', 'efris_qr', 'efris_err'], where: 'id=?', whereArgs: [saleId]);
    return r.isEmpty ? null : r.first;
  }
}
