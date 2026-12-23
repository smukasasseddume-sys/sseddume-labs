import 'package:sqflite/sqflite.dart';
import '../core/util.dart';
import 'db.dart';
import 'models.dart';
import 'sync_repo.dart';

class Summary {
  int sales = 0, count = 0, profit = 0, credit = 0, debtCollected = 0, expenses = 0;

  /// Total of discounts given on the period's sales (already taken off [sales]).
  int discounts = 0;

  /// How much of [sales] was sold as wholesale (the rest is retail).
  int wholesaleSales = 0;

  /// Special orders delivered in the period: their profit is already inside [profit].
  int orderProfit = 0, orderCount = 0, orderNoCost = 0;
  final Map<String, int> byMethod = {};
  final Map<String, int> debtByMethod = {};
  final Map<String, int> orderByMethod = {};
  final Map<String, int> expenseByMethod = {};
  final Map<String, int> supplierByMethod = {};

  int get suppliersPaid => supplierByMethod.values.fold<int>(0, (a, b) => a + b);
  int get ordersReceived => orderByMethod.values.fold<int>(0, (a, b) => a + b);

  /// Cash that came in (sales, debt payments, order payments) minus cash that went out
  /// (expenses and payments to suppliers).
  int get cashNet =>
      (byMethod['cash'] ?? 0) +
      (debtByMethod['cash'] ?? 0) +
      (orderByMethod['cash'] ?? 0) -
      (expenseByMethod['cash'] ?? 0) -
      (supplierByMethod['cash'] ?? 0);
}

class Repo {
  // ---------------- settings ----------------
  static Future<String?> getSetting(String k) async {
    final db = await AppDb.get();
    final r = await db.query('settings', where: 'k=?', whereArgs: [k]);
    return r.isEmpty ? null : r.first['v'] as String?;
  }

  static Future<void> setSetting(String k, String? v) async {
    final db = await AppDb.get();
    if (v == null) {
      await db.delete('settings', where: 'k=?', whereArgs: [k]);
      return;
    }
    await db.insert('settings', {'k': k, 'v': v}, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<void> auditSetting(AppUser u, String key, String value) async {
    final db = await AppDb.get();
    await audit(db, u, 'setting', '$key=$value');
  }

  static Future<void> audit(DatabaseExecutor ex, AppUser u, String action, [String? detail]) async {
    await ex.insert('audit_log', {
      'id': newId(),
      'user_id': u.id,
      'action': action,
      'detail': detail,
      'created_at': nowMs(),
    });
  }

  // ---------------- users ----------------
  static Set<Perm>? _parsePerms(Object? raw) {
    final s = raw as String?;
    if (s == null) return null;
    final names = s.split(',').where((e) => e.isNotEmpty).toSet();
    return Perm.values.where((p) => names.contains(p.name)).toSet();
  }

  static AppUser _user(Map<String, Object?> r) => AppUser(
        id: r['id'] as String,
        username: r['username'] as String,
        displayName: r['display_name'] as String,
        role: roleFrom(r['role'] as String),
        active: (r['active'] as int) == 1,
        custom: _parsePerms(r['perms']),
        cloud: (r['cloud'] as int?) == 1,
      );

  /// Owner sets exactly what one worker may do. Pass null to go back to the role's defaults.
  static Future<void> setUserPerms(AppUser target, Set<Perm>? perms, AppUser by) async {
    if (target.role == Role.owner) throw const AppError('cannot_disable_owner');
    final db = await AppDb.get();
    await db.update(
        'users', {'perms': perms?.map((p) => p.name).join(','), 'updated_at': nowMs()},
        where: 'id=?', whereArgs: [target.id]);
    await audit(db, by, 'user_perms', '${target.username}: ${perms == null ? 'role default' : perms.length}');
    DataBus.i.bump();
  }

  static Future<bool> hasOwner() async {
    final db = await AppDb.get();
    return (Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM users')) ?? 0) > 0;
  }

  static Future<AppUser> createOwner({
    required String shop,
    required String name,
    required String username,
    required String password,
    String? id,
    bool cloud = false,
  }) async {
    final db = await AppDb.get();
    final id0 = id ?? newId();
    final salt = newSalt();
    final now = nowMs();
    await db.insert('users', {
      'id': id0,
      'username': username.trim().toLowerCase(),
      'display_name': name,
      'role': Role.owner.name,
      'salt': salt,
      'pass_hash': hashPassword(password, salt),
      'active': 1,
      'cloud': cloud ? 1 : 0,
      'created_at': now,
      'updated_at': now,
    });
    await setSetting('shop_name', shop);
    return AppUser(
      id: id0,
      username: username.trim().toLowerCase(),
      displayName: name,
      role: Role.owner,
      active: true,
      cloud: cloud,
    );
  }

  static Future<AppUser?> login(String username, String password) async {
    final db = await AppDb.get();
    final r = await db.query('users',
        where: 'username=? AND active=1', whereArgs: [username.trim().toLowerCase()]);
    if (r.isEmpty) return null;
    final row = r.first;
    if (hashPassword(password, row['salt'] as String) != row['pass_hash']) return null;
    return _user(row);
  }

  static Future<AppUser?> userById(String id) async {
    final db = await AppDb.get();
    final r = await db.query('users', where: 'id=?', whereArgs: [id]);
    return r.isEmpty ? null : _user(r.first);
  }

  static Future<List<AppUser>> users() async {
    final db = await AppDb.get();
    final r = await db.query('users', orderBy: 'role, display_name COLLATE NOCASE');
    return r.map(_user).toList();
  }

  static Future<void> addUser({
    required String name,
    required String username,
    required String password,
    required Role role,
    required AppUser by,
  }) async {
    final db = await AppDb.get();
    final u = username.trim().toLowerCase();
    final exists = await db.query('users', where: 'username=?', whereArgs: [u]);
    if (exists.isNotEmpty) throw const AppError('username_taken');
    final salt = newSalt();
    final now = nowMs();
    await db.insert('users', {
      'id': newId(),
      'username': u,
      'display_name': name,
      'role': role.name,
      'salt': salt,
      'pass_hash': hashPassword(password, salt),
      'active': 1,
      'created_at': now,
      'updated_at': now,
    });
    await audit(db, by, 'user_add', '$u (${role.name})');
    DataBus.i.bump();
  }

  static Future<void> setUserActive(AppUser target, bool active, AppUser by) async {
    if (target.role == Role.owner) throw const AppError('cannot_disable_owner');
    final db = await AppDb.get();
    await db.update('users', {'active': active ? 1 : 0, 'updated_at': nowMs()},
        where: 'id=?', whereArgs: [target.id]);
    await audit(db, by, active ? 'user_enable' : 'user_disable', target.username);
    DataBus.i.bump();
  }

  static Future<void> resetPassword(AppUser target, String password, AppUser by) async {
    final db = await AppDb.get();
    final salt = newSalt();
    await db.update(
        'users', {'salt': salt, 'pass_hash': hashPassword(password, salt), 'updated_at': nowMs()},
        where: 'id=?', whereArgs: [target.id]);
    await audit(db, by, 'user_pw_reset', target.username);
  }

  static Future<void> changePassword(AppUser u, String oldPw, String newPw) async {
    final db = await AppDb.get();
    final r = await db.query('users', where: 'id=?', whereArgs: [u.id]);
    if (r.isEmpty) throw const AppError('error');
    final row = r.first;
    if (hashPassword(oldPw, row['salt'] as String) != row['pass_hash']) {
      throw const AppError('bad_old_password');
    }
    final salt = newSalt();
    await db.update(
        'users', {'salt': salt, 'pass_hash': hashPassword(newPw, salt), 'updated_at': nowMs()},
        where: 'id=?', whereArgs: [u.id]);
    await audit(db, u, 'pw_change');
  }

  static Future<List<Map<String, Object?>>> auditLog({int limit = 200}) async {
    final db = await AppDb.get();
    return db.rawQuery('''
      SELECT a.*, u.display_name AS who FROM audit_log a
      LEFT JOIN users u ON u.id = a.user_id
      ORDER BY a.created_at DESC LIMIT ?''', [limit]);
  }

  // ---------------- products ----------------
  static const String _prodSelect = '''
    SELECT p.*,
      COALESCE((SELECT SUM(qty) FROM stock_moves m WHERE m.product_id=p.id),0) AS stock,
      COALESCE((SELECT SUM(value) FROM stock_moves m WHERE m.product_id=p.id),0) AS stock_value,
      COALESCE((SELECT COUNT(*) FROM product_variants x WHERE x.product_id=p.id AND x.active=1),0) AS variant_count
    FROM products p''';

  /// [goodsOnly]: leave out services (for screens about stock, which services do not have).
  static Future<List<Product>> products({String q = '', bool goodsOnly = false}) async {
    final db = await AppDb.get();
    final text = q.trim();
    final g = goodsOnly ? " AND p.kind <> 'service'" : '';
    final rows = text.isEmpty
        ? await db.rawQuery('$_prodSelect WHERE p.active=1$g ORDER BY p.name COLLATE NOCASE')
        : await db.rawQuery(
            '$_prodSelect WHERE p.active=1$g AND (p.name LIKE ? OR p.code LIKE ? OR p.category LIKE ? '
            'OR p.id IN (SELECT product_id FROM product_variants WHERE active=1 AND (label LIKE ? OR code LIKE ?))) '
            'ORDER BY p.name COLLATE NOCASE',
            ['%$text%', '%$text%', '%$text%', '%$text%', '%$text%']);
    return rows.map(Product.fromRow).toList();
  }

  static Future<Product?> productByCode(String code) async {
    final db = await AppDb.get();
    final rows = await db.rawQuery(
        '$_prodSelect WHERE p.active=1 AND p.id IN (SELECT product_id FROM product_codes WHERE code=?)',
        [code.trim()]);
    return rows.isEmpty ? null : Product.fromRow(rows.first);
  }

  static Future<Product?> productById(String id) async {
    final db = await AppDb.get();
    final rows = await db.rawQuery('$_prodSelect WHERE p.id=?', [id]);
    return rows.isEmpty ? null : Product.fromRow(rows.first);
  }

  /// Like [productByCode], but also tells which variant (size / colour) the code belongs to.
  static Future<CodeHit?> lookupCode(String code) async {
    final db = await AppDb.get();
    final links = await db.query('product_codes', where: 'code=?', whereArgs: [code.trim()]);
    if (links.isEmpty) return null;
    final pid = links.first['product_id'] as String;
    final vid = links.first['variant_id'] as String?;
    final rows = await db.rawQuery('$_prodSelect WHERE p.active=1 AND p.id=?', [pid]);
    if (rows.isEmpty) return null;
    final p = Product.fromRow(rows.first);
    if (vid == null) return CodeHit(p, null);
    final vr = await db.rawQuery('$_varSelect WHERE v.id=? AND v.active=1', [vid]);
    if (vr.isEmpty) return null;
    return CodeHit(p, ProductVariant.fromRow(vr.first));
  }

  static Future<List<ProductUnit>> customUnits(String productId) async {
    final db = await AppDb.get();
    final r = await db.query('product_units',
        where: 'product_id=?', whereArgs: [productId], orderBy: 'base_qty');
    return r.map((e) => ProductUnit(e['name'] as String, e['base_qty'] as int)).toList();
  }

  /// Base unit (g / ml / pc) plus the shop's own units (kg, tin, heap...), smallest first.
  static Future<List<ProductUnit>> unitsFor(Product p) async {
    final custom = await customUnits(p.id);
    final all = [ProductUnit(p.baseUnit, 1), ...custom];
    all.sort((a, b) => a.baseQty.compareTo(b.baseQty));
    return all;
  }

  static Future<String> _freshCode(DatabaseExecutor ex) async {
    while (true) {
      final c = newInternalCode();
      final r = await ex.query('product_codes', where: 'code=?', whereArgs: [c]);
      if (r.isEmpty) return c;
    }
  }

  static Future<String> saveProduct({
    String? id,
    required String name,
    String? category,
    required String baseUnit,
    required int price,
    int wholesalePrice = 0,
    required int priceQty,
    required int reorder,
    required List<ProductUnit> units,
    String? factoryCode,
    String taxCat = '01',
    String? efrisCat,
    String? efrisUnit,
    String kind = 'good',
    required AppUser by,
  }) async {
    final db = await AppDb.get();
    final now = nowMs();
    final isNew = id == null;
    final cat = (efrisCat ?? '').trim();
    final unit = (efrisUnit ?? '').trim();
    final fc = (factoryCode ?? '').trim();
    final String pid = id ?? newId();
    await db.transaction((txn) async {
      if (isNew) {
        final code = await _freshCode(txn);
        await txn.insert('products', {
          'id': pid,
          'name': name,
          'category': category,
          'base_unit': baseUnit,
          'code': code,
          'price': price,
          'wholesale_price': wholesalePrice,
          'price_qty': priceQty,
          'reorder_level': kind == 'service' ? 0 : reorder,
          'active': 1,
          'kind': kind,
          'tax_cat': taxCat,
          'efris_cat': cat.isEmpty ? null : cat,
          'efris_unit': unit.isEmpty ? null : unit,
          'labeled_at': fc.isEmpty ? null : now,
          'created_at': now,
          'updated_at': now,
        });
        await txn.insert('product_codes', {'code': code, 'product_id': pid});
        if (fc.isNotEmpty) {
          // The item already carries a manufacturer barcode: scanning it finds this product too.
          final used = await txn.query('product_codes', where: 'code=?', whereArgs: [fc]);
          if (used.isNotEmpty) throw const AppError('code_in_use');
          await txn.insert('product_codes', {'code': fc, 'product_id': pid});
        }
      } else {
        final cur = (await txn.query('products',
                columns: ['base_unit', 'name', 'tax_cat', 'efris_cat', 'efris_unit', 'kind'], where: 'id=?', whereArgs: [pid]))
            .first;
        final changeUnit = cur['base_unit'] != baseUnit;
        // URA must hear about a change of name, tax category, commodity category or measure unit.
        final fiscalChange = cur['name'] != name ||
            (cur['tax_cat'] ?? '01') != taxCat ||
            (cur['efris_cat'] ?? '') != cat ||
            (cur['efris_unit'] ?? '') != unit ||
            (cur['kind'] ?? 'good') != kind;
        if (changeUnit && !await _hasNoRealHistory(txn, pid)) throw const AppError('unit_locked');
        await txn.update(
            'products',
            {
              'name': name,
              'category': category,
              if (changeUnit) 'base_unit': baseUnit,
              'price': price,
              'wholesale_price': wholesalePrice,
              'price_qty': priceQty,
              'reorder_level': kind == 'service' ? 0 : reorder,
              'kind': kind,
              'tax_cat': taxCat,
              'efris_cat': cat.isEmpty ? null : cat,
              'efris_unit': unit.isEmpty ? null : unit,
              if (fiscalChange) 'efris_reg': null,
              'updated_at': now,
            },
            where: 'id=?',
            whereArgs: [pid]);
        await txn.delete('product_units', where: 'product_id=?', whereArgs: [pid]);
      }
      for (final u in units.where((u) => u.baseQty > 1)) {
        await txn.insert('product_units',
            {'id': newId(), 'product_id': pid, 'name': u.name, 'base_qty': u.baseQty});
      }
      await audit(txn, by, isNew ? 'product_add' : 'product_edit', name);
    });
    DataBus.i.bump();
    return pid;
  }

  /// Hides the product from lists. Past sales and stock history are kept for the reports.
  static Future<void> deactivateProduct(Product p, AppUser by) async {
    final db = await AppDb.get();
    await db.update('products', {'active': 0, 'updated_at': nowMs()}, where: 'id=?', whereArgs: [p.id]);
    await audit(db, by, 'product_delete', p.name);
    DataBus.i.bump();
  }

  static Future<void> linkCode(String productId, String code, AppUser by, {String? variantId}) async {
    final db = await AppDb.get();
    final c = code.trim();
    final r = await db.query('product_codes', where: 'code=?', whereArgs: [c]);
    if (r.isNotEmpty) throw const AppError('code_in_use');
    await db.insert('product_codes', {'code': c, 'product_id': productId, 'variant_id': variantId});
    await db.rawUpdate('UPDATE products SET labeled_at=COALESCE(labeled_at, ?) WHERE id=?', [nowMs(), productId]);
    await audit(db, by, 'code_link', c);
    DataBus.i.bump();
  }

  // ---------------- variants (sizes, styles, colours) ----------------
  static const String _varSelect = """
    SELECT v.*,
      COALESCE((SELECT SUM(qty) FROM stock_moves m WHERE m.variant_id=v.id),0) AS stock,
      COALESCE((SELECT SUM(value) FROM stock_moves m WHERE m.variant_id=v.id),0) AS stock_value
    FROM product_variants v""";

  /// The product's sizes / styles / colours, in the order they were made, each with its own stock.
  static Future<List<ProductVariant>> variants(String productId) async {
    final db = await AppDb.get();
    final rows = await db.rawQuery('$_varSelect WHERE v.product_id=? AND v.active=1 ORDER BY v.rowid', [productId]);
    return rows.map(ProductVariant.fromRow).toList();
  }

  /// Stock of a product that is in no variant (it was counted before the variants were added).
  static Future<int> unassignedStock(String productId) async {
    final db = await AppDb.get();
    return Sqflite.firstIntValue(await db.rawQuery(
            'SELECT COALESCE(SUM(qty),0) FROM stock_moves WHERE product_id=? AND variant_id IS NULL', [productId])) ??
        0;
  }

  static List<String> _cleanList(List<String> l) {
    final seen = <String>{};
    final out = <String>[];
    for (final raw in l) {
      final s = raw.trim();
      if (s.isEmpty || !seen.add(s.toLowerCase())) continue;
      out.add(s);
    }
    return out;
  }

  static String _vKey(Object? size, Object? style, Object? color) =>
      [style, color, size].map((e) => '${e ?? ''}'.trim().toLowerCase()).join('|');

  static String variantKey(Object? size, Object? style, Object? color) => _vKey(size, style, color);

  /// How many of the combinations typed would be new, and how many the product already has ([have] = their keys).
  static ({int fresh, int existing}) planVariants(
      List<String> sizes, List<String> styles, List<String> colors, Set<String> have) {
    final sz = _cleanList(sizes), st = _cleanList(styles), co = _cleanList(colors);
    if (sz.isEmpty && st.isEmpty && co.isEmpty) return (fresh: 0, existing: 0);
    var fresh = 0, existing = 0;
    for (final style in (st.isEmpty ? <String>[''] : st)) {
      for (final color in (co.isEmpty ? <String>[''] : co)) {
        for (final size in (sz.isEmpty ? <String>[''] : sz)) {
          have.contains(_vKey(size, style, color)) ? existing++ : fresh++;
        }
      }
    }
    return (fresh: fresh, existing: existing);
  }

  /// Makes every combination of the sizes, styles and colours given (any of the three may be left empty).
  /// Combinations the product already has are not made again, but a price given here is set on them. Returns how many
  /// variants were made and how many existing ones got the price.
  static Future<({int added, int priced})> addVariants({
    required String productId,
    List<String> sizes = const [],
    List<String> styles = const [],
    List<String> colors = const [],
    int? price,
    int? wholesalePrice,
    required AppUser by,
  }) async {
    final sz = _cleanList(sizes), st = _cleanList(styles), co = _cleanList(colors);
    if (sz.isEmpty && st.isEmpty && co.isEmpty) return (added: 0, priced: 0);
    final db = await AppDb.get();
    final now = nowMs();
    var added = 0, priced = 0;
    String name = '';
    await db.transaction((txn) async {
      final prod = await txn.query('products', columns: ['name', 'kind'], where: 'id=?', whereArgs: [productId]);
      if (prod.isEmpty) throw const AppError('error');
      if (prod.first['kind'] == 'service') throw const AppError('service_no_stock');
      name = prod.first['name'] as String;
      final have = await txn.query('product_variants', where: 'product_id=? AND active=1', whereArgs: [productId]);
      final seen = {for (final r in have) _vKey(r['size'], r['style'], r['color'])};
      final idByKey = {for (final r in have) _vKey(r['size'], r['style'], r['color']): r['id'] as String};
      for (final style in (st.isEmpty ? <String>[''] : st)) {
        for (final color in (co.isEmpty ? <String>[''] : co)) {
          for (final size in (sz.isEmpty ? <String>[''] : sz)) {
            final key = _vKey(size, style, color);
            if (!seen.add(key)) {
              // it already exists: a price typed here is meant for it too
              if (price != null || wholesalePrice != null) {
                await txn.update(
                    'product_variants',
                    {
                      if (price != null) 'price': price,
                      if (wholesalePrice != null) 'wholesale_price': wholesalePrice,
                      'updated_at': now,
                    },
                    where: 'id=?',
                    whereArgs: [idByKey[key]]);
                priced++;
              }
              continue;
            }
            final code = await _freshCode(txn);
            final id = newId();
            await txn.insert('product_variants', {
              'id': id,
              'product_id': productId,
              'size': size.isEmpty ? null : size,
              'style': style.isEmpty ? null : style,
              'color': color.isEmpty ? null : color,
              'label': variantLabel(size, style, color),
              'code': code,
              'price': price,
              'wholesale_price': wholesalePrice,
              'active': 1,
              'created_at': now,
              'updated_at': now,
            });
            await txn.insert('product_codes', {'code': code, 'product_id': productId, 'variant_id': id});
            added++;
          }
        }
      }
      if (added > 0 || priced > 0) await audit(txn, by, 'variant_add', '$name: $added new, $priced priced');
    });
    DataBus.i.bump();
    return (added: added, priced: priced);
  }

  /// Selling prices changed while receiving stock: the product's own price / wholesale price and/or some sizes' prices.
  static Future<void> updatePricesAtStockIn(String productId,
      {int? price, int? wholesalePrice, Map<String, int> variantPrices = const {}, required AppUser by}) async {
    final db = await AppDb.get();
    await db.transaction((txn) async {
      final cur = await txn.query('products', columns: ['name'], where: 'id=?', whereArgs: [productId]);
      if (cur.isEmpty) return;
      final now = nowMs();
      if (price != null || wholesalePrice != null) {
        await txn.update(
            'products',
            {
              if (price != null) 'price': price,
              if (wholesalePrice != null) 'wholesale_price': wholesalePrice,
              'updated_at': now,
            },
            where: 'id=?',
            whereArgs: [productId]);
      }
      for (final e in variantPrices.entries) {
        await txn.update('product_variants', {'price': e.value, 'updated_at': now},
            where: 'id=? AND product_id=?', whereArgs: [e.key, productId]);
      }
      await audit(txn, by, 'price_change',
          '${cur.first['name']}: ${price ?? ''}${variantPrices.isEmpty ? '' : ' (${variantPrices.length} sizes)'}');
    });
    DataBus.i.bump();
  }

  /// Sets the price (and/or wholesale price) of every variant of a product in one go. 0 = back to the product's price.
  static Future<int> setVariantPrices(String productId, {int? price, int? wholesalePrice, required AppUser by}) async {
    if (price == null && wholesalePrice == null) return 0;
    final db = await AppDb.get();
    var n = 0;
    await db.transaction((txn) async {
      final vs = await txn.query('product_variants', columns: ['id'], where: 'product_id=? AND active=1', whereArgs: [productId]);
      for (final v in vs) {
        await txn.update(
            'product_variants',
            {
              if (price != null) 'price': price == 0 ? null : price,
              if (wholesalePrice != null) 'wholesale_price': wholesalePrice == 0 ? null : wholesalePrice,
              'updated_at': nowMs(),
            },
            where: 'id=?',
            whereArgs: [v['id']]);
        n++;
      }
      final nm = await txn.query('products', columns: ['name'], where: 'id=?', whereArgs: [productId]);
      if (n > 0) await audit(txn, by, 'variant_price', '${nm.isEmpty ? '' : nm.first['name']}: $n');
    });
    DataBus.i.bump();
    return n;
  }

  /// Changes the text and price of one variant (its stock and code stay).
  static Future<void> updateVariant({
    required String id,
    String? size,
    String? style,
    String? color,
    int? price,
    int? wholesalePrice,
    required AppUser by,
  }) async {
    final db = await AppDb.get();
    final label = variantLabel(size, style, color);
    if (label.isEmpty) throw const AppError('fill_all');
    await db.transaction((txn) async {
      final cur = await txn.query('product_variants', where: 'id=?', whereArgs: [id]);
      if (cur.isEmpty) return;
      final pid = cur.first['product_id'] as String;
      final others = await txn.query('product_variants',
          where: 'product_id=? AND active=1 AND id<>?', whereArgs: [pid, id]);
      final key = _vKey(size, style, color);
      if (others.any((r) => _vKey(r['size'], r['style'], r['color']) == key)) {
        throw const AppError('var_exists');
      }
      await txn.update(
          'product_variants',
          {
            'size': (size ?? '').trim().isEmpty ? null : size!.trim(),
            'style': (style ?? '').trim().isEmpty ? null : style!.trim(),
            'color': (color ?? '').trim().isEmpty ? null : color!.trim(),
            'label': label,
            'price': price,
            'wholesale_price': wholesalePrice,
            'updated_at': nowMs(),
          },
          where: 'id=?',
          whereArgs: [id]);
      await audit(txn, by, 'variant_edit', label);
    });
    DataBus.i.bump();
  }

  /// Hides a variant. Only allowed when none of it is in stock (its history stays for the reports).
  static Future<void> removeVariant(String id, AppUser by) async {
    final db = await AppDb.get();
    await db.transaction((txn) async {
      final cur = await txn.query('product_variants', where: 'id=?', whereArgs: [id]);
      if (cur.isEmpty) return;
      final have = Sqflite.firstIntValue(
              await txn.rawQuery('SELECT COALESCE(SUM(qty),0) FROM stock_moves WHERE variant_id=?', [id])) ??
          0;
      if (have != 0) throw const AppError('var_has_stock');
      await txn.update('product_variants', {'active': 0, 'updated_at': nowMs()}, where: 'id=?', whereArgs: [id]);
      await audit(txn, by, 'variant_delete', '${cur.first['label']}');
    });
    DataBus.i.bump();
  }

  /// Staff counted the shelf variant by variant. [actual] maps a variant id to what is really there
  /// (the key null = the stock that is in no variant yet). Only the differences are written, as adjustments.
  static Future<void> setVariantCounts({
    required Product p,
    required Map<String?, int> actual,
    String? reason,
    required AppUser by,
  }) async {
    if (p.isService) throw const AppError('service_no_stock');
    final db = await AppDb.get();
    var changed = 0;
    await db.transaction((txn) async {
      for (final e in actual.entries) {
        final vid = e.key;
        final cur = (await txn.rawQuery(
                vid == null
                    ? 'SELECT COALESCE(SUM(qty),0) AS q, COALESCE(SUM(value),0) AS v FROM stock_moves WHERE product_id=? AND variant_id IS NULL'
                    : 'SELECT COALESCE(SUM(qty),0) AS q, COALESCE(SUM(value),0) AS v FROM stock_moves WHERE variant_id=?',
                [vid ?? p.id]))
            .first;
        final have = cur['q'] as int;
        final haveValue = cur['v'] as int;
        final delta = e.value - have;
        if (delta == 0) continue;
        final value = have > 0 ? ((haveValue * delta) / have).round() : 0;
        await txn.insert('stock_moves', {
          'id': newId(),
          'product_id': p.id,
          'variant_id': vid,
          'kind': 'adjust',
          'qty': delta,
          'value': value,
          'note': reason,
          'user_id': by.id,
          'created_at': nowMs(),
        });
        changed++;
      }
      if (changed > 0) await audit(txn, by, 'stock_adjust', '${p.name}: $changed variants');
    });
    DataBus.i.bump();
  }

  // ---------------- labels ----------------
  static Future<void> markLabeled(List<String> productIds) async {
    if (productIds.isEmpty) return;
    final db = await AppDb.get();
    final marks = List.filled(productIds.length, '?').join(',');
    await db.rawUpdate(
        'UPDATE products SET labeled_at=COALESCE(labeled_at, ?) WHERE id IN ($marks)', [nowMs(), ...productIds]);
    DataBus.i.bump();
  }

  /// The queue as label entries. A variant's entry is the product made into that variant (its own code, price and
  /// name with the size / colour), so the label sheet prints it like any product.
  static Future<List<LabelEntry>> labelQueue() async {
    final db = await AppDb.get();
    final rows = await db.rawQuery("""
      SELECT p.*, q.copies AS copies, q.variant_id AS qvid,
        COALESCE((SELECT SUM(qty) FROM stock_moves m WHERE m.product_id=p.id),0) AS stock,
        COALESCE((SELECT SUM(value) FROM stock_moves m WHERE m.product_id=p.id),0) AS stock_value,
        COALESCE((SELECT COUNT(*) FROM product_variants x WHERE x.product_id=p.id AND x.active=1),0) AS variant_count
      FROM label_queue q JOIN products p ON p.id = q.product_id
      LEFT JOIN product_variants qv ON qv.id = q.variant_id
      WHERE p.active=1 ORDER BY p.name COLLATE NOCASE, qv.rowid""");
    final out = <LabelEntry>[];
    for (final r in rows) {
      final p = Product.fromRow(r);
      final copies = r['copies'] as int;
      final vid = (r['qvid'] as String?) ?? '';
      if (vid.isEmpty) {
        out.add(LabelEntry(p, copies));
        continue;
      }
      final vr = await db.rawQuery('$_varSelect WHERE v.id=? AND v.active=1', [vid]);
      if (vr.isEmpty) continue; // that variant was removed
      out.add(LabelEntry(p.withVariant(ProductVariant.fromRow(vr.first)), copies));
    }
    return out;
  }

  static Future<int> labelQueueCount() async {
    final db = await AppDb.get();
    return Sqflite.firstIntValue(await db.rawQuery(
            'SELECT COALESCE(SUM(q.copies),0) FROM label_queue q JOIN products p ON p.id=q.product_id WHERE p.active=1')) ??
        0;
  }

  /// Adds [copies] to the place of a product (or of one of its variants) in the queue (max 600 each).
  static Future<void> queueLabels(String productId, int copies, {String? variantId}) async {
    final db = await AppDb.get();
    final vid = variantId ?? '';
    final cur = Sqflite.firstIntValue(await db.rawQuery(
            'SELECT copies FROM label_queue WHERE product_id=? AND variant_id=?', [productId, vid])) ??
        0;
    final n = (cur + copies).clamp(1, 600).toInt();
    await db.insert('label_queue', {'product_id': productId, 'variant_id': vid, 'copies': n},
        conflictAlgorithm: ConflictAlgorithm.replace);
    DataBus.i.bump();
  }

  /// [copies] labels for a product; a product with sizes / colours gets [copies] of EACH of its variants instead.
  static Future<void> queueProductLabels(String productId, int copies) async {
    final vs = await variants(productId);
    if (vs.isEmpty) {
      await queueLabels(productId, copies);
    } else {
      for (final v in vs) {
        await queueLabels(productId, copies, variantId: v.id);
      }
    }
  }

  /// Label entries for printing now: the product, or each of its variants when it has any.
  static Future<List<LabelEntry>> labelEntriesFor(Product p, int copies) async {
    if (!p.hasVariants) return [LabelEntry(p, copies)];
    final vs = await variants(p.id);
    return [for (final v in vs) LabelEntry(p.withVariant(v), copies)];
  }

  static Future<void> setQueueCopies(String productId, int copies, {String? variantId}) async {
    final db = await AppDb.get();
    final vid = variantId ?? '';
    if (copies <= 0) {
      await db.delete('label_queue', where: 'product_id=? AND variant_id=?', whereArgs: [productId, vid]);
    } else {
      await db.insert('label_queue', {'product_id': productId, 'variant_id': vid, 'copies': copies.clamp(1, 600).toInt()},
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
    DataBus.i.bump();
  }

  static Future<void> clearLabelQueue() async {
    final db = await AppDb.get();
    await db.delete('label_queue');
    DataBus.i.bump();
  }

  // ---------------- stock ----------------
  /// Receives stock. For a product with sizes / colours pass [variantQtys] (variant id -> pieces received);
  /// the cost is then shared between the variants in proportion to the pieces.
  static Future<void> stockIn({
    required String productId,
    int qty = 0,
    Map<String, int>? variantQtys,
    Map<String, int>? variantCosts, // sizes with their own cost: the cost of the whole line, not of one piece
    required int totalCost,
    String? note,
    String? supplierId,
    int paidNow = 0,
    String payMethod = 'cash',
    String? payRef,
    int? expiry,
    required AppUser by,
  }) async {
    final split = <String, int>{
      for (final e in (variantQtys ?? const <String, int>{}).entries)
        if (e.value > 0) e.key: e.value,
    };
    final received = split.isEmpty ? qty : split.values.fold<int>(0, (a, b) => a + b);
    // sizes with their own cost: the total is what those costs add up to
    final own = <String, int>{
      for (final e in (variantCosts ?? const <String, int>{}).entries)
        if (split.containsKey(e.key)) e.key: e.value,
    };
    final total = own.isEmpty ? totalCost : split.keys.fold<int>(0, (a, k) => a + (own[k] ?? 0));
    if (received <= 0) throw const AppError('bad_qty');
    if (paidNow > total) throw const AppError('pay_too_much');
    final db = await AppDb.get();
    final now = nowMs();
    await db.transaction((txn) async {
      final kind = await txn.query('products', columns: ['kind'], where: 'id=?', whereArgs: [productId]);
      if (kind.isNotEmpty && kind.first['kind'] == 'service') throw const AppError('service_no_stock');
      // What we owe the supplier is written one line per stock line, so cancelling or correcting one size
      // changes the right amount.
      final lines = split.isEmpty ? <int>[total] : <int>[];
      if (split.isEmpty) {
        await txn.insert('stock_moves', {
          'id': newId(),
          'product_id': productId,
          'kind': 'in',
          'qty': qty,
          'value': total,
          'note': note,
          'expiry': expiry,
          'user_id': by.id,
          'created_at': now,
        });
      } else {
        final ok = {
          for (final r in await txn.query('product_variants',
              columns: ['id'], where: 'product_id=? AND active=1', whereArgs: [productId]))
            r['id'] as String,
        };
        if (split.keys.any((k) => !ok.contains(k))) throw const AppError('bad_qty');
        var left = total;
        var n = 0;
        for (final e in split.entries) {
          n++;
          // each variant takes its share of the cost; the last one takes what is left, so nothing is lost
          final share = own.isNotEmpty ? (own[e.key] ?? 0) : (n == split.length ? left : (total * e.value) ~/ received);
          left -= share;
          lines.add(share);
          await txn.insert('stock_moves', {
            'id': newId(),
            'product_id': productId,
            'variant_id': e.key,
            'kind': 'in',
            'qty': e.value,
            'value': share,
            'note': note,
            'expiry': expiry,
            'user_id': by.id,
            'created_at': now,
          });
        }
      }
      if (supplierId != null && total > 0) {
        // The purchase adds to what we owe; whatever we pay today reduces it again.
        for (final a in lines) {
          if (a <= 0) continue;
          await txn.insert('supplier_ledger', {
            'id': newId(),
            'supplier_id': supplierId,
            'amount': a,
            'kind': 'purchase',
            'note': note,
            'user_id': by.id,
            'created_at': now,
          });
        }
        if (paidNow > 0) {
          await txn.insert('supplier_ledger', {
            'id': newId(),
            'supplier_id': supplierId,
            'amount': -paidNow,
            'kind': 'payment',
            'note': note,
            'user_id': by.id,
            'created_at': now,
          });
          await txn.insert('supplier_payments', {
            'id': newId(),
            'supplier_id': supplierId,
            'method': payMethod,
            'amount': paidNow,
            'ref': payRef,
            'user_id': by.id,
            'created_at': now,
          });
        }
      }
    });
    DataBus.i.bump();
  }

  /// Staff counted the shelf: record the difference as an adjustment (loss or gain).
  static Future<void> setStockCount({
    required Product p,
    required int actual,
    String? reason,
    required AppUser by,
  }) async {
    if (p.isService) throw const AppError('service_no_stock');
    final db = await AppDb.get();
    await db.transaction((txn) async {
      // Work from the ledger as it is NOW: a sale made while the shelf was being counted must not be lost.
      final cur = (await txn.rawQuery(
              'SELECT COALESCE(SUM(qty),0) AS q, COALESCE(SUM(value),0) AS v FROM stock_moves WHERE product_id=?',
              [p.id]))
          .first;
      final have = cur['q'] as int;
      final haveValue = cur['v'] as int;
      final delta = actual - have;
      if (delta == 0) return;
      final value = have > 0 ? ((haveValue * delta) / have).round() : 0;
      await txn.insert('stock_moves', {
        'id': newId(),
        'product_id': p.id,
        'kind': 'adjust',
        'qty': delta,
        'value': value,
        'note': reason,
        'user_id': by.id,
        'created_at': nowMs(),
      });
      await audit(txn, by, 'stock_adjust', '${p.name}: $delta');
    });
    DataBus.i.bump();
  }


  // ---------------- correcting a wrong stock entry ----------------
  /// A stock-in row counts as "replaced" once an 'in_void' row points at it.
  static const _notReplaced =
      "NOT EXISTS (SELECT 1 FROM stock_moves v WHERE v.kind='in_void' AND v.ref_id = %T%.id)";

  /// Ids of the stock-in entries of a product that were cancelled or replaced by a correction.
  static Future<Set<String>> replacedEntryIds(String productId) async {
    final db = await AppDb.get();
    final r = await db.rawQuery(
        "SELECT ref_id FROM stock_moves WHERE product_id=? AND kind='in_void' AND ref_id IS NOT NULL", [productId]);
    return {for (final x in r) x['ref_id'] as String};
  }

  /// True when the product has no movements except stock entries that were cancelled or replaced.
  static Future<bool> _hasNoRealHistory(DatabaseExecutor ex, String pid) async {
    final r = await ex.rawQuery(
        "SELECT COUNT(*) AS c FROM stock_moves m WHERE m.product_id=? AND NOT (m.kind='in_void' OR "
        "(m.kind='in' AND ${_notReplaced.replaceAll('%T%', 'm').replaceFirst('NOT EXISTS', 'EXISTS')}))",
        [pid]);
    return (r.first['c'] as int) == 0;
  }

  static Future<bool> canChangeBaseUnit(String productId) async {
    final db = await AppDb.get();
    return _hasNoRealHistory(db, productId);
  }

  /// Cancels a wrong stock entry (or, with [newQty], replaces it by a corrected one).
  /// History is never erased: the opposite movement is added next to the original line, and what we
  /// owe the supplier changes by the difference in cost. Payments already made are left alone.
  static Future<void> changeStockIn({
    required String moveId,
    int? newQty,
    int? newCost,
    String? note,
    int? expiry,
    required AppUser by,
  }) async {
    final db = await AppDb.get();
    final now = nowMs();
    await db.transaction((txn) async {
      final rows = await txn.query('stock_moves', where: 'id=?', whereArgs: [moveId]);
      if (rows.isEmpty) throw const AppError('bad_qty');
      final m = rows.first;
      if (m['kind'] != 'in') throw const AppError('bad_qty');
      final done = await txn.query('stock_moves', where: "kind='in_void' AND ref_id=?", whereArgs: [moveId]);
      if (done.isNotEmpty) throw const AppError('entry_already_changed');
      final pid = m['product_id'] as String;
      final vid = m['variant_id'] as String?;
      final oldQty = m['qty'] as int;
      final oldCost = m['value'] as int;
      final nq = newQty;
      final replacing = nq != null;
      if (nq != null && nq <= 0) throw const AppError('bad_qty');

      // The goods must still be there: you cannot cancel stock that was already sold.
      final cur = (await txn.rawQuery(
              vid == null
                  ? 'SELECT COALESCE(SUM(qty),0) AS q FROM stock_moves WHERE product_id=?'
                  : 'SELECT COALESCE(SUM(qty),0) AS q FROM stock_moves WHERE variant_id=?',
              [vid ?? pid]))
          .first['q'] as int;
      if (cur - oldQty + (nq ?? 0) < 0) throw const AppError('cannot_cancel_sold');

      await txn.insert('stock_moves', {
        'id': newId(),
        'product_id': pid,
        'variant_id': vid,
        'kind': 'in_void',
        'qty': -oldQty,
        'value': -oldCost,
        'ref_id': moveId,
        'note': replacing ? 'corrected' : (note ?? 'cancelled'),
        'user_id': by.id,
        'created_at': now,
      });

      final at = m['created_at'] as int;
      final cost = replacing ? (newCost ?? oldCost) : 0;
      if (nq != null) {
        // The corrected entry keeps the date of the original one.
        await txn.insert('stock_moves', {
          'id': newId(),
          'product_id': pid,
          'variant_id': vid,
          'kind': 'in',
          'qty': nq,
          'value': cost,
          'note': note ?? m['note'],
          'expiry': expiry,
          'user_id': by.id,
          'created_at': at,
        });
      }

      // What we owe the supplier: undo the old purchase line, and add the corrected one.
      if (oldCost > 0 && (!replacing || cost != oldCost)) {
        var led = await txn.query('supplier_ledger',
            where: "kind='purchase' AND created_at=? AND amount=?", whereArgs: [at, oldCost], limit: 1);
        if (led.isEmpty) {
          // purchases saved before each size had its own debt line: take this line's cost off the whole-purchase line
          led = await txn.query('supplier_ledger',
              where: "kind='purchase' AND created_at=? AND amount>?",
              whereArgs: [at, oldCost],
              orderBy: 'amount',
              limit: 1);
        }
        if (led.isNotEmpty) {
          final sup = led.first['supplier_id'] as String;
          await txn.insert('supplier_ledger', {
            'id': newId(),
            'supplier_id': sup,
            'amount': -oldCost,
            'kind': 'purchase',
            'note': replacing ? 'correction' : 'cancelled',
            'user_id': by.id,
            'created_at': at,
          });
          if (replacing && cost > 0) {
            await txn.insert('supplier_ledger', {
              'id': newId(),
              'supplier_id': sup,
              'amount': cost,
              'kind': 'purchase',
              'note': 'correction',
              'user_id': by.id,
              'created_at': at,
            });
          }
        }
      }
      final p = (await txn.query('products', columns: ['name'], where: 'id=?', whereArgs: [pid])).first['name'];
      await audit(txn, by, replacing ? 'stock_in_correct' : 'stock_in_cancel', '$p: $oldQty -> ${nq ?? 0}');
    });
    DataBus.i.bump();
  }

  /// Weighted-average cost of [qty] units, taken from the stock ledger. A variant uses its own average;
  /// a variant that has no cost of its own yet takes the product's average.
  static Future<int> _costFor(DatabaseExecutor ex, String pid, int qty, [String? vid]) async {
    if (vid != null) {
      final own = await _avgCost(ex, 'variant_id', vid, qty);
      if (own > 0) return own;
    }
    return _avgCost(ex, 'product_id', pid, qty);
  }

  /// [column] is 'product_id' or 'variant_id' (fixed names written in this file, never user input).
  static Future<int> _avgCost(DatabaseExecutor ex, String column, String key, int qty) async {
    final r = (await ex.rawQuery(
            'SELECT COALESCE(SUM(qty),0) AS q, COALESCE(SUM(value),0) AS v FROM stock_moves WHERE $column=?',
            [key]))
        .first;
    final q = r['q'] as int;
    final v = r['v'] as int;
    if (q > 0 && v > 0) return (v * qty + q ~/ 2) ~/ q;
    final last = await ex.rawQuery(
        "SELECT qty, value FROM stock_moves WHERE $column=? AND kind='in' AND ${_notReplaced.replaceAll('%T%', 'stock_moves')} ORDER BY created_at DESC LIMIT 1",
        [key]);
    if (last.isNotEmpty) {
      final lq = last.first['qty'] as int;
      final lv = last.first['value'] as int;
      if (lq > 0) return (lv * qty + lq ~/ 2) ~/ lq;
    }
    return 0;
  }

  // ---------------- sales ----------------
  static Future<String> createSale({
    required List<SaleLine> lines,
    required List<PaymentInput> payments,
    String? customerId,
    int? dueAt,
    String? discountNote,
    String saleType = 'retail', // 'retail' or 'wholesale'
    required AppUser user,
  }) async {
    final db = await AppDb.get();
    final block = (await getSetting('block_oversell')) == '1';
    final efrisOn = (await getSetting('efris_on')) == '1';
    final device = efrisOn ? await SyncRepo.deviceId() : null;
    final total = lines.fold<int>(0, (s, l) => s + l.total);
    final paid = payments.fold<int>(0, (s, p) => s + p.amount);
    if (paid > total) throw const AppError('pay_too_much');
    final credit = total - paid;
    if (credit > 0 && customerId == null) throw const AppError('need_customer');

    final saleId = await db.transaction<String>((txn) async {
      // A product with sizes / colours is sold one variant at a time.
      for (final l in lines) {
        if (l.product.isService || l.product.variantId != null) continue;
        final vc = Sqflite.firstIntValue(await txn.rawQuery(
                'SELECT COUNT(*) FROM product_variants WHERE product_id=? AND active=1', [l.product.id])) ??
            0;
        if (vc > 0) throw const AppError('var_pick');
      }
      if (block) {
        final need = <String, int>{}; // product id, or variant id when a variant is sold
        for (final l in lines) {
          if (l.product.isService) continue; // services have no stock
          final k = l.product.variantId ?? l.product.id;
          need[k] = (need[k] ?? 0) + l.qty;
        }
        for (final e in need.entries) {
          final isVariant = lines.any((l) => l.product.variantId == e.key);
          final have = Sqflite.firstIntValue(await txn.rawQuery(
                  'SELECT COALESCE(SUM(qty),0) FROM stock_moves WHERE ${isVariant ? 'variant_id' : 'product_id'}=?',
                  [e.key])) ??
              0;
          if (e.value > have) throw const AppError('insufficient_stock');
        }
      }
      if (credit > 0) {
        final cust = (await txn.query('customers', where: 'id=?', whereArgs: [customerId])).first;
        final limit = cust['credit_limit'] as int;
        final bal = Sqflite.firstIntValue(await txn.rawQuery(
                'SELECT COALESCE(SUM(amount),0) FROM credit_ledger WHERE customer_id=?',
                [customerId])) ??
            0;
        if (limit > 0 && bal + credit > limit && !user.has(Perm.creditOverride)) {
          throw const AppError('credit_limit');
        }
      }
      final id = newId();
      final now = nowMs();
      await txn.insert('sales', {
        'id': id,
        'user_id': user.id,
        'customer_id': customerId,
        'total': total,
        'status': 'done',
        'sale_type': saleType == 'wholesale' ? 'wholesale' : 'retail',
        'created_at': now,
        // With EFRIS on, every sale is owed to URA. This phone sends it (see Efris.submit).
        if (efrisOn) 'efris_state': 'pending',
        if (efrisOn) 'efris_dev': device,
      });
      var discountSum = 0;
      for (final l in lines) {
        final service = l.product.isService;
        final cost = service ? 0 : await _costFor(txn, l.product.id, l.qty, l.product.variantId);
        discountSum += l.discount;
        await txn.insert('sale_items', {
          'id': newId(),
          'sale_id': id,
          'product_id': l.product.id,
          'variant_id': l.product.variantId,
          'qty': l.qty,
          'line_total': l.total,
          'list_total': l.listTotal,
          'cost': cost,
        });
        if (service) continue; // a service leaves nothing to count
        await txn.insert('stock_moves', {
          'id': newId(),
          'product_id': l.product.id,
          'variant_id': l.product.variantId,
          'kind': 'sale',
          'qty': -l.qty,
          'value': -cost,
          'ref_id': id,
          'user_id': user.id,
          'created_at': now,
        });
      }
      for (final p in payments.where((p) => p.amount > 0)) {
        await txn.insert('payments', {
          'id': newId(),
          'sale_id': id,
          'customer_id': customerId,
          'method': p.method,
          'amount': p.amount,
          'ref': p.ref,
          'user_id': user.id,
          'created_at': now,
        });
      }
      if (credit > 0) {
        await txn.insert('credit_ledger', {
          'id': newId(),
          'customer_id': customerId,
          'sale_id': id,
          'amount': credit,
          'due_at': dueAt,
          'user_id': user.id,
          'created_at': now,
        });
      }
      // Every discount is written to the activity log, with who gave it and why.
      if (discountSum > 0) {
        final why = (discountNote ?? '').trim();
        await audit(txn, user, 'discount', '$id: UGX $discountSum of ${total + discountSum}${why.isEmpty ? '' : ' ($why)'}');
      }
      return id;
    });
    DataBus.i.bump();
    return saleId;
  }

  static Future<void> voidSale(String saleId, String reason, AppUser by) async {
    final db = await AppDb.get();
    await db.transaction((txn) async {
      final s = (await txn.query('sales', where: 'id=?', whereArgs: [saleId])).first;
      if (s['status'] != 'done') return;
      // A sale URA already has needs a credit note (done on URA's side); one it never received just stops waiting.
      final fiscal = s['efris_state'] as String?;
      await txn.update(
          'sales',
          {
            'status': 'void',
            if (fiscal == 'done') 'efris_state': 'credit_todo',
            if (fiscal == 'pending' || fiscal == 'failed') 'efris_state': null,
          },
          where: 'id=?',
          whereArgs: [saleId]);
      final moves =
          await txn.query('stock_moves', where: "ref_id=? AND kind='sale'", whereArgs: [saleId]);
      for (final m in moves) {
        await txn.insert('stock_moves', {
          'id': newId(),
          'product_id': m['product_id'],
          'variant_id': m['variant_id'],
          'kind': 'void',
          'qty': -(m['qty'] as int),
          'value': -(m['value'] as int),
          'ref_id': saleId,
          'note': reason,
          'user_id': by.id,
          'created_at': nowMs(),
        });
      }
      final cl = await txn.query('credit_ledger', where: 'sale_id=?', whereArgs: [saleId]);
      for (final c in cl) {
        await txn.insert('credit_ledger', {
          'id': newId(),
          'customer_id': c['customer_id'],
          'sale_id': saleId,
          'amount': -(c['amount'] as int),
          'note': 'void',
          'user_id': by.id,
          'created_at': nowMs(),
        });
      }
      await audit(txn, by, 'sale_void', '$saleId: $reason');
    });
    DataBus.i.bump();
  }

  static Future<Map<String, List<Map<String, Object?>>>> saleDetail(String saleId) async {
    final db = await AppDb.get();
    final items = await db.rawQuery('''
      SELECT p.name || CASE WHEN v.label IS NULL THEN '' ELSE ' (' || v.label || ')' END AS name,
        p.base_unit AS base_unit, p.tax_cat AS tax_cat, i.qty AS qty, i.line_total AS total,
        COALESCE(i.list_total, i.line_total) AS list_total
      FROM sale_items i JOIN products p ON p.id = i.product_id
      LEFT JOIN product_variants v ON v.id = i.variant_id WHERE i.sale_id=?''', [saleId]);
    final pays = await db.query('payments', where: 'sale_id=?', whereArgs: [saleId]);
    return {'items': items, 'pays': pays};
  }

  static Future<List<Map<String, Object?>>> stockMoves(String productId, {int limit = 100}) async {
    final db = await AppDb.get();
    return db.rawQuery('''
      SELECT m.*, u.display_name AS who, v.label AS variant_label FROM stock_moves m
      LEFT JOIN users u ON u.id = m.user_id
      LEFT JOIN product_variants v ON v.id = m.variant_id
      WHERE m.product_id=? ORDER BY m.created_at DESC LIMIT ?''', [productId, limit]);
  }

  /// One sale with the cashier's and customer's names (same shape as a row of [recentSales]).
  static Future<Map<String, Object?>> saleRow(String id) async {
    final db = await AppDb.get();
    final r = await db.rawQuery('''
      SELECT s.*, u.display_name AS cashier, c.name AS customer
      FROM sales s
      LEFT JOIN users u ON u.id = s.user_id
      LEFT JOIN customers c ON c.id = s.customer_id
      WHERE s.id = ?''', [id]);
    return r.first;
  }

  static Future<List<Map<String, Object?>>> recentSales(int limit) async {
    final db = await AppDb.get();
    return db.rawQuery('''
      SELECT s.*, u.display_name AS cashier, c.name AS customer
      FROM sales s
      LEFT JOIN users u ON u.id = s.user_id
      LEFT JOIN customers c ON c.id = s.customer_id
      ORDER BY s.created_at DESC LIMIT ?''', [limit]);
  }

  // ---------------- customers ----------------
  static Future<List<Customer>> customers() async {
    final db = await AppDb.get();
    final r = await db.rawQuery('''
      SELECT c.*, COALESCE((SELECT SUM(amount) FROM credit_ledger l WHERE l.customer_id=c.id),0) AS balance
      FROM customers c WHERE c.active=1
      ORDER BY balance DESC, c.name COLLATE NOCASE''');
    return r.map(Customer.fromRow).toList();
  }

  static Future<Customer> addCustomer(String name, String? phone, int limit, AppUser by) async {
    final db = await AppDb.get();
    final id = newId();
    await db.insert('customers', {
      'id': id,
      'name': name,
      'phone': phone,
      'credit_limit': limit,
      'active': 1,
      'created_at': nowMs(),
    });
    await audit(db, by, 'customer_add', name);
    DataBus.i.bump();
    return Customer(id: id, name: name, phone: phone, creditLimit: limit, balance: 0);
  }

  static Future<Customer> updateCustomer(
      Customer c, String name, String? phone, int limit, AppUser by) async {
    final db = await AppDb.get();
    await db.update('customers', {'name': name, 'phone': phone, 'credit_limit': limit},
        where: 'id=?', whereArgs: [c.id]);
    await audit(db, by, 'customer_edit', name);
    DataBus.i.bump();
    return Customer(id: c.id, name: name, phone: phone, creditLimit: limit, balance: c.balance);
  }

  static Future<List<Map<String, Object?>>> ledger(String customerId) async {
    final db = await AppDb.get();
    return db.query('credit_ledger',
        where: 'customer_id=?', whereArgs: [customerId], orderBy: 'created_at DESC');
  }

  static Future<void> receiveDebtPayment({
    required String customerId,
    required int amount,
    required String method,
    String? ref,
    required AppUser by,
  }) async {
    if (amount <= 0) throw const AppError('bad_qty');
    final db = await AppDb.get();
    await db.transaction((txn) async {
      final bal = Sqflite.firstIntValue(await txn.rawQuery(
              'SELECT COALESCE(SUM(amount),0) FROM credit_ledger WHERE customer_id=?', [customerId])) ??
          0;
      if (amount > bal) throw const AppError('pay_too_much');
      final now = nowMs();
      await txn.insert('payments', {
        'id': newId(),
        'sale_id': null,
        'customer_id': customerId,
        'method': method,
        'amount': amount,
        'ref': ref,
        'user_id': by.id,
        'created_at': now,
      });
      await txn.insert('credit_ledger', {
        'id': newId(),
        'customer_id': customerId,
        'sale_id': null,
        'amount': -amount,
        'note': 'payment',
        'user_id': by.id,
        'created_at': now,
      });
    });
    DataBus.i.bump();
  }

  // ---------------- reports ----------------
  static Future<Summary> summary(int from, int to) async {
    final db = await AppDb.get();
    final out = Summary();
    final a = (await db.rawQuery(
            "SELECT COALESCE(SUM(total),0) AS t, COUNT(*) AS c FROM sales WHERE status='done' AND created_at>=? AND created_at<?",
            [from, to]))
        .first;
    out.sales = a['t'] as int;
    out.count = a['c'] as int;
    out.wholesaleSales = (await db.rawQuery(
                "SELECT COALESCE(SUM(total),0) AS t FROM sales WHERE status='done' AND sale_type='wholesale' AND created_at>=? AND created_at<?",
                [from, to]))
            .first['t'] as int;
    final pr = (await db.rawQuery(
            "SELECT COALESCE(SUM(i.line_total - i.cost),0) AS p FROM sale_items i JOIN sales s ON s.id=i.sale_id WHERE s.status='done' AND s.created_at>=? AND s.created_at<?",
            [from, to]))
        .first;
    out.profit = pr['p'] as int;
    final dc = (await db.rawQuery(
            "SELECT COALESCE(SUM(COALESCE(i.list_total, i.line_total) - i.line_total),0) AS d FROM sale_items i JOIN sales s ON s.id=i.sale_id WHERE s.status='done' AND s.created_at>=? AND s.created_at<?",
            [from, to]))
        .first;
    out.discounts = dc['d'] as int;
    final ord = (await db.rawQuery(
            "SELECT COALESCE(SUM(price - cost),0) AS p, COUNT(*) AS c, "
            "COALESCE(SUM(CASE WHEN cost=0 THEN 1 ELSE 0 END),0) AS z FROM special_orders "
            "WHERE status='delivered' AND COALESCE(delivered_at, updated_at)>=? AND COALESCE(delivered_at, updated_at)<?",
            [from, to]))
        .first;
    out.orderProfit = ord['p'] as int;
    out.orderCount = ord['c'] as int;
    out.orderNoCost = ord['z'] as int;
    out.profit += out.orderProfit;
    final pm = await db.rawQuery(
        "SELECT m.method AS method, COALESCE(SUM(m.amount),0) AS amt FROM payments m JOIN sales s ON s.id=m.sale_id WHERE s.status='done' AND s.created_at>=? AND s.created_at<? GROUP BY m.method",
        [from, to]);
    for (final r in pm) {
      out.byMethod[r['method'] as String] = r['amt'] as int;
    }
    out.credit = out.sales - out.byMethod.values.fold<int>(0, (x, y) => x + y);
    final dp = await db.rawQuery(
        'SELECT method, COALESCE(SUM(amount),0) AS amt FROM payments WHERE sale_id IS NULL AND created_at>=? AND created_at<? GROUP BY method',
        [from, to]);
    for (final r in dp) {
      out.debtByMethod[r['method'] as String] = r['amt'] as int;
    }
    out.debtCollected = out.debtByMethod.values.fold<int>(0, (x, y) => x + y);
    final op = await db.rawQuery(
        'SELECT method, COALESCE(SUM(amount),0) AS amt FROM order_payments WHERE created_at>=? AND created_at<? GROUP BY method',
        [from, to]);
    for (final r in op) {
      out.orderByMethod[r['method'] as String] = r['amt'] as int;
    }
    final ep = await db.rawQuery(
        'SELECT method, COALESCE(SUM(amount),0) AS amt FROM expenses WHERE created_at>=? AND created_at<? GROUP BY method',
        [from, to]);
    for (final r in ep) {
      out.expenseByMethod[r['method'] as String] = r['amt'] as int;
    }
    out.expenses = out.expenseByMethod.values.fold<int>(0, (x, y) => x + y);
    final sp = await db.rawQuery(
        'SELECT method, COALESCE(SUM(amount),0) AS amt FROM supplier_payments WHERE created_at>=? AND created_at<? GROUP BY method',
        [from, to]);
    for (final r in sp) {
      out.supplierByMethod[r['method'] as String] = r['amt'] as int;
    }
    return out;
  }

  static Future<List<Map<String, Object?>>> topProducts(int from, int to, {int limit = 5}) async {
    final db = await AppDb.get();
    return db.rawQuery('''
      SELECT p.name AS name, p.base_unit AS base_unit, SUM(i.qty) AS qty, SUM(i.line_total) AS revenue
      FROM sale_items i
      JOIN sales s ON s.id=i.sale_id
      JOIN products p ON p.id=i.product_id
      WHERE s.status='done' AND s.created_at>=? AND s.created_at<?
      GROUP BY p.id ORDER BY revenue DESC LIMIT ?''', [from, to, limit]);
  }

  /// Profit for every product sold from stock, plus every special order item (grouped by its description).
  /// Special orders count on the day they were delivered.
  static Future<List<Map<String, Object?>>> profitByProduct(int from, int to) async {
    final db = await AppDb.get();
    final stock = await db.rawQuery('''
      SELECT p.name AS name, p.base_unit AS base_unit, SUM(i.qty) AS qty,
             SUM(i.line_total) AS revenue, SUM(i.cost) AS cost
      FROM sale_items i
      JOIN sales s ON s.id=i.sale_id
      JOIN products p ON p.id=i.product_id
      WHERE s.status='done' AND s.created_at>=? AND s.created_at<?
      GROUP BY p.id''', [from, to]);
    final orders = await db.rawQuery('''
      SELECT MIN(description) AS name, COUNT(*) AS qty, SUM(price) AS revenue, SUM(cost) AS cost,
             SUM(CASE WHEN cost=0 THEN 1 ELSE 0 END) AS nocost
      FROM special_orders
      WHERE status='delivered' AND COALESCE(delivered_at, updated_at)>=? AND COALESCE(delivered_at, updated_at)<?
      GROUP BY LOWER(TRIM(description))''', [from, to]);
    return [
      for (final r in stock) {...r, 'special': 0, 'nocost': 0},
      for (final r in orders) {...r, 'base_unit': 'pc', 'special': 1},
    ];
  }

  static Future<int> totalOwed() async {
    final db = await AppDb.get();
    return Sqflite.firstIntValue(
            await db.rawQuery('SELECT COALESCE(SUM(amount),0) FROM credit_ledger')) ??
        0;
  }

  // ---------------- special orders ----------------
  static Future<List<SpecialOrder>> orders() async {
    final db = await AppDb.get();
    final r = await db.rawQuery('''
      SELECT o.*, COALESCE((SELECT SUM(amount) FROM order_payments p WHERE p.order_id=o.id),0) AS paid
      FROM special_orders o ORDER BY o.created_at DESC''');
    return r.map(SpecialOrder.fromRow).toList();
  }

  static Future<String> addOrder({
    required String customerName,
    String? phone,
    required String description,
    required int price,
    int deposit = 0,
    String depositMethod = 'cash',
    String? ref,
    int? dueAt,
    int cost = 0,
    required AppUser by,
  }) async {
    if (price > 0 && deposit > price) throw const AppError('pay_too_much');
    final db = await AppDb.get();
    final id = newId();
    final now = nowMs();
    await db.transaction((txn) async {
      await txn.insert('special_orders', {
        'id': id,
        'customer_name': customerName,
        'phone': phone,
        'description': description,
        'price': price,
        'cost': cost,
        'due_at': dueAt,
        'status': 'requested',
        'user_id': by.id,
        'created_at': now,
        'updated_at': now,
      });
      if (deposit > 0) {
        await txn.insert('order_payments', {
          'id': newId(),
          'order_id': id,
          'method': depositMethod,
          'amount': deposit,
          'ref': ref,
          'user_id': by.id,
          'created_at': now,
        });
      }
      await audit(txn, by, 'order_add', customerName);
    });
    DataBus.i.bump();
    return id;
  }

  static Future<List<Map<String, Object?>>> orderPayments(String orderId) async {
    final db = await AppDb.get();
    return db.query('order_payments',
        where: 'order_id=?', whereArgs: [orderId], orderBy: 'created_at DESC');
  }

  static Future<void> addOrderPayment({
    required String orderId,
    required int amount,
    required String method,
    String? ref,
    required AppUser by,
  }) async {
    if (amount <= 0) throw const AppError('bad_qty');
    final db = await AppDb.get();
    await db.transaction((txn) async {
      final o = (await txn.query('special_orders', where: 'id=?', whereArgs: [orderId])).first;
      final price = o['price'] as int;
      final paid = Sqflite.firstIntValue(await txn.rawQuery(
              'SELECT COALESCE(SUM(amount),0) FROM order_payments WHERE order_id=?', [orderId])) ??
          0;
      if (price > 0 && amount > price - paid) throw const AppError('pay_too_much');
      await txn.insert('order_payments', {
        'id': newId(),
        'order_id': orderId,
        'method': method,
        'amount': amount,
        'ref': ref,
        'user_id': by.id,
        'created_at': nowMs(),
      });
    });
    DataBus.i.bump();
  }

  static Future<void> setOrderStatus(String orderId, String status, AppUser by) async {
    final db = await AppDb.get();
    final now = nowMs();
    await db.update(
        'special_orders',
        {
          'status': status,
          'updated_at': now,
          if (status == 'delivered') 'delivered_at': now,
        },
        where: 'id=?',
        whereArgs: [orderId]);
    await audit(db, by, 'order_$status', orderId);
    DataBus.i.bump();
  }

  /// What the item cost you (needed to know the profit on a special order).
  static Future<void> setOrderCost(String orderId, int cost, AppUser by) async {
    if (cost < 0) throw const AppError('bad_qty');
    final db = await AppDb.get();
    await db.update('special_orders', {'cost': cost, 'updated_at': nowMs()}, where: 'id=?', whereArgs: [orderId]);
    await audit(db, by, 'order_cost', '$orderId: $cost');
    DataBus.i.bump();
  }

  // ---------------- expenses ----------------
  static Future<void> addExpense({
    required String category,
    required int amount,
    required String method,
    String? note,
    required AppUser by,
  }) async {
    if (amount <= 0) throw const AppError('bad_qty');
    final db = await AppDb.get();
    await db.insert('expenses', {
      'id': newId(),
      'category': category,
      'amount': amount,
      'method': method,
      'note': note,
      'user_id': by.id,
      'created_at': nowMs(),
    });
    DataBus.i.bump();
  }

  static Future<List<Map<String, Object?>>> expenses({int limit = 300}) async {
    final db = await AppDb.get();
    return db.rawQuery('''
      SELECT e.*, u.display_name AS who FROM expenses e
      LEFT JOIN users u ON u.id = e.user_id
      ORDER BY e.created_at DESC LIMIT ?''', [limit]);
  }

  static Future<void> deleteExpense(String id, String label, AppUser by) async {
    final db = await AppDb.get();
    await db.delete('expenses', where: 'id=?', whereArgs: [id]);
    await audit(db, by, 'expense_delete', label);
    DataBus.i.bump();
  }

  // ---------------- suppliers ----------------
  static Future<List<Supplier>> suppliers() async {
    final db = await AppDb.get();
    final r = await db.rawQuery('''
      SELECT s.*, COALESCE((SELECT SUM(amount) FROM supplier_ledger l WHERE l.supplier_id=s.id),0) AS balance
      FROM suppliers s WHERE s.active=1
      ORDER BY balance DESC, s.name COLLATE NOCASE''');
    return r.map(Supplier.fromRow).toList();
  }

  static Future<Supplier> addSupplier(String name, String? phone, AppUser by) async {
    final db = await AppDb.get();
    final id = newId();
    await db.insert('suppliers', {
      'id': id,
      'name': name,
      'phone': phone,
      'active': 1,
      'created_at': nowMs(),
    });
    await audit(db, by, 'supplier_add', name);
    DataBus.i.bump();
    return Supplier(id: id, name: name, phone: phone, balance: 0);
  }

  static Future<List<Map<String, Object?>>> supplierLedger(String supplierId) async {
    final db = await AppDb.get();
    return db.query('supplier_ledger',
        where: 'supplier_id=?', whereArgs: [supplierId], orderBy: 'created_at DESC');
  }

  static Future<void> paySupplier({
    required String supplierId,
    required int amount,
    required String method,
    String? ref,
    required AppUser by,
  }) async {
    if (amount <= 0) throw const AppError('bad_qty');
    final db = await AppDb.get();
    await db.transaction((txn) async {
      final bal = Sqflite.firstIntValue(await txn.rawQuery(
              'SELECT COALESCE(SUM(amount),0) FROM supplier_ledger WHERE supplier_id=?', [supplierId])) ??
          0;
      if (amount > bal) throw const AppError('pay_too_much');
      final now = nowMs();
      await txn.insert('supplier_payments', {
        'id': newId(),
        'supplier_id': supplierId,
        'method': method,
        'amount': amount,
        'ref': ref,
        'user_id': by.id,
        'created_at': now,
      });
      await txn.insert('supplier_ledger', {
        'id': newId(),
        'supplier_id': supplierId,
        'amount': -amount,
        'kind': 'payment',
        'user_id': by.id,
        'created_at': now,
      });
    });
    DataBus.i.bump();
  }

  static Future<int> totalSupplierOwed() async {
    final db = await AppDb.get();
    return Sqflite.firstIntValue(
            await db.rawQuery('SELECT COALESCE(SUM(amount),0) FROM supplier_ledger')) ??
        0;
  }

  // ---------------- overdue credit ----------------
  /// customer id -> credit that is past its due date and still unpaid.
  /// Payments are applied to the oldest credit first (an approximation that is right in nearly every case).
  static Future<Map<String, int>> overdue() async {
    final db = await AppDb.get();
    final rows = await db.rawQuery(
        'SELECT customer_id, amount, due_at FROM credit_ledger ORDER BY customer_id, created_at, id');
    final credits = <String, List<List<int>>>{};
    final paid = <String, int>{};
    for (final r in rows) {
      final c = r['customer_id'] as String;
      final a = r['amount'] as int;
      if (a > 0) {
        (credits[c] ??= []).add([a, (r['due_at'] as int?) ?? 0]);
      } else {
        paid[c] = (paid[c] ?? 0) - a;
      }
    }
    final now = nowMs();
    final out = <String, int>{};
    credits.forEach((c, list) {
      var pay = paid[c] ?? 0;
      var late = 0;
      for (final e in list) {
        final settled = pay < e[0] ? pay : e[0];
        pay -= settled;
        final unpaid = e[0] - settled;
        if (unpaid > 0 && e[1] > 0 && e[1] < now) late += unpaid;
      }
      if (late > 0) out[c] = late;
    });
    return out;
  }

  // ---------------- expiry ----------------
  /// Stock that has expired or expires within [withinDays]. Stock is assumed to be sold oldest-first,
  /// so what is left on the shelf belongs to the newest purchases.
  static Future<List<ExpiringLot>> expiringLots({int withinDays = 30, String? productId}) async {
    final db = await AppDb.get();
    final horizon = DateTime.now().add(Duration(days: withinDays)).millisecondsSinceEpoch;
    final ids = productId != null
        ? [productId]
        : (await db.rawQuery(
                "SELECT DISTINCT m.product_id AS id FROM stock_moves m JOIN products p ON p.id=m.product_id WHERE m.kind='in' AND m.expiry IS NOT NULL AND p.active=1 AND ${_notReplaced.replaceAll('%T%', 'm')}"))
            .map((r) => r['id'] as String)
            .toList();
    final out = <ExpiringLot>[];
    for (final id in ids) {
      final info = await db.rawQuery(
          'SELECT p.name AS name, p.base_unit AS bu, COALESCE((SELECT SUM(qty) FROM stock_moves WHERE product_id=p.id),0) AS stock FROM products p WHERE p.id=?',
          [id]);
      if (info.isEmpty) continue;
      var left = info.first['stock'] as int;
      if (left <= 0) continue;
      final lots = await db.rawQuery(
          "SELECT qty, expiry FROM stock_moves WHERE product_id=? AND kind='in' AND ${_notReplaced.replaceAll('%T%', 'stock_moves')} ORDER BY created_at DESC", [id]);
      for (final l in lots) {
        if (left <= 0) break;
        final q = l['qty'] as int;
        final take = q < left ? q : left;
        final exp = l['expiry'] as int?;
        if (exp != null && exp <= horizon && take > 0) {
          out.add(ExpiringLot(id, info.first['name'] as String, info.first['bu'] as String, take, exp));
        }
        left -= take;
      }
    }
    out.sort((a, b) => a.expiry.compareTo(b.expiry));
    return out;
  }

  // ---------------- cash drawer ----------------
  /// Every time the drawer is opened without a sale ("No sale") it is written to the audit log.
  static Future<void> logDrawerOpen(AppUser by, String? note) async {
    final db = await AppDb.get();
    await audit(db, by, 'drawer_open', (note ?? '').trim().isEmpty ? null : note!.trim());
  }

  // ---------------- cash drawer shifts ----------------
  static Future<void> addShift({
    required int expected,
    required int counted,
    String? note,
    required AppUser by,
  }) async {
    final db = await AppDb.get();
    await db.insert('shifts', {
      'id': newId(),
      'expected': expected,
      'counted': counted,
      'variance': counted - expected,
      'note': note,
      'user_id': by.id,
      'created_at': nowMs(),
    });
    await audit(db, by, 'shift_close', 'variance ${counted - expected}');
    DataBus.i.bump();
  }

  static Future<List<Map<String, Object?>>> shifts({int limit = 30}) async {
    final db = await AppDb.get();
    return db.rawQuery('''
      SELECT s.*, u.display_name AS who FROM shifts s
      LEFT JOIN users u ON u.id = s.user_id
      ORDER BY s.created_at DESC LIMIT ?''', [limit]);
  }
}
