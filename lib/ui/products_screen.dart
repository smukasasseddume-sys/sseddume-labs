import 'package:barcode_widget/barcode_widget.dart';
import 'package:flutter/material.dart';
import '../core/util.dart';
import '../data/models.dart';
import '../data/repo.dart';
import 'common.dart';
import 'label_actions.dart';
import 'labels_screen.dart';
import 'product_form.dart';
import 'scan_page.dart';
import 'suppliers_screen.dart';
import 'variants_screen.dart';

class ProductsScreen extends StatefulWidget {
  /// 0 all, 1 no label yet, 2 low stock, 3 expiring
  final int initialFilter;
  const ProductsScreen({super.key, this.initialFilter = 0});
  @override
  State<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends State<ProductsScreen> {
  final _q = TextEditingController();
  List<Product> _items = [];
  Map<String, int> _soon = {}; // product id -> earliest expiry (already expired or within 30 days)
  int _queued = 0;
  late int _filter = widget.initialFilter; // 0 all, 1 no label yet, 2 low stock, 3 expiring
  Product? _scanned;
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    DataBus.i.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    DataBus.i.removeListener(_load);
    _q.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final seq = ++_seq;
    final r = await Repo.products(q: _q.text);
    final lots = await Repo.expiringLots();
    final queued = await Repo.labelQueueCount();
    if (!mounted || seq != _seq) return;
    final soon = <String, int>{};
    for (final l in lots) {
      final cur = soon[l.productId];
      if (cur == null || l.expiry < cur) soon[l.productId] = l.expiry;
    }
    setState(() {
      _items = r;
      _soon = soon;
      _queued = queued;
    });
  }

  List<Product> get _shown => _items.where((p) {
        if (_filter == 1) return p.labeledAt == null;
        if (_filter == 2) return p.low;
        if (_filter == 3) return _soon.containsKey(p.id);
        return true;
      }).toList();

  Future<void> _scan() async {
    _scanned = null;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ScanPage(
          title: context.tr('scan'),
          onCode: (code) async {
            final p = await Repo.productByCode(code);
            if (p == null) return ScanReply('${context.tr('unknown_code')}: $code');
            _scanned = p;
            return ScanReply(p.name, close: true);
          },
        ),
      ),
    );
    final p = _scanned;
    _scanned = null;
    if (p != null && mounted) _openSheet(p);
  }

  Future<void> _add() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const ProductForm()));
  }

  Future<void> _printNow(Product p) async {
    final c = await askLabelOptions(context, copies: p.hasVariants ? 1 : 12);
    if (c == null || !mounted) return;
    // a product with sizes / colours prints this many labels of EACH variant
    final entries = await Repo.labelEntriesFor(p, c.copies);
    if (!mounted) return;
    await outputLabels(context, entries, qr: c.qr, showPrice: c.showPrice, share: c.share);
  }

  Future<void> _queue(Product p) async {
    final n = await askNumber(context, context.tr('labels_copies'), initial: 1);
    if (n == null || n <= 0 || !mounted) return;
    await Repo.queueProductLabels(p.id, n);
    if (mounted) toast(context, context.tr('added_to_queue'));
  }

  Future<void> _count(Product p) => showCountStock(context, p);

  Future<void> _link(Product p) async {
    String? code;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ScanPage(
          title: context.tr('scan_to_link'),
          onCode: (c) async {
            code = c;
            return ScanReply(c, close: true);
          },
        ),
      ),
    );
    final c = code;
    if (c == null || !mounted) return;
    try {
      await Repo.linkCode(p.id, c, context.me);
      if (mounted) toast(context, context.tr('linked'));
    } catch (e) {
      if (mounted) toast(context, errMsg(context, e));
    }
  }

  Future<void> _delete(Product p) async {
    final ok = await confirmDialog(context, context.tr('delete_product'),
        body: context.tr('delete_product_q', {'n': p.name}));
    if (!ok || !mounted) return;
    await Repo.deactivateProduct(p, context.me);
  }

  void _openSheet(Product p) {
    final me = context.me;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        final t = ctx.t;
        return SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(p.name, style: Theme.of(ctx).textTheme.titleLarge),
            Text(p.priceLine(context.app.sellsBoth, t('ws_short'))),
            const SizedBox(height: 8),
            if (p.isService)
              Text(t('service'), style: const TextStyle(fontWeight: FontWeight.w700))
            else ...[
              Text('${t('stock')}: ${fmtQty(p.stock, p.baseUnit)}',
                  style: TextStyle(fontWeight: FontWeight.w700, color: p.low ? kDebt : kGreen)),
              if (me.has(Perm.viewCost)) Text('${t('stock_value')}: ${fmtMoney(p.stockValue)}'),
              if (p.hasVariants) Text(t('var_count', {'n': '${p.variantCount}'})),
            ],
            const SizedBox(height: 12),
            Center(child: Text(p.code, style: TextStyle(color: Theme.of(ctx).hintColor))),
            const SizedBox(height: 6),
            Center(
              child: Container(
                color: Colors.white,
                padding: const EdgeInsets.all(8),
                child: BarcodeWidget(barcode: Barcode.qrCode(), data: p.code, width: 150, height: 150),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              if (me.has(Perm.stockIn) && !p.isService)
                FilledButton.icon(
                  icon: const Icon(Icons.add_box),
                  label: Text(t('stock_in')),
                  onPressed: () {
                    Navigator.pop(ctx);
                    showStockIn(context, p);
                  },
                ),
              if (me.has(Perm.adjustStock) && !p.isService)
                OutlinedButton.icon(
                  icon: const Icon(Icons.fact_check),
                  label: Text(t('count_stock')),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _count(p);
                  },
                ),
              if (me.has(Perm.editProducts) || me.has(Perm.stockIn)) ...[
                OutlinedButton.icon(
                  icon: const Icon(Icons.print),
                  label: Text(t('print_labels')),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _printNow(p);
                  },
                ),
                OutlinedButton.icon(
                  icon: const Icon(Icons.playlist_add),
                  label: Text(t('queue_add')),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _queue(p);
                  },
                ),
              ],
              if (!p.isService && (p.hasVariants || me.has(Perm.editProducts)))
                OutlinedButton.icon(
                  icon: const Icon(Icons.palette_outlined),
                  label: Text(t('variants')),
                  onPressed: () {
                    Navigator.pop(ctx);
                    Navigator.push(context, MaterialPageRoute(builder: (_) => VariantsScreen(product: p)));
                  },
                ),
              if (me.has(Perm.editProducts))
                OutlinedButton.icon(
                  icon: const Icon(Icons.edit),
                  label: Text(t('edit_product')),
                  onPressed: () {
                    Navigator.pop(ctx);
                    Navigator.push(context, MaterialPageRoute(builder: (_) => ProductForm(product: p)));
                  },
                ),
              if (me.has(Perm.editProducts))
                OutlinedButton.icon(
                  icon: const Icon(Icons.link),
                  label: Text(t('link_barcode')),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _link(p);
                  },
                ),
              if (me.has(Perm.stockIn) && !p.isService)
                OutlinedButton.icon(
                  icon: const Icon(Icons.history),
                  label: Text(t('history')),
                  onPressed: () {
                    Navigator.pop(ctx);
                    Navigator.push(context, MaterialPageRoute(builder: (_) => StockHistoryScreen(product: p)));
                  },
                ),
              if (me.has(Perm.deleteData))
                OutlinedButton.icon(
                  icon: const Icon(Icons.delete_outline, color: kDebt),
                  label: Text(t('delete_product'), style: const TextStyle(color: kDebt)),
                  onPressed: () {
                    Navigator.pop(ctx);
                    _delete(p);
                  },
                ),
            ]),
          ]),
        );
      },
    );
  }

  /// The whole shop's stock in one line: what it cost and what it would bring in if all sold.
  Widget _stockTotals() {
    var cost = 0, items = 0;
    double sell = 0;
    for (final p in _items) {
      if (p.isService || p.stock <= 0) continue;
      items++;
      cost += p.stockValue;
      sell += p.stock * p.price / (p.priceQty > 0 ? p.priceQty : 1);
    }
    if (items == 0) return const SizedBox.shrink();
    final hint = TextStyle(fontSize: 12, color: Theme.of(context).hintColor);
    const big = TextStyle(fontSize: 20, fontWeight: FontWeight.w800);
    Widget col(String label, String value) =>
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(label, style: hint), Text(value, style: big)]));
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 2),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: kGreen.withOpacity(.1), borderRadius: BorderRadius.circular(14)),
      child: Row(children: [
        col('Stock worth (what it cost)', fmtMoney(cost)),
        col('If all sold ($items products)', fmtMoney(sell.round())),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final me = context.me;
    final shown = _shown;
    final now = nowMs();
    return Scaffold(
      appBar: AppBar(
        title: Text(t('products')),
        actions: [
          if (me.has(Perm.stockIn))
            IconButton(
              tooltip: t('scan_stock'),
              icon: const Icon(Icons.move_to_inbox),
              onPressed: () => scanToStock(context),
            ),
          if (me.has(Perm.editProducts) || me.has(Perm.stockIn))
            IconButton(
              tooltip: t('label_queue'),
              icon: Badge(
                isLabelVisible: _queued > 0,
                label: Text('$_queued'),
                child: const Icon(Icons.qr_code_2),
              ),
              onPressed: () =>
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const LabelQueueScreen())),
            ),
        ],
      ),
      floatingActionButton: me.has(Perm.editProducts)
          ? FloatingActionButton.extended(
              onPressed: _add,
              icon: const Icon(Icons.add),
              label: Text(t('add_product')),
            )
          : null,
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: Row(children: [
            Expanded(
              child: TextField(
                controller: _q,
                decoration: deco(t('search'), icon: Icons.search),
                onChanged: (_) => _load(),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(onPressed: _scan, icon: const Icon(Icons.qr_code_scanner)),
          ]),
        ),
        if (me.has(Perm.viewCost) && _q.text.isEmpty) _stockTotals(),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(children: [
            for (final e in [
              (0, t('filter_all')),
              (1, t('filter_nolabel')),
              (2, t('filter_low')),
              (3, t('filter_expiry')),
            ])
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(e.$2),
                  selected: _filter == e.$1,
                  onSelected: (_) => setState(() => _filter = e.$1),
                ),
              ),
          ]),
        ),
        Expanded(
          child: shown.isEmpty
              ? Center(child: Text(t('no_products')))
              : ListView.builder(
                  itemCount: shown.length,
                  itemBuilder: (_, i) {
                    final p = shown[i];
                    final exp = _soon[p.id];
                    final expired = exp != null && exp < now;
                    return ListTile(
                      leading: Icon(
                        p.labeledAt == null ? Icons.label_off_outlined : Icons.qr_code_2,
                        color: p.labeledAt == null ? Theme.of(context).hintColor : null,
                      ),
                      title: Text(p.name),
                      isThreeLine: exp != null,
                      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(p.hasVariants
                            ? '${p.priceLine(context.app.sellsBoth, t('ws_short'))} · ${t('var_count', {'n': '${p.variantCount}'})}'
                            : p.priceLine(context.app.sellsBoth, t('ws_short'))),
                        if (exp != null)
                          Text(
                            expired ? t('expired_tag') : t('expires_on', {'d': fmtDate(exp)}),
                            style: TextStyle(
                                fontWeight: FontWeight.w700,
                                color: expired ? kDebt : Theme.of(context).colorScheme.tertiary),
                          ),
                      ]),
                      trailing: Text(
                        p.isService ? t('service') : fmtQty(p.stock, p.baseUnit),
                        style: TextStyle(fontWeight: FontWeight.w700, color: p.low ? kDebt : null),
                      ),
                      onTap: () => _openSheet(p),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}

/// Bottom sheet to receive stock: quantity, cost, optional supplier / expiry, and QR labels for the new stock.
Future<bool> showStockIn(BuildContext context, Product p, {String? focusVariantId}) async {
  if (p.isService) {
    toast(context, context.tr('service_no_stock'));
    return false;
  }
  final units = await Repo.unitsFor(p);
  // a product with sizes / colours takes stock one variant at a time
  final variants = p.hasVariants ? await Repo.variants(p.id) : <ProductVariant>[];
  if (!context.mounted) return false;
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (_) => StockInSheet(product: p, units: units, variants: variants, focusVariantId: focusVariantId),
  );
  if (ok == true && context.mounted) toast(context, context.tr('stock_added', {'n': p.name}));
  return ok == true;
}

/// Count the shelf and write the difference: one box for a plain product, one per variant for a product with
/// sizes / colours.
Future<void> showCountStock(BuildContext context, Product p) async {
  final units = await Repo.unitsFor(p);
  final variants = p.hasVariants ? await Repo.variants(p.id) : <ProductVariant>[];
  final unassigned = p.hasVariants ? await Repo.unassignedStock(p.id) : 0;
  if (!context.mounted) return;
  final ok = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (_) => p.hasVariants
        ? VariantCountSheet(product: p, variants: variants, unassigned: unassigned)
        : _CountSheet(product: p, units: units),
  );
  if (ok == true && context.mounted) toast(context, context.tr('saved'));
}

/// "Scan to add stock": scan an item, enter what arrived, then scan the next one.
/// A code that is not in the shop yet can be turned into a new product (the code is linked, so the item
/// never needs our label) or linked to a product that already exists.
Future<void> scanToStock(BuildContext context) async {
  while (context.mounted) {
    String? scanned;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => ScanPage(
          title: context.tr('scan_stock_title'),
          onCode: (c) async {
            scanned = c;
            return ScanReply(c, close: true);
          },
        ),
      ),
    );
    final code = scanned;
    if (code == null || !context.mounted) return; // scanner closed without a scan
    final hit = await Repo.lookupCode(code);
    if (!context.mounted) return;
    if (hit != null) {
      await showStockIn(context, hit.product, focusVariantId: hit.variant?.id);
      continue;
    }
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.tr('unknown_code_title')),
        content: Text(code),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, 'skip'), child: Text(ctx.tr('not_now'))),
          OutlinedButton(onPressed: () => Navigator.pop(ctx, 'link'), child: Text(ctx.tr('link_to_product'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, 'create'), child: Text(ctx.tr('create_product_code'))),
        ],
      ),
    );
    if (!context.mounted) return;
    if (choice == 'create' && context.me.has(Perm.editProducts)) {
      final id = await Navigator.push<String>(
        context,
        MaterialPageRoute(builder: (_) => ProductForm(initialCode: code)),
      );
      if (id != null && context.mounted) {
        final created = await Repo.productByCode(code);
        if (created != null && context.mounted) await showStockIn(context, created);
      }
    } else if (choice == 'link') {
      final target = await pickProduct(context);
      if (target != null && context.mounted) {
        try {
          await Repo.linkCode(target.id, code, context.me);
          if (context.mounted) toast(context, context.tr('linked'));
        } catch (e) {
          if (context.mounted) toast(context, errMsg(context, e));
        }
      }
    }
  }
}

Future<Product?> pickProduct(BuildContext context) {
  return showModalBottomSheet<Product>(
    context: context,
    isScrollControlled: true,
    builder: (_) => const _PickProduct(),
  );
}

class _PickProduct extends StatefulWidget {
  const _PickProduct();
  @override
  State<_PickProduct> createState() => _PickProductState();
}

class _PickProductState extends State<_PickProduct> {
  List<Product> _items = [];
  int _seq = 0;

  @override
  void initState() {
    super.initState();
    _find('');
  }

  Future<void> _find(String q) async {
    final seq = ++_seq;
    final r = await Repo.products(q: q);
    if (mounted && seq == _seq) setState(() => _items = r);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.7,
      child: Padding(
        padding: sheetPadding(context),
        child: Column(children: [
          TextField(
            autofocus: true,
            decoration: deco(t('search'), icon: Icons.search),
            onChanged: _find,
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView.builder(
              itemCount: _items.length,
              itemBuilder: (_, i) {
                final p = _items[i];
                return ListTile(
                  title: Text(p.name),
                  subtitle: Text(p.priceLabel),
                  onTap: () => Navigator.pop(context, p),
                );
              },
            ),
          ),
        ]),
      ),
    );
  }
}

class StockInSheet extends StatefulWidget {
  final Product product;
  final List<ProductUnit> units;

  /// The product's sizes / styles / colours (empty for an ordinary product): a box for each, to enter what arrived.
  final List<ProductVariant> variants;

  /// The variant whose box gets the cursor (when the stock-in was started from that variant's label).
  final String? focusVariantId;
  const StockInSheet({
    super.key,
    required this.product,
    required this.units,
    this.variants = const [],
    this.focusVariantId,
  });
  @override
  State<StockInSheet> createState() => _StockInSheetState();
}

class _StockInSheetState extends State<StockInSheet> {
  int _qty = 0;
  bool _saving = false;
  final _cost = TextEditingController();
  final _unit = TextEditingController(); // cost of one piece (worked out from the total, or typed)
  bool _unitMode = false;
  ProductUnit? _sel; // the unit chip chosen for the quantity (carton, bottle ...)
  // plain products start on the largest unit (carton); sizes / colours start on single pieces so nothing is multiplied by mistake
  ProductUnit get _selUnit =>
      _sel ?? (_byVariant ? widget.units.firstWhere((u) => u.baseQty == 1, orElse: () => widget.units.first) : widget.units.last);

  /// How many pieces one of the chosen unit holds (1 for a bottle, 12 for a carton of 12).
  int get _factor => _selUnit.baseQty <= 0 ? 1 : _selUnit.baseQty;
  String get _stockUnitName => _factor > 1 ? _selUnit.name : widget.product.baseUnit;
  final _note = TextEditingController();
  final _paid = TextEditingController();
  final _labels = TextEditingController();
  final _fill = TextEditingController();
  Supplier? _sup;
  String _method = 'cash';
  DateTime? _expiry;
  late bool _queue = widget.variants.isNotEmpty || widget.product.labeledAt == null;
  late final Map<String, TextEditingController> _vq = {
    for (final v in widget.variants) v.id: TextEditingController(),
  };

  // a different cost / selling price for each size and colour (switched on by the owner)
  bool _detail = false;
  late final Map<String, TextEditingController> _vc = {
    for (final v in widget.variants) v.id: TextEditingController(),
  };
  late final Map<String, TextEditingController> _vp = {
    for (final v in widget.variants) v.id: TextEditingController(text: '${v.price ?? widget.product.price}'),
  };
  // selling price of an ordinary product, shown while its stock is received
  late final _price = TextEditingController(text: '${widget.product.price}');
  late final _wprice = TextEditingController(text: widget.product.wholesalePrice > 0 ? '${widget.product.wholesalePrice}' : '');
  bool get _canPrice => context.me.has(Perm.editProducts);
  bool get _perSize => _byVariant && _detail;

  /// Cost of one chosen unit typed for a size, times how many of that unit arrived.
  int _variantCost(ProductVariant v) {
    final c = int.tryParse((_vc[v.id]?.text ?? '').trim()) ?? 0;
    final units = double.tryParse((_vq[v.id]?.text ?? '').trim().replaceAll(',', '.')) ?? 0;
    return (c * units).round();
  }

  int get _detailCost => widget.variants.fold<int>(0, (s, v) => s + _variantCost(v));

  /// Selling price of one piece of a size: the one typed here, or what it sells for now.
  int _variantPrice(ProductVariant v) =>
      ((_detail && _canPrice) ? int.tryParse((_vp[v.id]?.text ?? '').trim()) : null) ?? v.price ?? widget.product.price;

  bool get _byVariant => widget.variants.isNotEmpty;
  /// Pieces for one size / colour: what is typed in its box times the chosen unit (3 cartons of 12 = 36).
  int _variantQty(String id) =>
      ((double.tryParse((_vq[id]?.text ?? '').trim().replaceAll(',', '.')) ?? 0) * _factor).round();

  /// Pieces received: the typed amount, or the sum of the variant boxes.
  int get _received => _byVariant ? widget.variants.fold<int>(0, (s, v) => s + _variantQty(v.id)) : _qty;

  int get _costVal => _perSize ? _detailCost : (int.tryParse(_cost.text) ?? 0);
  int get _paidVal => int.tryParse(_paid.text) ?? 0;

  /// Pieces get one sticker each; weighed goods usually one per pack.
  int get _defaultLabels => isCountUnit(widget.product.baseUnit) ? (_qty < 1 ? 1 : (_qty > 600 ? 600 : _qty)) : 1;

  @override
  void dispose() {
    _cost.dispose();
    _unit.dispose();
    _note.dispose();
    _paid.dispose();
    _labels.dispose();
    _price.dispose();
    _wprice.dispose();
    for (final c in [..._vc.values, ..._vp.values]) {
      c.dispose();
    }
    _fill.dispose();
    for (final c in _vq.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pickExpiry() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _expiry ?? now.add(const Duration(days: 90)),
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 10),
    );
    if (d != null) setState(() => _expiry = d);
  }

  /// Keeps "cost of one" and "total cost" in step: type either one and the other is worked out.
  void _syncCost() {
    final n = _received / _factor; // how many of the chosen unit (10 cartons), not how many pieces (120 bottles)
    setState(() {
      if (n <= 0 || _perSize) return;
      if (_unitMode) {
        final u = int.tryParse(_unit.text) ?? 0;
        _cost.text = u > 0 ? '${(u * n).round()}' : '';
      } else {
        final c = int.tryParse(_cost.text) ?? 0;
        _unit.text = c > 0 ? '${(c / n).round()}' : '';
      }
    });
  }

  /// The sums under the cost boxes: what one piece cost, what the delivery brings in when sold, and the profit.
  Widget _mathBox(BuildContext context) {
    final n = _received;
    final cost = _costVal;
    if (n <= 0 || cost <= 0) return const SizedBox.shrink();
    final p = widget.product;
    final per = p.priceQty > 0 ? p.priceQty : 1;
    final price = (_canPrice && !_byVariant) ? (int.tryParse(_price.text.trim()) ?? p.price) : p.price;
    double sell = 0;
    if (_byVariant) {
      for (final v in widget.variants) {
        sell += _variantQty(v.id) * _variantPrice(v) / per;
      }
    } else {
      sell = n * price / per;
    }
    String qtyText(double d) => d == d.roundToDouble() ? '${d.round()}' : d.toStringAsFixed(1);
    final profit = sell - cost;
    final good = profit >= 0;
    final pct = sell > 0 ? (profit / sell * 100).round() : 0;
    Widget line(String a, String b, {Color? c, bool bold = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(children: [
            Expanded(child: Text(a)),
            Text(b, style: TextStyle(fontWeight: bold ? FontWeight.w700 : null, color: c)),
          ]),
        );
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: (good ? Colors.green : Colors.red).withOpacity(.08),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(children: [
        line('In this delivery',
            _factor > 1 ? '${qtyText(n / _factor)} ${_selUnit.name}  (${fmtQty(n, p.baseUnit)})' : fmtQty(n, p.baseUnit)),
        line('Cost of one $_stockUnitName', fmtMoney((cost / (n / _factor)).round())),
        if (_factor > 1) line('Cost of one ${p.baseUnit}', fmtMoney((cost / n).round())),
        if (price > 0) ...[
          line('Worth when all sold', fmtMoney(sell.round())),
          line(good ? 'Profit' : 'Loss', '${fmtMoney(profit.abs().round())}  ($pct%)',
              c: good ? Colors.green.shade800 : Colors.red.shade700, bold: true),
        ],
      ]),
    );
  }

  /// Same amount in every size / colour box (e.g. 5 of each arrived).
  void _fillAll() {
    final n = int.tryParse(_fill.text.trim());
    if (n == null || n <= 0) return;
    for (final c in _vq.values) {
      c.text = '$n';
    }
    _syncCost();
  }

  Widget _variantRow(ProductVariant v) => Column(children: [
        _variantRowTop(v),
        if (_detail)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: moneyField(_vc[v.id]!, 'Cost of one $_stockUnitName', onChanged: (_) => _syncCost())),
              if (_canPrice) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: moneyField(_vp[v.id]!, 'Selling price (per ${widget.product.baseUnit})', onChanged: (_) => _syncCost()),
                ),
              ],
            ]),
          ),
      ]);

  Widget _variantRowTop(ProductVariant v) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(v.label, style: const TextStyle(fontWeight: FontWeight.w600)),
              Text('${context.tr('stock')}: ${fmtQty(v.stock, widget.product.baseUnit)}',
                  style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
            ]),
          ),
          SizedBox(
            width: 100,
            child: TextField(
              controller: _vq[v.id],
              autofocus: v.id == widget.focusVariantId,
              keyboardType: TextInputType.numberWithOptions(decimal: _factor > 1),
              decoration: deco(context.tr('var_received'), suffix: _selUnit.name),
              onChanged: (_) => _syncCost(),
            ),
          ),
        ]),
      );

  Future<void> _save() async {
    if (_saving) return;
    _saving = true;
    try {
      final vq = <String, int>{
        for (final v in widget.variants)
          if (_variantQty(v.id) > 0) v.id: _variantQty(v.id),
      };
      await Repo.stockIn(
        productId: widget.product.id,
        qty: _byVariant ? 0 : _qty,
        variantQtys: _byVariant ? vq : null,
        variantCosts: _perSize
            ? {
                for (final v in widget.variants)
                  if (_variantQty(v.id) > 0 && _variantCost(v) > 0) v.id: _variantCost(v),
              }
            : null,
        totalCost: _costVal,
        note: _note.text.trim().isEmpty ? null : _note.text.trim(),
        supplierId: _sup?.id,
        paidNow: _sup == null ? 0 : _paidVal,
        payMethod: _method,
        expiry: _expiry?.millisecondsSinceEpoch,
        by: context.me,
      );
      if (_canPrice) {
        // selling prices that changed with this delivery
        try {
          if (_byVariant) {
            final ch = <String, int>{};
            if (_detail) {
              for (final v in widget.variants) {
                final typed = int.tryParse((_vp[v.id]?.text ?? '').trim());
                if (typed != null && typed > 0 && typed != (v.price ?? widget.product.price)) ch[v.id] = typed;
              }
            }
            if (ch.isNotEmpty) await Repo.updatePricesAtStockIn(widget.product.id, variantPrices: ch, by: context.me);
          } else {
            final np = int.tryParse(_price.text.trim());
            final nw = int.tryParse(_wprice.text.trim());
            final pc = np != null && np > 0 && np != widget.product.price;
            final wc = context.app.sellsBoth && nw != null && nw != widget.product.wholesalePrice;
            if (pc || wc) {
              await Repo.updatePricesAtStockIn(widget.product.id,
                  price: pc ? np : null, wholesalePrice: wc ? nw : null, by: context.me);
            }
          }
        } catch (e) {
          if (mounted) toast(context, errMsg(context, e)); // the stock is saved; only the new price was not
        }
      }
      try {
        if (_queue) {
        if (_byVariant) {
          // one sticker for each piece that arrived, for each size / colour
          for (final e in vq.entries) {
            await Repo.queueLabels(widget.product.id, e.value.clamp(1, 600).toInt(), variantId: e.key);
          }
        } else {
          final n = int.tryParse(_labels.text) ?? _defaultLabels;
          if (n > 0) await Repo.queueLabels(widget.product.id, n);
        }
        }
      } catch (e) {
        // the stock is already saved; only the sticker queue failed, so do not let the user save again
        if (mounted) toast(context, errMsg(context, e));
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      _saving = false;
      if (mounted) toast(context, errMsg(context, e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final canLabel = context.me.has(Perm.editProducts) || context.me.has(Perm.stockIn);
    return SingleChildScrollView(
      padding: sheetPadding(context),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${t('stock_in')}: ${widget.product.name}', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 12),
        if (_byVariant) ...[
          Text(t('var_stock_in_hint'), style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
          const SizedBox(height: 8),
          if (widget.units.length > 1) ...[
            // the same carton / piece choice as for plain products: the boxes below are counted in this unit
            Wrap(spacing: 8, children: [
              for (final u in widget.units)
                ChoiceChip(
                  label: Text(u.name),
                  selected: _selUnit.name == u.name && _selUnit.baseQty == u.baseQty,
                  onSelected: (_) {
                    _sel = u;
                    _syncCost();
                  },
                ),
            ]),
            const SizedBox(height: 8),
          ],
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _detail,
            onChanged: (v) {
              _detail = v;
              _syncCost();
            },
            title: const Text('Different cost or price for each size / colour'),
            subtitle: const Text('Turn on when some sizes or colours cost you, or sell for, different amounts.'),
          ),
          Row(children: [
            SizedBox(
              width: 150,
              child: TextField(controller: _fill, keyboardType: TextInputType.number, decoration: deco('Same for all')),
            ),
            const SizedBox(width: 8),
            OutlinedButton(onPressed: _fillAll, child: const Text('Fill all')),
          ]),
          const SizedBox(height: 8),
          for (final v in widget.variants) _variantRow(v),
          if (_received > 0)
            Text('${t('total')}: ${fmtQty(_received, widget.product.baseUnit)}',
                style: const TextStyle(fontWeight: FontWeight.w700)),
        ] else ...[
          QtyInput(
            units: widget.units,
            initialUnit: widget.units.length - 1,
            onUnit: (u) => _sel = u,
            onChanged: (q) {
              _qty = q;
              _syncCost();
            },
          ),
          if (_qty > 0) Text(fmtQty(_qty, widget.product.baseUnit)),
        ],
        const SizedBox(height: 12),
        if (_perSize)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('Total cost: ${fmtMoney(_detailCost)}', style: const TextStyle(fontWeight: FontWeight.w700)),
          )
        else
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: moneyField(_unit, 'Cost of one $_stockUnitName', calc: true, onChanged: (_) {
              _unitMode = true;
              _syncCost();
            }),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: moneyField(_cost, t('cost_total'), calc: true, onChanged: (_) {
              _unitMode = false;
              _syncCost();
            }),
          ),
        ]),
        _mathBox(context),
        if (_canPrice && !_byVariant) ...[
          const SizedBox(height: 12),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: moneyField(
                _price,
                'Selling price (per ${widget.product.priceQty > 1 ? '${widget.product.priceQty} ' : ''}${widget.product.baseUnit})',
                onChanged: (_) => setState(() {}),
              ),
            ),
            if (context.app.sellsBoth) ...[
              const SizedBox(width: 8),
              Expanded(child: moneyField(_wprice, t('price_wholesale'))),
            ],
          ]),
        ],
        const SizedBox(height: 12),
        if (context.me.has(Perm.suppliers)) ...[
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.local_shipping),
            title: Text(_sup?.name ?? t('choose_supplier')),
            subtitle: Text(t('optional')),
            trailing: _sup == null
                ? const Icon(Icons.chevron_right)
                : IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => _sup = null)),
            onTap: () async {
              final s = await pickSupplier(context);
              if (s != null) setState(() => _sup = s);
            },
          ),
          if (_sup != null) ...[
            moneyField(_paid, t('paid_now'), calc: true, onChanged: (_) => setState(() {})),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setState(() => _paid.text = '$_costVal'),
                child: Text(t('pay_full')),
              ),
            ),
            if (_paidVal > 0)
              Wrap(spacing: 6, children: [
                for (final m in kPayMethods)
                  ChoiceChip(
                    label: Text(t('m_$m')),
                    selected: _method == m,
                    onSelected: (_) => setState(() => _method = m),
                  ),
              ]),
            if (_paidVal > _costVal) Text(t('pay_too_much'), style: const TextStyle(color: kDebt)),
          ],
          const SizedBox(height: 12),
        ],
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.event_busy),
          title: Text(_expiry == null ? t('expiry') : '${t('expiry')}: ${fmtDate(_expiry!.millisecondsSinceEpoch)}'),
          subtitle: Text(t('optional')),
          trailing: _expiry == null
              ? const Icon(Icons.chevron_right)
              : IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => _expiry = null)),
          onTap: _pickExpiry,
        ),
        TextField(controller: _note, decoration: deco(t('note'))),
        if (canLabel) ...[
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _queue,
            onChanged: (v) => setState(() => _queue = v ?? false),
            title: Text(t('queue_labels')),
          ),
          if (_queue && !_byVariant)
            TextField(
              controller: _labels,
              keyboardType: TextInputType.number,
              decoration: deco(t('labels_for_stock'), hint: '$_defaultLabels'),
            ),
        ],
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: (_received > 0 && _paidVal <= _costVal) ? _save : null,
            child: Padding(padding: const EdgeInsets.all(12), child: Text(t('save'))),
          ),
        ),
      ]),
    );
  }
}

class _CountSheet extends StatefulWidget {
  final Product product;
  final List<ProductUnit> units;
  const _CountSheet({required this.product, required this.units});
  @override
  State<_CountSheet> createState() => _CountSheetState();
}

class _CountSheetState extends State<_CountSheet> {
  bool _saving = false;
  int _actual = -1; // -1 = nothing typed yet
  final _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    _saving = true;
    try {
      await Repo.setStockCount(
        p: widget.product,
        actual: _actual,
        reason: _reason.text.trim().isEmpty ? null : _reason.text.trim(),
        by: context.me,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      _saving = false;
      if (mounted) toast(context, errMsg(context, e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final p = widget.product;
    return SingleChildScrollView(
      padding: sheetPadding(context),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${t('count_stock')}: ${p.name}', style: Theme.of(context).textTheme.titleLarge),
        Text('${t('stock')}: ${fmtQty(p.stock, p.baseUnit)}'),
        const SizedBox(height: 12),
        QtyInput(
          units: widget.units,
          label: t('actual_qty'),
          onChanged: (q) => setState(() => _actual = q),
        ),
        const SizedBox(height: 12),
        TextField(controller: _reason, decoration: deco(t('reason'))),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _actual >= 0 ? _save : null,
            child: Padding(padding: const EdgeInsets.all(12), child: Text(t('save'))),
          ),
        ),
      ]),
    );
  }
}

/// Every stock movement of one product: who added, sold, voided or adjusted it, and when.
class StockHistoryScreen extends StatefulWidget {
  final Product product;
  const StockHistoryScreen({super.key, required this.product});
  @override
  State<StockHistoryScreen> createState() => _StockHistoryScreenState();
}

class _StockHistoryScreenState extends State<StockHistoryScreen> {
  List<Map<String, Object?>> _rows = [];
  Set<String> _replaced = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await Repo.stockMoves(widget.product.id);
    final rep = await Repo.replacedEntryIds(widget.product.id);
    if (mounted) {
      setState(() {
        _rows = r;
        _replaced = rep;
      });
    }
  }

  Future<void> _cancel(Map<String, Object?> r) async {
    final p = widget.product;
    final q = fmtQty(r['qty'] as int, p.baseUnit);
    final ok = await confirmDialog(context, context.tr('cancel_entry'), body: context.tr('entry_cancel_q', {'q': q}));
    if (!ok || !mounted) return;
    try {
      await Repo.changeStockIn(moveId: r['id'] as String, by: context.me);
      if (mounted) toast(context, context.tr('entry_cancelled'));
      await _load();
    } catch (e) {
      if (mounted) toast(context, errMsg(context, e));
    }
  }

  Future<void> _correct(Map<String, Object?> r) async {
    final units = await Repo.unitsFor(widget.product);
    if (!mounted) return;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => StockCorrectSheet(product: widget.product, units: units, entry: r),
    );
    if (ok == true) {
      if (mounted) toast(context, context.tr('entry_saved'));
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final p = widget.product;
    final canFix = context.me.has(Perm.stockIn);
    return Scaffold(
      appBar: AppBar(title: Text('${t('history')}: ${p.name}')),
      body: _rows.isEmpty
          ? Center(child: Text(t('no_activity')))
          : ListView.builder(
              itemCount: _rows.length,
              itemBuilder: (_, i) {
                final r = _rows[i];
                final q = r['qty'] as int;
                final note = r['note'] as String?;
                final kind = r['kind'] as String;
                final replaced = kind == 'in' && _replaced.contains(r['id']);
                final style = replaced ? const TextStyle(decoration: TextDecoration.lineThrough) : null;
                return ListTile(
                  dense: true,
                  leading: Icon(q >= 0 ? Icons.south_west : Icons.north_east, color: q >= 0 ? kGreen : kDebt),
                  title: Text(
                      '${(r['variant_label'] as String?) == null ? '' : '${r['variant_label']} · '}'
                      '${t('mv_$kind')}: ${q >= 0 ? '+' : ''}${fmtQty(q, p.baseUnit)}',
                      style: style),
                  subtitle: Text(
                      '${fmtDateTime(r['created_at'] as int)} · ${r['who'] ?? ''}${note == null ? '' : ' · $note'}'
                      '${replaced ? ' · ${t('entry_replaced')}' : ''}'),
                  trailing: (kind == 'in' && !replaced && canFix)
                      ? PopupMenuButton<String>(
                          onSelected: (v) => v == 'fix' ? _correct(r) : _cancel(r),
                          itemBuilder: (_) => [
                            PopupMenuItem(value: 'fix', child: Text(t('correct_entry'))),
                            PopupMenuItem(value: 'cancel', child: Text(t('cancel_entry'))),
                          ],
                        )
                      : null,
                );
              },
            ),
    );
  }
}

/// Fix a wrong stock entry (amount, cost, expiry, note) without deleting the product.
class StockCorrectSheet extends StatefulWidget {
  final Product product;
  final List<ProductUnit> units;
  final Map<String, Object?> entry;
  const StockCorrectSheet({super.key, required this.product, required this.units, required this.entry});
  @override
  State<StockCorrectSheet> createState() => _StockCorrectSheetState();
}

class _StockCorrectSheetState extends State<StockCorrectSheet> {
  late int _qty = widget.entry['qty'] as int;
  late final _cost = TextEditingController(text: '${widget.entry['value']}');
  late final _note = TextEditingController(text: (widget.entry['note'] as String?) ?? '');
  late DateTime? _expiry = (widget.entry['expiry'] as int?) == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(widget.entry['expiry'] as int);
  bool _saving = false;

  @override
  void dispose() {
    _cost.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pickExpiry() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _expiry ?? now.add(const Duration(days: 90)),
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 10),
    );
    if (d != null) setState(() => _expiry = d);
  }

  Future<void> _save() async {
    if (_saving) return;
    _saving = true;
    try {
      await Repo.changeStockIn(
        moveId: widget.entry['id'] as String,
        newQty: _qty,
        newCost: int.tryParse(_cost.text) ?? 0,
        note: _note.text.trim().isEmpty ? null : _note.text.trim(),
        expiry: _expiry?.millisecondsSinceEpoch,
        by: context.me,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      _saving = false;
      if (mounted) toast(context, errMsg(context, e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return SingleChildScrollView(
      padding: sheetPadding(context),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${t('correct_entry')}: ${widget.product.name}', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 4),
        Text(t('entry_correct_hint'), style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
        const SizedBox(height: 12),
        QtyInput(
          units: widget.units,
          initialUnit: widget.units.length - 1,
          initialBase: widget.entry['qty'] as int,
          onChanged: (q) => setState(() => _qty = q),
        ),
        if (_qty > 0) Text(fmtQty(_qty, widget.product.baseUnit)),
        const SizedBox(height: 12),
        moneyField(_cost, t('cost_total')),
        const SizedBox(height: 12),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.event_busy),
          title: Text(_expiry == null ? t('expiry') : '${t('expiry')}: ${fmtDate(_expiry!.millisecondsSinceEpoch)}'),
          subtitle: Text(t('optional')),
          trailing: _expiry == null
              ? const Icon(Icons.chevron_right)
              : IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => _expiry = null)),
          onTap: _pickExpiry,
        ),
        TextField(controller: _note, decoration: deco(t('note'))),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _qty > 0 ? _save : null,
            child: Padding(padding: const EdgeInsets.all(12), child: Text(t('save'))),
          ),
        ),
      ]),
    );
  }
}
