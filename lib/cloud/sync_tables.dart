/// Tables shared between phones: table name -> its id column.
/// Everything here is copied to the cloud and to every phone of the shop.
/// (users are shared through the cloud "members" list instead; label_queue stays on each phone.)
const Map<String, String> kSyncTables = {
  'products': 'id',
  'product_units': 'id',
  'product_variants': 'id',
  'product_codes': 'code',
  'stock_moves': 'id',
  'customers': 'id',
  'sales': 'id',
  'sale_items': 'id',
  'payments': 'id',
  'credit_ledger': 'id',
  'audit_log': 'id',
  'special_orders': 'id',
  'order_payments': 'id',
  'expenses': 'id',
  'suppliers': 'id',
  'supplier_ledger': 'id',
  'supplier_payments': 'id',
  'shifts': 'id',
};

/// Shop-wide settings that are shared (language, theme and the like stay on each phone).
const List<String> kSyncedSettings = ['shop_name', 'shop_phone', 'shop_address', 'receipt_footer', 'rounding', 'block_oversell', 'opening_float', 'efris_on', 'price_mode'];
