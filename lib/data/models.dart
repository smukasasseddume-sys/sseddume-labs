import 'package:flutter/foundation.dart';
import '../core/util.dart';

enum Role { owner, manager, cashier, stock }

Role roleFrom(String s) => Role.values.firstWhere((r) => r.name == s, orElse: () => Role.cashier);

enum Perm {
  sell,
  voidSale,
  viewCost,
  editProducts,
  stockIn,
  adjustStock,
  customers,
  creditOverride,
  reports,
  profit,
  team,
  settings,
  orders,
  expenses,
  deleteData,
  suppliers,
  closeCash,
  discount,
}

const Set<Perm> _managerPerms = {
  Perm.sell,
  Perm.voidSale,
  Perm.viewCost,
  Perm.editProducts,
  Perm.stockIn,
  Perm.adjustStock,
  Perm.customers,
  Perm.creditOverride,
  Perm.reports,
  Perm.profit,
  Perm.orders,
  Perm.expenses,
  Perm.deleteData,
  Perm.suppliers,
  Perm.closeCash,
  Perm.discount,
};

bool can(Role r, Perm p) {
  switch (r) {
    case Role.owner:
      return true;
    case Role.manager:
      return _managerPerms.contains(p);
    case Role.cashier:
      return p == Perm.sell || p == Perm.customers || p == Perm.orders || p == Perm.closeCash;
    case Role.stock:
      return p == Perm.editProducts || p == Perm.stockIn || p == Perm.adjustStock || p == Perm.viewCost;
  }
}

/// Permissions the owner can switch on or off for each worker (team and settings stay owner-only).
const List<Perm> kEditablePerms = [
  Perm.sell,
  Perm.voidSale,
  Perm.closeCash,
  Perm.customers,
  Perm.creditOverride,
  Perm.orders,
  Perm.editProducts,
  Perm.stockIn,
  Perm.adjustStock,
  Perm.viewCost,
  Perm.expenses,
  Perm.suppliers,
  Perm.discount,
  Perm.reports,
  Perm.profit,
  Perm.deleteData,
];

class AppUser {
  final String id, username, displayName;
  final Role role;
  final bool active;

  /// null = use the role's default permissions; otherwise exactly these permissions.
  final Set<Perm>? custom;

  /// This person has a cloud account (can log in on any phone of the shop).
  final bool cloud;
  const AppUser({
    required this.id,
    required this.username,
    required this.displayName,
    required this.role,
    required this.active,
    this.custom,
    this.cloud = false,
  });

  bool has(Perm p) {
    if (role == Role.owner) return true;
    final c = custom;
    if (c != null) return c.contains(p) && p != Perm.team && p != Perm.settings;
    return can(role, p);
  }
}

/// Thrown by the data layer. [key] is a translation key shown to the user.
class AppError implements Exception {
  final String key;
  const AppError(this.key);
  @override
  String toString() => key;
}

/// Screens listen to this and reload whenever data changes.
class DataBus extends ChangeNotifier {
  static final DataBus i = DataBus();
  bool _pending = false;

  /// Several changes in a row (a stock-in and its stickers) reload the screens once, not once per change.
  void bump() {
    if (_pending) return;
    _pending = true;
    Future.delayed(const Duration(milliseconds: 80), () {
      _pending = false;
      notifyListeners();
    });
  }
}

class ProductUnit {
  final String name;
  final int baseQty;
  const ProductUnit(this.name, this.baseQty);
}

class Product {
  final String id, name, baseUnit, code;
  final String? category;
  final int price, priceQty, reorderLevel, stock, stockValue;

  /// The retail price (what [price] is before [atTier] swaps it) and the wholesale price (0 = none set).
  final int retailPrice, wholesalePrice;

  /// When the product got a scannable code on the item (label printed/sent, or a factory barcode linked).
  final int? labeledAt;

  /// URA EFRIS: tax category (01 standard 18%, 02 zero-rated, 03 exempt), URA commodity category and measure
  /// unit (blank = the shop's default), and when URA accepted the product (null = not yet).
  final String taxCat;
  final String? efrisCat, efrisUnit;
  final int? efrisReg;

  /// 'good' (counted in stock) or 'service' (a job, an hour...: no stock, no cost, no reorder level).
  final String kind;

  /// How many sizes / styles / colours (variants) the product has. 0 = an ordinary product.
  final int variantCount;

  /// Only on the copy made by [withVariant]: which variant this copy stands for.
  final String? variantId;
  Product({
    required this.id,
    required this.name,
    required this.baseUnit,
    required this.code,
    required this.price,
    required this.priceQty,
    required this.reorderLevel,
    required this.stock,
    required this.stockValue,
    this.category,
    this.labeledAt,
    this.taxCat = '01',
    this.efrisCat,
    this.efrisUnit,
    this.efrisReg,
    this.kind = 'good',
    this.variantCount = 0,
    this.variantId,
    int? retailPrice,
    this.wholesalePrice = 0,
  }) : retailPrice = retailPrice ?? price;

  factory Product.fromRow(Map<String, Object?> r) => Product(
        id: r['id'] as String,
        name: r['name'] as String,
        category: r['category'] as String?,
        baseUnit: r['base_unit'] as String,
        code: r['code'] as String,
        price: r['price'] as int,
        wholesalePrice: (r['wholesale_price'] as int?) ?? 0,
        priceQty: r['price_qty'] as int,
        reorderLevel: r['reorder_level'] as int,
        stock: (r['stock'] as num?)?.toInt() ?? 0,
        stockValue: (r['stock_value'] as num?)?.toInt() ?? 0,
        labeledAt: r['labeled_at'] as int?,
        taxCat: (r['tax_cat'] as String?) ?? '01',
        efrisCat: r['efris_cat'] as String?,
        efrisUnit: r['efris_unit'] as String?,
        efrisReg: r['efris_reg'] as int?,
        kind: (r['kind'] as String?) == 'service' ? 'service' : 'good',
        variantCount: (r['variant_count'] as num?)?.toInt() ?? 0,
      );

  bool get isService => kind == 'service';

  /// Has sizes / styles / colours: it must be sold, counted and labelled one variant at a time.
  bool get hasVariants => variantCount > 0;

  Product _copy({
    String? name,
    String? code,
    int? price,
    int? retailPrice,
    int? wholesalePrice,
    int? stock,
    int? stockValue,
    String? variantId,
  }) =>
      Product(
        id: id,
        name: name ?? this.name,
        baseUnit: baseUnit,
        code: code ?? this.code,
        price: price ?? this.price,
        priceQty: priceQty,
        reorderLevel: reorderLevel,
        stock: stock ?? this.stock,
        stockValue: stockValue ?? this.stockValue,
        category: category,
        labeledAt: labeledAt,
        taxCat: taxCat,
        efrisCat: efrisCat,
        efrisUnit: efrisUnit,
        efrisReg: efrisReg,
        kind: kind,
        variantCount: variantCount,
        variantId: variantId ?? this.variantId,
        retailPrice: retailPrice ?? this.retailPrice,
        wholesalePrice: wholesalePrice ?? this.wholesalePrice,
      );

  /// This product as one of its variants: the variant's own prices, stock and code, with the variant's text added
  /// to the name. Selling, counting and printing labels all work on a Product, so they work on a variant too.
  Product withVariant(ProductVariant v) => _copy(
        name: '$name (${v.label})',
        code: v.code,
        price: v.price ?? retailPrice,
        retailPrice: v.price ?? retailPrice,
        wholesalePrice: v.wholesalePrice ?? wholesalePrice,
        stock: v.stock,
        stockValue: v.stockValue,
        variantId: v.id,
      );

  /// This product priced for a retail or a wholesale sale ([price] becomes the price to charge).
  /// A product with no wholesale price sells at its retail price.
  Product atTier(bool wholesale) {
    final use = (wholesale && wholesalePrice > 0) ? wholesalePrice : retailPrice;
    return use == price ? this : _copy(price: use);
  }

  /// "5,000 / pc", and the wholesale price after it when the shop sells both and this product has one.
  String priceLine(bool shopSellsBoth, String wholesaleWord) => (shopSellsBoth && wholesalePrice > 0)
      ? '$priceLabel · $wholesaleWord ${fmtMoney(wholesalePrice)}'
      : priceLabel;

  String get priceLabel => '${fmtMoney(price)} / ${fmtQty(priceQty, baseUnit)}';
  bool get low => !isService && reorderLevel > 0 && stock <= reorderLevel;
}

/// The text of a variant: style, colour and size, whichever of them are filled in ("Sport · Black · 42").
String variantLabel(String? size, String? style, String? color) {
  final parts = <String>[
    for (final s in [style, color, size])
      if (s != null && s.trim().isNotEmpty) s.trim(),
  ];
  return parts.join(' · ');
}

/// One size / style / colour combination of a product, with its own stock and its own scan code.
class ProductVariant {
  final String id, productId, label, code;
  final String? size, style, color;

  /// null = it sells at the product's price (and wholesale at the product's wholesale price).
  final int? price, wholesalePrice;
  final int stock, stockValue;
  const ProductVariant({
    required this.id,
    required this.productId,
    required this.label,
    required this.code,
    this.size,
    this.style,
    this.color,
    this.price,
    this.wholesalePrice,
    this.stock = 0,
    this.stockValue = 0,
  });

  factory ProductVariant.fromRow(Map<String, Object?> r) => ProductVariant(
        id: r['id'] as String,
        productId: r['product_id'] as String,
        label: r['label'] as String,
        code: r['code'] as String,
        size: r['size'] as String?,
        style: r['style'] as String?,
        color: r['color'] as String?,
        price: r['price'] as int?,
        wholesalePrice: r['wholesale_price'] as int?,
        stock: (r['stock'] as num?)?.toInt() ?? 0,
        stockValue: (r['stock_value'] as num?)?.toInt() ?? 0,
      );
}

/// What a scanned code belongs to: a product, and the variant when the code is a variant's own.
class CodeHit {
  final Product product;
  final ProductVariant? variant;
  const CodeHit(this.product, this.variant);

  /// The product ready to sell: as the scanned variant, or as the plain product.
  Product get forSale => variant == null ? product : product.withVariant(variant!);
}

class Customer {
  final String id, name;
  final String? phone;
  final int creditLimit, balance;
  const Customer({
    required this.id,
    required this.name,
    this.phone,
    required this.creditLimit,
    required this.balance,
  });

  factory Customer.fromRow(Map<String, Object?> r) => Customer(
        id: r['id'] as String,
        name: r['name'] as String,
        phone: r['phone'] as String?,
        creditLimit: r['credit_limit'] as int,
        balance: (r['balance'] as num?)?.toInt() ?? 0,
      );
}

class LabelEntry {
  final Product product;
  int copies;
  LabelEntry(this.product, this.copies);
}

class ExpiringLot {
  final String productId, name, baseUnit;
  final int qty, expiry;
  const ExpiringLot(this.productId, this.name, this.baseUnit, this.qty, this.expiry);
}

class Supplier {
  final String id, name;
  final String? phone;
  final int balance; // positive = we owe the supplier
  const Supplier({required this.id, required this.name, this.phone, required this.balance});

  factory Supplier.fromRow(Map<String, Object?> r) => Supplier(
        id: r['id'] as String,
        name: r['name'] as String,
        phone: r['phone'] as String?,
        balance: (r['balance'] as num?)?.toInt() ?? 0,
      );
}

class SaleLine {
  /// Not final: the line is re-priced when the cashier switches between a retail and a wholesale sale.
  Product product;
  int qty;

  /// What the customer pays for this line (after any discount).
  int total;

  /// The price of the line before a discount, and the discount taken off it (listTotal - total).
  int listTotal;
  int get discount => listTotal - total;

  /// Sets a new full price (quantity changed). Any discount is cleared: it was worked out for the old quantity.
  void setList(int v) {
    listTotal = v;
    total = v;
  }

  /// Takes [d] off the full price, never more than leaves 1 UGX to pay.
  void setDiscount(int d) {
    final cap = listTotal > 1 ? listTotal - 1 : 0;
    final x = d < 0 ? 0 : (d > cap ? cap : d);
    total = listTotal - x;
  }

  /// Piece items with no special units: the cart shows + / - buttons for these.
  final bool simple;

  /// Set by "Sell now (cash)" in the quantity sheet: complete this one line as a cash sale at once.
  bool quickCash = false;
  SaleLine(this.product, this.qty, this.total, {this.simple = false}) : listTotal = total;

  /// An independent copy (so a discount can be tried on it without changing the cart).
  SaleLine clone() {
    final c = SaleLine(product, qty, listTotal, simple: simple);
    c.setDiscount(discount);
    return c;
  }
}

/// Spreads a whole-sale discount over the lines in proportion to what each costs, so every line keeps its own
/// exact amount (reports, profit and URA all work per line). Every line keeps at least 1 UGX to pay.
/// Returns the discount actually applied.
int spreadDiscount(List<SaleLine> lines, int discount) {
  final sum = lines.fold<int>(0, (a, l) => a + l.total);
  final room = sum - lines.length; // each line must keep 1 UGX
  if (discount <= 0 || room <= 0 || lines.isEmpty) return 0;
  final d = discount > room ? room : discount;
  final shares = [for (final l in lines) (d * l.total) ~/ sum];
  var left = d - shares.fold<int>(0, (a, b) => a + b);
  var big = 0;
  for (var i = 1; i < lines.length; i++) {
    if (lines[i].total > lines[big].total) big = i;
  }
  shares[big] += left;
  var applied = 0;
  for (var i = 0; i < lines.length; i++) {
    final before = lines[i].discount;
    lines[i].setDiscount(before + shares[i]);
    applied += lines[i].discount - before;
  }
  return applied;
}

const List<String> kOrderFlow = ['requested', 'sourced', 'ready', 'delivered'];

class SpecialOrder {
  final String id, customerName, description, status;
  final String? phone;
  final int price, paid, createdAt, cost;
  final int? dueAt, deliveredAt;
  const SpecialOrder({
    required this.id,
    required this.customerName,
    required this.description,
    required this.status,
    required this.price,
    required this.paid,
    required this.createdAt,
    this.cost = 0,
    this.phone,
    this.dueAt,
    this.deliveredAt,
  });

  factory SpecialOrder.fromRow(Map<String, Object?> r) => SpecialOrder(
        id: r['id'] as String,
        customerName: r['customer_name'] as String,
        phone: r['phone'] as String?,
        description: r['description'] as String,
        status: r['status'] as String,
        price: r['price'] as int,
        paid: (r['paid'] as num?)?.toInt() ?? 0,
        createdAt: r['created_at'] as int,
        dueAt: r['due_at'] as int?,
        cost: (r['cost'] as num?)?.toInt() ?? 0,
        deliveredAt: r['delivered_at'] as int?,
      );

  int get profit => price - cost;
  int get balance => price - paid;
  bool get isOpen => status == 'requested' || status == 'sourced';
  bool get isDone => status == 'delivered' || status == 'cancelled';
}

class PaymentInput {
  final String method;
  final int amount;
  final String? ref;
  const PaymentInput(this.method, this.amount, [this.ref]);
}

const List<String> kPayMethods = ['cash', 'mtn_momo', 'airtel_money', 'bank'];

/// What URA returned for a sale (shown and printed on the receipt).
/// [state]: done = fiscalised, pending = waiting to be sent (offline or not yet tried), failed = URA refused it.
class FiscalInfo {
  final String state;
  final String? fdn, code, qr, error;
  const FiscalInfo({required this.state, this.fdn, this.code, this.qr, this.error});

  /// URA has this sale (it may have been voided afterwards: then a credit note is still to be raised).
  bool get done => (state == 'done' || state == 'credit_todo') && (fdn ?? '').isNotEmpty;

  /// A sale row (from sales/recentSales) as fiscal info; null when the sale never needed EFRIS.
  static FiscalInfo? fromRow(Map<String, Object?> r) {
    final st = r['efris_state'] as String?;
    if (st == null || st.isEmpty) return null;
    return FiscalInfo(
      state: st,
      fdn: r['efris_fdn'] as String?,
      code: r['efris_code'] as String?,
      qr: r['efris_qr'] as String?,
      error: r['efris_err'] as String?,
    );
  }
}

/// Uganda VAT. Shop prices include VAT, so the tax inside a gross amount is gross * 18 / 118.
const int kVatPercent = 18;

/// VAT inside [gross] (whole UGX, tax included) for a product tax category; 2 decimals like URA.
double vatInside(int gross, String taxCat) =>
    taxCat == '01' ? (gross * 100 * kVatPercent / (100 + kVatPercent)).round() / 100 : 0;
