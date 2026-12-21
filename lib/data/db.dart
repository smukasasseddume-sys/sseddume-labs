import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import '../cloud/sync_tables.dart';

/// Local database with numbered migrations.
///
/// UPGRADE RULE: never edit an old migration. To change the structure, add a new
/// numbered entry to [_migrations], raise [_latest], and the app upgrades every
/// phone in place without losing data.
class AppDb {
  static Database? _db;
  static const int _latest = 10;
  static const int latestVersion = _latest;
  static Future<String> path() async => p.join(await getDatabasesPath(), 'sseddume_labs.db');

  /// Closes the database so its file can be replaced (restore); the next get() opens the new file.
  static Future<void> closeForRestore() async {
    final d = _db;
    _db = null;
    await d?.close();
  }

  static Future<Database> get() async {
    if (_db != null) return _db!;
    final dir = await getDatabasesPath();
    _db = await openDatabase(
      p.join(dir, 'sseddume_labs.db'),
      version: _latest,
      // Faster saves and no waiting between reading and writing (the phone keeps working while it syncs).
      onConfigure: (db) async {
        try {
          await db.rawQuery('PRAGMA journal_mode=WAL');
          await db.execute('PRAGMA synchronous=NORMAL');
        } catch (_) {}
      },
      onCreate: (db, v) => _migrate(db, 0, v),
      onUpgrade: (db, from, to) => _migrate(db, from, to),
      // Covering indexes: the stock totals in the product list are read from the index alone.
      onOpen: (db) async {
        await db.execute('CREATE INDEX IF NOT EXISTS ix_moves_product_qv ON stock_moves(product_id, qty, value)');
        await db.execute('CREATE INDEX IF NOT EXISTS ix_moves_variant_qv ON stock_moves(variant_id, qty, value)');
      },
    );
    return _db!;
  }

  static Future<void> _migrate(Database db, int from, int to) async {
    for (var v = from + 1; v <= to; v++) {
      for (final sql in _migrations[v] ?? const <String>[]) {
        await db.execute(sql);
      }
    }
  }

  // Money = whole UGX. Quantities = whole smallest units (g / ml / pc).
  // Stock is never stored as a number: it is the SUM of stock_moves (a ledger).
  static final Map<int, List<String>> _migrations = {
    1: [
      'CREATE TABLE settings(k TEXT PRIMARY KEY, v TEXT)',
      '''CREATE TABLE users(
        id TEXT PRIMARY KEY, username TEXT NOT NULL UNIQUE, display_name TEXT NOT NULL,
        role TEXT NOT NULL, salt TEXT NOT NULL, pass_hash TEXT NOT NULL,
        active INTEGER NOT NULL DEFAULT 1, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)''',
      '''CREATE TABLE products(
        id TEXT PRIMARY KEY, name TEXT NOT NULL, category TEXT, base_unit TEXT NOT NULL,
        code TEXT NOT NULL, price INTEGER NOT NULL, price_qty INTEGER NOT NULL,
        reorder_level INTEGER NOT NULL DEFAULT 0, active INTEGER NOT NULL DEFAULT 1,
        created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)''',
      'CREATE TABLE product_units(id TEXT PRIMARY KEY, product_id TEXT NOT NULL, name TEXT NOT NULL, base_qty INTEGER NOT NULL)',
      'CREATE TABLE product_codes(code TEXT PRIMARY KEY, product_id TEXT NOT NULL)',
      '''CREATE TABLE stock_moves(
        id TEXT PRIMARY KEY, product_id TEXT NOT NULL, kind TEXT NOT NULL,
        qty INTEGER NOT NULL, value INTEGER NOT NULL, ref_id TEXT, note TEXT,
        user_id TEXT NOT NULL, created_at INTEGER NOT NULL)''',
      '''CREATE TABLE customers(
        id TEXT PRIMARY KEY, name TEXT NOT NULL, phone TEXT,
        credit_limit INTEGER NOT NULL DEFAULT 0, active INTEGER NOT NULL DEFAULT 1,
        created_at INTEGER NOT NULL)''',
      '''CREATE TABLE sales(
        id TEXT PRIMARY KEY, user_id TEXT NOT NULL, customer_id TEXT,
        total INTEGER NOT NULL, status TEXT NOT NULL DEFAULT 'done', created_at INTEGER NOT NULL)''',
      '''CREATE TABLE sale_items(
        id TEXT PRIMARY KEY, sale_id TEXT NOT NULL, product_id TEXT NOT NULL,
        qty INTEGER NOT NULL, line_total INTEGER NOT NULL, cost INTEGER NOT NULL)''',
      '''CREATE TABLE payments(
        id TEXT PRIMARY KEY, sale_id TEXT, customer_id TEXT, method TEXT NOT NULL,
        amount INTEGER NOT NULL, ref TEXT, user_id TEXT NOT NULL, created_at INTEGER NOT NULL)''',
      '''CREATE TABLE credit_ledger(
        id TEXT PRIMARY KEY, customer_id TEXT NOT NULL, sale_id TEXT, amount INTEGER NOT NULL,
        note TEXT, user_id TEXT NOT NULL, created_at INTEGER NOT NULL)''',
      'CREATE TABLE audit_log(id TEXT PRIMARY KEY, user_id TEXT NOT NULL, action TEXT NOT NULL, detail TEXT, created_at INTEGER NOT NULL)',
      'CREATE INDEX ix_moves_product ON stock_moves(product_id)',
      'CREATE INDEX ix_items_sale ON sale_items(sale_id)',
      'CREATE INDEX ix_sales_time ON sales(created_at)',
      'CREATE INDEX ix_pay_sale ON payments(sale_id)',
      'CREATE INDEX ix_ledger_cust ON credit_ledger(customer_id)',
    ],
    // v2: special orders (with deposits / part-payments) and expenses.
    2: [
      '''CREATE TABLE special_orders(
        id TEXT PRIMARY KEY, customer_name TEXT NOT NULL, phone TEXT,
        description TEXT NOT NULL, price INTEGER NOT NULL DEFAULT 0, due_at INTEGER,
        status TEXT NOT NULL DEFAULT 'requested', user_id TEXT NOT NULL,
        created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)''',
      '''CREATE TABLE order_payments(
        id TEXT PRIMARY KEY, order_id TEXT NOT NULL, method TEXT NOT NULL,
        amount INTEGER NOT NULL, ref TEXT, user_id TEXT NOT NULL, created_at INTEGER NOT NULL)''',
      '''CREATE TABLE expenses(
        id TEXT PRIMARY KEY, category TEXT NOT NULL, amount INTEGER NOT NULL,
        method TEXT NOT NULL, note TEXT, user_id TEXT NOT NULL, created_at INTEGER NOT NULL)''',
      'CREATE INDEX ix_orderpay_order ON order_payments(order_id)',
      'CREATE INDEX ix_expenses_time ON expenses(created_at)',
    ],
    // v3: suppliers, purchases on credit, and payments to suppliers.
    3: [
      '''CREATE TABLE suppliers(
        id TEXT PRIMARY KEY, name TEXT NOT NULL, phone TEXT,
        active INTEGER NOT NULL DEFAULT 1, created_at INTEGER NOT NULL)''',
      '''CREATE TABLE supplier_ledger(
        id TEXT PRIMARY KEY, supplier_id TEXT NOT NULL, amount INTEGER NOT NULL,
        kind TEXT NOT NULL, note TEXT, user_id TEXT NOT NULL, created_at INTEGER NOT NULL)''',
      '''CREATE TABLE supplier_payments(
        id TEXT PRIMARY KEY, supplier_id TEXT NOT NULL, method TEXT NOT NULL,
        amount INTEGER NOT NULL, ref TEXT, user_id TEXT NOT NULL, created_at INTEGER NOT NULL)''',
      'CREATE INDEX ix_supledger_sup ON supplier_ledger(supplier_id)',
      'CREATE INDEX ix_suppay_time ON supplier_payments(created_at)',
    ],
    // v4: per-worker permissions, label queue + "has a scannable code" flag, stock expiry,
    //     credit due dates, and cash-drawer shift closes.
    4: [
      'ALTER TABLE users ADD COLUMN perms TEXT',
      'ALTER TABLE products ADD COLUMN labeled_at INTEGER',
      'ALTER TABLE stock_moves ADD COLUMN expiry INTEGER',
      'ALTER TABLE credit_ledger ADD COLUMN due_at INTEGER',
      'CREATE TABLE label_queue(product_id TEXT PRIMARY KEY, copies INTEGER NOT NULL)',
      '''CREATE TABLE shifts(
        id TEXT PRIMARY KEY, expected INTEGER NOT NULL, counted INTEGER NOT NULL,
        variance INTEGER NOT NULL, note TEXT, user_id TEXT NOT NULL, created_at INTEGER NOT NULL)''',
    ],
    // v5: cloud sync. Every change to a shared table is noted in sync_outbox (only once the shop is
    //     connected to the cloud), and a phone's own list of people can be marked as cloud accounts.
    5: _syncMigration(),
    // v6: special orders get a cost (what the item cost you) and the day they were delivered, so profit
    //     can be worked out for items that are never added to stock.
    6: [
      'ALTER TABLE special_orders ADD COLUMN cost INTEGER NOT NULL DEFAULT 0',
      'ALTER TABLE special_orders ADD COLUMN delivered_at INTEGER',
      "UPDATE special_orders SET delivered_at = updated_at WHERE status='delivered'",
    ],
    // v7: URA EFRIS fiscal receipts. Products get a tax category (01 standard 18%, 02 zero-rated, 03 exempt)
    //     and URA's commodity category / measure unit. Sales remember their fiscal state and what URA returned.
    //     The shared-settings triggers are rebuilt so the new shared setting (efris_on) reaches every phone.
    7: [
      "ALTER TABLE products ADD COLUMN tax_cat TEXT NOT NULL DEFAULT '01'",
      'ALTER TABLE products ADD COLUMN efris_cat TEXT',
      'ALTER TABLE products ADD COLUMN efris_unit TEXT',
      'ALTER TABLE products ADD COLUMN efris_reg INTEGER',
      'ALTER TABLE sales ADD COLUMN efris_state TEXT',
      'ALTER TABLE sales ADD COLUMN efris_dev TEXT',
      'ALTER TABLE sales ADD COLUMN efris_fdn TEXT',
      'ALTER TABLE sales ADD COLUMN efris_code TEXT',
      'ALTER TABLE sales ADD COLUMN efris_qr TEXT',
      'ALTER TABLE sales ADD COLUMN efris_id TEXT',
      'ALTER TABLE sales ADD COLUMN efris_err TEXT',
      'ALTER TABLE sales ADD COLUMN efris_at INTEGER',
      'ALTER TABLE sales ADD COLUMN efris_tries INTEGER NOT NULL DEFAULT 0',
      'ALTER TABLE sales ADD COLUMN buyer_tin TEXT',
      'ALTER TABLE sales ADD COLUMN buyer_name TEXT',
      'CREATE INDEX ix_sales_efris ON sales(efris_state)',
      ..._settingsTriggers(replace: true),
    ],
    // v8: services (no stock) and discounts. sale_items.list_total is the price BEFORE any discount
    //     (line_total stays what was charged, so reports and profit are already net of discounts).
    8: [
      "ALTER TABLE products ADD COLUMN kind TEXT NOT NULL DEFAULT 'good'",
      'ALTER TABLE sale_items ADD COLUMN list_total INTEGER',
    ],
    // v9: variants (sizes, styles, colours: clothes, shoes...). A product can have many variants; each one has its own
    //     stock (stock_moves.variant_id), its own scan code (product_codes.variant_id), an optional own price, and
    //     sale_items remember which variant was sold. The label queue now holds one row per product AND variant.
    //     Products without variants are untouched: every new column stays empty for them.
    9: [
      '''CREATE TABLE product_variants(
        id TEXT PRIMARY KEY, product_id TEXT NOT NULL, size TEXT, style TEXT, color TEXT,
        label TEXT NOT NULL, code TEXT NOT NULL, price INTEGER, active INTEGER NOT NULL DEFAULT 1,
        created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)''',
      'CREATE INDEX ix_variants_product ON product_variants(product_id)',
      'ALTER TABLE stock_moves ADD COLUMN variant_id TEXT',
      'ALTER TABLE sale_items ADD COLUMN variant_id TEXT',
      'ALTER TABLE product_codes ADD COLUMN variant_id TEXT',
      'CREATE INDEX ix_moves_variant ON stock_moves(variant_id)',
      'CREATE TABLE label_queue_v9(product_id TEXT NOT NULL, variant_id TEXT NOT NULL DEFAULT \'\', copies INTEGER NOT NULL, PRIMARY KEY (product_id, variant_id))',
      "INSERT INTO label_queue_v9(product_id, variant_id, copies) SELECT product_id, '', copies FROM label_queue",
      'DROP TABLE label_queue',
      'ALTER TABLE label_queue_v9 RENAME TO label_queue',
      ..._tableTriggers('product_variants', 'id'),
    ],
    // v10: retail and wholesale. A product can carry a second (wholesale) price, a variant too, and every sale
    //      remembers which kind it was. 0 / null = no wholesale price (the retail price is used).
    10: [
      'ALTER TABLE products ADD COLUMN wholesale_price INTEGER NOT NULL DEFAULT 0',
      'ALTER TABLE product_variants ADD COLUMN wholesale_price INTEGER',
      "ALTER TABLE sales ADD COLUMN sale_type TEXT NOT NULL DEFAULT 'retail'",
      // the shop's price mode is a shared setting: refresh the triggers that watch the shared settings
      ..._settingsTriggers(replace: true),
    ],
  };

  /// Tables that were added after migration 5. Migration 5 must not make triggers for them (they do not exist yet
  /// when it runs on a new phone); the migration that creates the table makes its own triggers.
  static const Set<String> _laterTables = {'product_variants'};

  /// The three triggers that copy changes of one shared table into the sync outbox.
  static List<String> _tableTriggers(String t, String k) {
    const ms = "CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)";
    const cond = "EXISTS (SELECT 1 FROM settings WHERE k='cloud_shop') AND NOT EXISTS (SELECT 1 FROM settings WHERE k='sync_applying')";
    return [
      "CREATE TRIGGER trg_${t}_i AFTER INSERT ON $t WHEN $cond BEGIN INSERT OR REPLACE INTO sync_outbox(tbl,row_id,op,ts) VALUES('$t', NEW.$k, 'u', $ms); END",
      "CREATE TRIGGER trg_${t}_u AFTER UPDATE ON $t WHEN $cond BEGIN INSERT OR REPLACE INTO sync_outbox(tbl,row_id,op,ts) VALUES('$t', NEW.$k, 'u', $ms); END",
      "CREATE TRIGGER trg_${t}_d AFTER DELETE ON $t WHEN $cond BEGIN INSERT OR REPLACE INTO sync_outbox(tbl,row_id,op,ts) VALUES('$t', OLD.$k, 'd', $ms); END",
    ];
  }

  static List<String> _syncMigration() {
    const ms = "CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)";
    const cond = "EXISTS (SELECT 1 FROM settings WHERE k='cloud_shop') AND NOT EXISTS (SELECT 1 FROM settings WHERE k='sync_applying')";
    final out = <String>[
      'ALTER TABLE users ADD COLUMN cloud INTEGER NOT NULL DEFAULT 0',
      'CREATE TABLE sync_outbox(tbl TEXT NOT NULL, row_id TEXT NOT NULL, op TEXT NOT NULL, ts INTEGER NOT NULL, PRIMARY KEY (tbl, row_id))',
    ];
    kSyncTables.forEach((t, k) {
      if (_laterTables.contains(t)) return; // made by the migration that creates the table
      out.add("CREATE TRIGGER trg_${t}_i AFTER INSERT ON $t WHEN $cond BEGIN INSERT OR REPLACE INTO sync_outbox(tbl,row_id,op,ts) VALUES('$t', NEW.$k, 'u', $ms); END");
      out.add("CREATE TRIGGER trg_${t}_u AFTER UPDATE ON $t WHEN $cond BEGIN INSERT OR REPLACE INTO sync_outbox(tbl,row_id,op,ts) VALUES('$t', NEW.$k, 'u', $ms); END");
      out.add("CREATE TRIGGER trg_${t}_d AFTER DELETE ON $t WHEN $cond BEGIN INSERT OR REPLACE INTO sync_outbox(tbl,row_id,op,ts) VALUES('$t', OLD.$k, 'd', $ms); END");
    });
    out.addAll(_settingsTriggers());
    return out;
  }

  /// Triggers that copy changes of the shared settings into the sync outbox.
  /// [replace] drops the old ones first (used when the list of shared settings grows).
  static List<String> _settingsTriggers({bool replace = false}) {
    const ms = "CAST((julianday('now') - 2440587.5) * 86400000 AS INTEGER)";
    const cond = "EXISTS (SELECT 1 FROM settings WHERE k='cloud_shop') AND NOT EXISTS (SELECT 1 FROM settings WHERE k='sync_applying')";
    final keys = kSyncedSettings.map((e) => "'$e'").join(',');
    return [
      if (replace) 'DROP TRIGGER IF EXISTS trg_settings_i',
      if (replace) 'DROP TRIGGER IF EXISTS trg_settings_u',
      "CREATE TRIGGER trg_settings_i AFTER INSERT ON settings WHEN NEW.k IN ($keys) AND $cond BEGIN INSERT OR REPLACE INTO sync_outbox(tbl,row_id,op,ts) VALUES('settings', NEW.k, 'u', $ms); END",
      "CREATE TRIGGER trg_settings_u AFTER UPDATE ON settings WHEN NEW.k IN ($keys) AND $cond BEGIN INSERT OR REPLACE INTO sync_outbox(tbl,row_id,op,ts) VALUES('settings', NEW.k, 'u', $ms); END",
    ];
  }
}
