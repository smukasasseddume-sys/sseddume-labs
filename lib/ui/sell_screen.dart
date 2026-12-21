import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import '../cloud/sync_engine.dart';
import '../cloud/efris.dart';
import '../core/receipt.dart';
import '../core/receipt_printer.dart';
import '../core/scan_keys.dart';
import '../core/util.dart';
import '../data/models.dart';
import '../data/repo.dart';
import 'common.dart';
import 'cloud_screens.dart';
import 'customers_screen.dart';
import 'discount_dialog.dart';
import 'drawer_actions.dart';
import 'printer_settings.dart';
import 'products_screen.dart';
import 'receipt_view.dart';
import 'sales_screen.dart';
import 'scan_page.dart';
import 'variants_screen.dart';

class SellScreen extends StatefulWidget {
  const SellScreen({super.key});
  @override
  State<SellScreen> createState() => _SellScreenState();
}

class _SellScreenState extends State<SellScreen> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  ScanKeys? _keys;
  String _lastCode = '';
  DateTime _lastCodeAt = DateTime(2000);
  final List<SaleLine> _cart = [];

  /// Retail / wholesale switch (only for shops that sell both). It goes back to retail after each sale.
  bool _wholesale = false;
  bool get _tierWholesale => context.app.sellsBoth && _wholesale;

  /// 'retail' or 'wholesale': what the sale being made is recorded as.
  String get _saleType => context.app.priceMode == 'both' ? (_wholesale ? 'wholesale' : 'retail') : context.app.priceMode;

  /// The product priced for the current sale type.
  Product _priced(Product p) => p.atTier(_tierWholesale);

  /// Switching retail <-> wholesale re-prices everything already in the cart (discounts are cleared).
  void _setWholesale(bool w) {
    if (w == _wholesale) return;
    final rounding = context.app.rounding;
    var cleared = false;
    setState(() {
      _wholesale = w;
      for (final l in _cart) {
        if (l.discount > 0) cleared = true;
        l.product = l.product.atTier(context.app.sellsBoth && w);
        l.setList(lineTotal(l.qty, l.product.price, l.product.priceQty, rounding));
      }
    });
    if (cleared) toast(context, context.tr('ws_discount_cleared'));
  }
  List<Product> _results = [];
  Product? _pending;
  bool _checkingOut = false;
  int _findSeq = 0;
  Summary? _today;
  int _owed = 0;
  int _openOrders = 0;
  int _lowCount = 0;

  int get _total => _cart.fold<int>(0, (s, l) => s + l.total);

  @override
  void initState() {
    super.initState();
    DataBus.i.addListener(_loadKpis);
    _loadKpis();
    if (Platform.isWindows) {
      _keys = ScanKeys(active: _screenActive, onScan: _onBurst)..start();
    }
  }

  @override
  void dispose() {
    _keys?.stop();
    DataBus.i.removeListener(_loadKpis);
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  /// True only while this screen is on top (not while a pop-up or another page is open,
  /// and not while it sits hidden behind another tab).
  bool _screenActive() =>
      mounted && TickerMode.of(context) && (ModalRoute.of(context)?.isCurrent ?? false);

  void _focusSearch() {
    if (!Platform.isWindows) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  /// Today's numbers (owner / managers) and the low-stock warning (anyone who can add stock).
  Future<void> _loadKpis() async {
    final me = context.me;
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    Summary? today;
    var owed = 0, orders = 0, low = 0;
    if (me.has(Perm.reports)) {
      today = await Repo.summary(day.millisecondsSinceEpoch, day.add(const Duration(days: 1)).millisecondsSinceEpoch);
      owed = await Repo.totalOwed();
      orders = (await Repo.orders()).where((o) => o.isOpen || o.status == 'ready').length;
    }
    if (me.has(Perm.stockIn)) {
      low = (await Repo.products()).where((p) => p.low).length;
    }
    if (!mounted) return;
    setState(() {
      _today = today;
      _owed = owed;
      _openOrders = orders;
      _lowCount = low;
    });
  }

  Future<void> _find(String q) async {
    if (q.trim().isEmpty) {
      _findSeq++;
      setState(() => _results = []);
      return;
    }
    final seq = ++_findSeq;
    final r = await Repo.products(q: q);
    if (mounted && seq == _findSeq) setState(() => _results = r);
  }

  /// Pieces with no special units go straight into the cart (+1 per scan).
  bool _isSimple(Product p, List<ProductUnit> units) => isCountUnit(p.baseUnit) && units.length == 1;

  void _bump(Product picked) {
    final p = _priced(picked);
    final rounding = context.app.rounding;
    setState(() {
      final i = _cart.indexWhere((l) => l.product.id == p.id && l.product.variantId == p.variantId);
      if (i >= 0) {
        _cart[i].qty += 1;
        _cart[i].setList(lineTotal(_cart[i].qty, p.price, p.priceQty, rounding)); // clears a discount
      } else {
        _cart.add(SaleLine(p, 1, lineTotal(1, p.price, p.priceQty, rounding), simple: true));
      }
    });
  }

  void _step(int i, int d) {
    final l = _cart[i];
    final n = l.qty + d;
    final rounding = context.app.rounding;
    setState(() {
      if (n <= 0) {
        _cart.removeAt(i);
      } else {
        l.qty = n;
        l.setList(lineTotal(n, l.product.price, l.product.priceQty, rounding)); // clears a discount
      }
    });
  }

  int _qtyInCart(Product p) {
    final i = _cart.indexWhere((l) => l.product.id == p.id && l.product.variantId == p.variantId);
    return i < 0 ? 0 : _cart[i].qty;
  }

  Future<void> _addProduct(Product picked) async {
    var p = picked;
    if (p.hasVariants && p.variantId == null) {
      // sizes / styles / colours: ask which one the customer takes
      final v = await pickVariant(context, p, wholesale: _tierWholesale);
      if (v == null || !mounted) return;
      p = p.withVariant(v);
    }
    p = _priced(p);
    final units = await Repo.unitsFor(p);
    if (!mounted) return;
    if (_isSimple(p, units)) {
      _bump(p);
    } else {
      final expired = await Repo.expiringLots(withinDays: 0, productId: p.id);
      if (!mounted) return;
      final line = await showModalBottomSheet<SaleLine>(
        context: context,
        isScrollControlled: true,
        builder: (_) => SaleQtySheet(
          product: p,
          units: units,
          rounding: context.app.rounding,
          hasExpired: expired.isNotEmpty,
        ),
      );
      if (line != null) {
        if (line.quickCash) {
          await _quickSale(line);
        } else {
          setState(() => _cart.add(line));
        }
      }
    }
    _search.clear();
    setState(() => _results = []);
  }

  Future<void> _scan() async {
    _pending = null;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ScanPage(title: context.tr('scan'), onCode: _onCode)),
    );
    final p = _pending;
    _pending = null;
    if (p != null && mounted) await _addProduct(p);
  }

  Future<ScanReply> _onCode(String code) async {
    final unknown = '${context.tr('unknown_code')}: $code';
    final hit = await Repo.lookupCode(code);
    if (hit == null) return ScanReply(unknown);
    final p = _priced(hit.forSale); // a variant's label gives that exact size / colour
    if (p.hasVariants && p.variantId == null) {
      // the code of the whole product: close the scanner, then ask which size / colour
      _pending = p;
      return ScanReply(p.name, close: true);
    }
    final units = await Repo.unitsFor(p);
    if (_isSimple(p, units)) {
      _bump(p);
      return ScanReply('${p.name}  ×${_qtyInCart(p)}');
    }
    _pending = p;
    return ScanReply(p.name, close: true);
  }

  // ---- Windows: USB scanner and typed codes ----

  /// A scanner burst was recognised by speed.
  void _onBurst(String code) {
    _findSeq++;
    _search.clear();
    if (_results.isNotEmpty) setState(() => _results = []);
    _handleCode(code, fuzzy: false);
  }

  /// Enter pressed in the search box (typed code or name).
  Future<void> _submitSearch(String raw) async {
    if (raw.trim().isEmpty) {
      _focusSearch();
      return;
    }
    await _handleCode(raw, fuzzy: true);
  }

  Future<void> _handleCode(String raw, {required bool fuzzy}) async {
    final code = raw.trim();
    if (code.isEmpty) return;
    final now = DateTime.now();
    // The same scan can arrive twice (speed detector + Enter key): count it once.
    if (code == _lastCode && now.difference(_lastCodeAt) < const Duration(milliseconds: 400)) {
      return;
    }
    _lastCode = code;
    _lastCodeAt = now;

    var p = (await Repo.lookupCode(code))?.forSale;
    List<Product> found = const [];
    if (p == null && fuzzy) {
      found = await Repo.products(q: code);
      if (found.length == 1) p = found.first;
    }
    if (!mounted) return;
    if (p != null) {
      await _addProduct(p);
    } else if (!(fuzzy && found.isNotEmpty)) {
      toast(context, '${context.tr('unknown_code')}: $code');
    }
    _focusSearch();
  }

  String _receipt(List<SaleLine> lines, int total, List<PaymentInput> pays, int credit, String? customer,
      [FiscalInfo? fiscal, bool wholesale = false]) {
    final paid = <String, int>{};
    for (final p in pays) {
      paid[p.method] = (paid[p.method] ?? 0) + p.amount;
    }
    return buildReceipt(
      context.app,
      at: nowMs(),
      lines: [
        for (final l in lines)
          ReceiptLine(l.product.name, fmtQty(l.qty, l.product.baseUnit), l.total, l.product.taxCat, l.discount),
      ],
      total: total,
      paid: paid,
      credit: credit,
      customer: customer,
      cashier: context.me.displayName,
      fiscal: fiscal,
      tin: context.app.efrisTin,
      wholesale: wholesale,
    );
  }

  /// Reasons typed in the discount windows for the sale being built (written to the activity log).
  final List<String> _discNotes = [];

  void _addNote(String n) {
    if (n.isNotEmpty && !_discNotes.contains(n)) _discNotes.add(n);
  }

  Future<void> _lineDiscount(int i) async {
    final l = _cart[i];
    final c = await showDiscountDialog(
      context,
      title: '${context.tr('discount')}: ${l.product.name}',
      full: l.listTotal,
      current: l.discount,
    );
    if (c == null || !mounted) return;
    setState(() => l.setDiscount(c.discount));
    _addNote(c.note);
  }

  Future<void> _checkout() async {
    if (_cart.isEmpty || _checkingOut) return;
    _checkingOut = true;
    try {
      await _doCheckout();
    } finally {
      _checkingOut = false;
    }
  }

  Future<void> _doCheckout() async {
    await Sync.i.refreshPeople(); // a suspension or a changed permission must stop this sale
    if (!mounted || context.app.user?.has(Perm.sell) != true) return;
    final res = await showModalBottomSheet<CheckoutResult>(
      context: context,
      isScrollControlled: true,
      builder: (_) => CheckoutSheet(total: _total, canDiscount: context.me.has(Perm.discount)),
    );
    if (res == null || !mounted) return;
    // Work on copies: a sale that fails (e.g. credit limit) must leave the cart as it was.
    final lines = [for (final l in _cart) l.clone()];
    if (res.discount > 0 && spreadDiscount(lines, res.discount) != res.discount) {
      toast(context, context.tr('discount_too_big'));
      return;
    }
    _addNote(res.discountNote);
    await _completeSale(lines, res, clearCart: true);
  }

  /// "Sell now (cash)": one item, paid in cash, done in a single tap.
  Future<void> _quickSale(SaleLine line) async {
    if (_checkingOut) return;
    _checkingOut = true;
    try {
      await _completeSale(
        [line],
        CheckoutResult(payments: [PaymentInput('cash', line.total)]),
        clearCart: false,
      );
    } finally {
      _checkingOut = false;
    }
  }

  /// Sends the sale to URA while a small "please wait" shows. Never longer than ~20 seconds: a sale that
  /// URA has not answered by then is printed as "fiscal receipt pending" and sent again automatically.
  Future<FiscalInfo> _fiscalise(String saleId) async {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(children: [
            const SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3)),
            const SizedBox(width: 16),
            Expanded(child: Text(ctx.tr('fiscal_sending'))),
          ]),
        ),
      ),
    );
    FiscalInfo f;
    try {
      f = await Efris.submit(saleId).timeout(
        const Duration(seconds: 20),
        onTimeout: () => const FiscalInfo(state: 'pending', error: 'URA is slow'),
      );
    } catch (_) {
      f = const FiscalInfo(state: 'pending');
    }
    if (mounted) Navigator.of(context, rootNavigator: true).pop();
    return f;
  }

  Future<void> _completeSale(List<SaleLine> lines, CheckoutResult res, {required bool clearCart}) async {
    final total = lines.fold<int>(0, (s, l) => s + l.total);
    final paid = res.payments.fold<int>(0, (s, p) => s + p.amount);
    final saleType = _saleType; // read now: the switch goes back to retail once the sale is done
    var saleId = '';
    try {
      saleId = await Repo.createSale(
        lines: lines,
        payments: res.payments,
        customerId: res.customerId,
        dueAt: res.dueAt,
        discountNote: _discNotes.join('; '),
        saleType: saleType,
        user: context.me,
      );
    } catch (e) {
      if (mounted) toast(context, errMsg(context, e));
      return;
    }
    if (!mounted) return;
    _discNotes.clear();
    if (clearCart) {
      setState(() {
        _cart.clear();
        _wholesale = false;
      });
    }

    // 1. The drawer opens first, so the cashier can give change at once (it does not wait for URA or the printer).
    if (Platform.isWindows) {
      final hasCash = res.payments.any((p) => p.method == 'cash' && p.amount > 0);
      ReceiptPrinter.drawerForSale(hasCash: hasCash).then((err) {
        if (err != null && mounted) toast(context, err);
      });
    }

    // 2. Fiscal receipt from URA (when the shop has EFRIS on).
    FiscalInfo? fiscal;
    if (context.app.efrisOn) {
      fiscal = await _fiscalise(saleId);
      if (!mounted) return;
    }

    // 3. The receipt.
    final text = _receipt(lines, total, res.payments, total - paid, res.customerName, fiscal,
        saleType == 'wholesale' && context.app.sellsBoth);
    final qr = (fiscal != null && fiscal.done) ? fiscal.qr : null;
    if (Platform.isWindows) {
      // Print in the background so the screen does not wait for the printer.
      ReceiptPrinter.autoPrint(text, qr: qr).then((err) {
        if (err != null && mounted) toast(context, err);
      });
    }
    await showReceiptDialog(context, text, titleKey: 'sale_done', qr: qr);
    _focusSearch();
  }

  Widget _kpi(String label, String value, {Color? color}) => Container(
        width: 150,
        margin: const EdgeInsets.only(right: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: panel(context), borderRadius: BorderRadius.circular(14)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
          const SizedBox(height: 2),
          Text(value, style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16, color: color)),
        ]),
      );

  /// Under a cart line: the +/- buttons (simple items) or the quantity, and the discount when there is one.
  Widget _cartSub(int i) {
    final l = _cart[i];
    final base = l.simple
        ? Row(children: [
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.remove_circle_outline),
              onPressed: () => _step(i, -1),
            ),
            Text('${l.qty}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.add_circle_outline),
              onPressed: () => _step(i, 1),
            ),
          ])
        : Text(fmtQty(l.qty, l.product.baseUnit));
    if (l.discount <= 0) return base;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      base,
      Text('${context.tr('discount')}: -${fmtNum(l.discount)} (${fmtNum(l.listTotal)} → ${fmtNum(l.total)})',
          style: const TextStyle(color: kDebt, fontSize: 12, fontWeight: FontWeight.w600)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return Scaffold(
      appBar: AppBar(
        title: Text(t('sell')),
        actions: [
          const SyncBadge(),
          if (Platform.isWindows)
            IconButton(
              tooltip: t('open_drawer'),
              icon: const Icon(Icons.point_of_sale),
              onPressed: () => openDrawerNoSale(context),
            ),
          if (Platform.isWindows)
            IconButton(
              tooltip: 'Receipt printer',
              icon: const Icon(Icons.print),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const PrinterSettingsScreen()),
              ),
            ),
          IconButton(
            tooltip: t('receipts'),
            icon: const Icon(Icons.receipt_long),
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SalesScreen())),
          ),
        ],
      ),
      body: Column(children: [
        if (_today != null)
          SizedBox(
            height: 84,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(12, 10, 4, 0),
              children: [
                _kpi(t('today_sales'), fmtMoney(_today!.sales)),
                if (context.me.has(Perm.profit))
                  _kpi(t('net_profit'), fmtMoney(_today!.profit - _today!.expenses),
                      color: (_today!.profit - _today!.expenses) >= 0 ? kGreen : kDebt),
                _kpi(t('total_owed'), fmtMoney(_owed), color: _owed > 0 ? kDebt : null),
                _kpi(t('orders_open'), '$_openOrders'),
              ],
            ),
          ),
        if (_lowCount > 0)
          Container(
            margin: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.errorContainer,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(children: [
              Icon(Icons.warning_amber, color: Theme.of(context).colorScheme.onErrorContainer),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  t('low_banner', {'n': '$_lowCount'}),
                  style: TextStyle(color: Theme.of(context).colorScheme.onErrorContainer),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const ProductsScreen(initialFilter: 2)),
                ),
                child: Text(t('restock')),
              ),
            ]),
          ),
        if (context.app.sellsBoth)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<bool>(
                segments: [
                  ButtonSegment<bool>(
                      value: false, label: Text(t('pm_retail')), icon: const Icon(Icons.storefront_outlined)),
                  ButtonSegment<bool>(
                      value: true, label: Text(t('pm_wholesale')), icon: const Icon(Icons.inventory_2_outlined)),
                ],
                selected: {_wholesale},
                showSelectedIcon: false,
                onSelectionChanged: (s) => _setWholesale(s.first),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            Expanded(
              child: TextField(
                controller: _search,
                focusNode: _searchFocus,
                autofocus: Platform.isWindows,
                decoration: deco(t('search_hint'), icon: Icons.search),
                onChanged: _find,
                onSubmitted: Platform.isWindows ? _submitSearch : null,
              ),
            ),
            if (!Platform.isWindows) ...[
              const SizedBox(width: 8),
              IconButton.filled(
                onPressed: _scan,
                icon: const Icon(Icons.qr_code_scanner),
                tooltip: t('scan'),
              ),
            ],
          ]),
        ),
        Expanded(
          child: _results.isNotEmpty
              ? ListView.builder(
                  itemCount: _results.length,
                  itemBuilder: (_, i) {
                    final p = _results[i];
                    return ListTile(
                      title: Text(p.name),
                      subtitle: Text(p.hasVariants
                          ? '${_priced(p).priceLabel} · ${t('var_count', {'n': '${p.variantCount}'})}'
                          : _priced(p).priceLabel),
                      trailing: Text(p.isService ? t('service') : fmtQty(p.stock, p.baseUnit)),
                      onTap: () => _addProduct(p),
                    );
                  })
              : _cart.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Text(t('cart_empty'), textAlign: TextAlign.center),
                      ),
                    )
                  : ListView(children: [
                      for (var i = 0; i < _cart.length; i++)
                        ListTile(
                          title: Text(_cart[i].product.name),
                          subtitle: _cartSub(i),
                          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                            Text(fmtNum(_cart[i].total),
                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                            if (context.me.has(Perm.discount) && _cart[i].listTotal > 1)
                              IconButton(
                                tooltip: t('discount'),
                                icon: Icon(Icons.percent,
                                    color: _cart[i].discount > 0 ? kDebt : null),
                                onPressed: () => _lineDiscount(i),
                              ),
                            IconButton(
                              icon: const Icon(Icons.close),
                              onPressed: () => setState(() => _cart.removeAt(i)),
                            ),
                          ]),
                        ),
                    ]),
        ),
        SafeArea(
          top: false,
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            decoration: BoxDecoration(color: panel(context)),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(t('total')),
                  Text(fmtMoney(_total),
                      style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: kGreen)),
                ]),
              ),
              FilledButton(
                onPressed: _cart.isEmpty ? null : _checkout,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  child: Text(t('charge')),
                ),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// Pick how much to sell: by quantity (10 g, 2 kg...) or by money ("2,000 worth").
class SaleQtySheet extends StatefulWidget {
  final Product product;
  final List<ProductUnit> units;
  final int rounding;
  final bool hasExpired;
  const SaleQtySheet({
    super.key,
    required this.product,
    required this.units,
    required this.rounding,
    this.hasExpired = false,
  });
  @override
  State<SaleQtySheet> createState() => _SaleQtySheetState();
}

class _SaleQtySheetState extends State<SaleQtySheet> {
  bool _byMoney = false;
  int _qty = 0;
  final _money = TextEditingController();

  @override
  void dispose() {
    _money.dispose();
    super.dispose();
  }

  int get _moneyVal => int.tryParse(_money.text) ?? 0;
  Product get _p => widget.product;
  int get _finalQty => _byMoney ? qtyForMoney(_moneyVal, _p.price, _p.priceQty) : _qty;
  int get _finalTotal =>
      _byMoney ? _moneyVal : lineTotal(_qty, _p.price, _p.priceQty, widget.rounding);
  List<int> get _quick => _p.baseUnit == 'g'
      ? const [10, 50, 100, 250, 500]
      : (_p.baseUnit == 'ml' ? const [50, 100, 250, 500] : const <int>[]);
  bool get _blocked => context.app.blockOversell && !_p.isService && _finalQty > _p.stock;
  bool get _ok => _finalQty > 0 && _finalTotal > 0 && !_blocked;

  void _done({required bool quick}) {
    final line = SaleLine(_p, _finalQty, _finalTotal);
    line.quickCash = quick;
    Navigator.pop(context, line);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return SingleChildScrollView(
      padding: sheetPadding(context),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(_p.name, style: Theme.of(context).textTheme.titleLarge),
        Text(_p.priceLabel),
        const SizedBox(height: 12),
        SegmentedButton<bool>(
          segments: [
            ButtonSegment(value: false, label: Text(t('by_qty'))),
            ButtonSegment(value: true, label: Text(t('by_money'))),
          ],
          selected: {_byMoney},
          onSelectionChanged: (s) => setState(() => _byMoney = s.first),
        ),
        const SizedBox(height: 12),
        if (_byMoney)
          moneyField(_money, t('amount_ugx'), autofocus: true, onChanged: (_) => setState(() {}))
        else
          QtyInput(units: widget.units, quick: _quick, onChanged: (q) => setState(() => _qty = q)),
        const SizedBox(height: 12),
        if (_finalQty > 0)
          Text(
            '${t('give')}: ${fmtQty(_finalQty, _p.baseUnit)}  →  ${fmtMoney(_finalTotal)}',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: kGreen),
          ),
        if (!_p.isService && _finalQty > _p.stock)
          Text(
            _blocked ? t('insufficient_stock') : t('low_stock_warn', {'q': fmtQty(_p.stock, _p.baseUnit)}),
            style: const TextStyle(color: kDebt),
          ),
        if (widget.hasExpired) Text(t('has_expired'), style: const TextStyle(color: kDebt, fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: OutlinedButton(onPressed: () => Navigator.pop(context), child: Text(t('cancel'))),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: FilledButton(
              onPressed: _ok ? () => _done(quick: false) : null,
              child: Text(t('add_to_cart')),
            ),
          ),
        ]),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: FilledButton.tonalIcon(
            onPressed: _ok ? () => _done(quick: true) : null,
            icon: const Icon(Icons.bolt),
            label: Text(t('sell_now')),
          ),
        ),
      ]),
    );
  }
}

class CheckoutResult {
  final List<PaymentInput> payments;
  final String? customerId, customerName;
  final int? dueAt;

  /// Whole-sale discount in UGX (already taken off what was paid) and the reason typed for it.
  final int discount;
  final String discountNote;
  const CheckoutResult({
    required this.payments,
    this.customerId,
    this.customerName,
    this.dueAt,
    this.discount = 0,
    this.discountNote = '',
  });
}

/// Split a sale across Cash / MTN MoMo / Airtel Money / Bank; whatever is left goes on credit.
class CheckoutSheet extends StatefulWidget {
  final int total;

  /// The person may give a discount on the whole sale.
  final bool canDiscount;
  const CheckoutSheet({super.key, required this.total, this.canDiscount = false});
  @override
  State<CheckoutSheet> createState() => _CheckoutSheetState();
}

class _CheckoutSheetState extends State<CheckoutSheet> {
  final Map<String, TextEditingController> _c = {
    for (final m in kPayMethods) m: TextEditingController(),
  };
  final _ref = TextEditingController();
  Customer? _cust;
  DateTime? _due;
  int _discount = 0;
  String _discNote = '';

  /// What is left to pay after the whole-sale discount.
  int get _total => widget.total - _discount;

  Future<void> _askDiscount() async {
    final c = await showDiscountDialog(
      context,
      title: context.tr('discount_sale'),
      full: widget.total,
      current: _discount,
      note: _discNote,
    );
    if (c == null || !mounted) return;
    setState(() {
      _discount = c.discount;
      _discNote = c.note;
      // the amount to pay changed: start the payment again with everything in cash
      for (final k in kPayMethods) {
        _c[k]!.text = '';
      }
      _c['cash']!.text = _total.toString();
    });
  }

  @override
  void initState() {
    super.initState();
    _c['cash']!.text = widget.total.toString();
  }

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    _ref.dispose();
    super.dispose();
  }

  int _amt(String m) => int.tryParse(_c[m]!.text) ?? 0;
  int get _paid => kPayMethods.fold<int>(0, (s, m) => s + _amt(m));
  int get _credit => _total - _paid;
  bool get _valid => _credit >= 0 && (_credit == 0 || _cust != null);
  bool get _needsRef => kPayMethods.any((m) => m != 'cash' && _amt(m) > 0);

  void _all(String m) {
    setState(() {
      for (final k in kPayMethods) {
        _c[k]!.text = '';
      }
      if (m != 'credit') _c[m]!.text = _total.toString();
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return SingleChildScrollView(
      padding: sheetPadding(context),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(t('total'), style: Theme.of(context).textTheme.titleMedium),
          Text(fmtMoney(_total),
              style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: kGreen)),
        ]),
        if (widget.canDiscount && widget.total > 1)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _askDiscount,
              icon: const Icon(Icons.percent),
              label: Text(_discount > 0
                  ? '${t('discount')}: -${fmtNum(_discount)} (${fmtNum(widget.total)})'
                  : t('add_discount')),
            ),
          ),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 4, children: [
          for (final m in [...kPayMethods, 'credit'])
            ActionChip(label: Text(t('m_$m')), onPressed: () => _all(m)),
        ]),
        const SizedBox(height: 10),
        for (final m in kPayMethods)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: moneyField(_c[m]!, t('m_$m'), onChanged: (_) => setState(() {})),
          ),
        if (_needsRef) TextField(controller: _ref, decoration: deco(t('reference'))),
        if (_credit > 0)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('${t('m_credit')}: ${fmtMoney(_credit)}',
                style: const TextStyle(color: kDebt, fontWeight: FontWeight.w700)),
            subtitle: Text(_cust?.name ?? t('choose_customer')),
            trailing: const Icon(Icons.person_search),
            onTap: () async {
              final c = await pickCustomer(context);
              if (c != null) setState(() => _cust = c);
            },
          ),
        if (_credit > 0)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.event),
            title: Text(_due == null ? t('due_date_optional') : '${t('due_date_optional')}: ${fmtDate(_due!.millisecondsSinceEpoch)}'),
            trailing: _due == null
                ? const Icon(Icons.chevron_right)
                : IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => _due = null)),
            onTap: () async {
              final now = DateTime.now();
              final d = await showDatePicker(
                context: context,
                initialDate: _due ?? now.add(const Duration(days: 7)),
                firstDate: now,
                lastDate: now.add(const Duration(days: 365)),
              );
              if (d != null) setState(() => _due = d);
            },
          ),
        if (_credit < 0) Text(t('pay_too_much'), style: const TextStyle(color: kDebt)),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _valid
                ? () {
                    final ref = _ref.text.trim().isEmpty ? null : _ref.text.trim();
                    Navigator.pop(
                      context,
                      CheckoutResult(
                        payments: [
                          for (final m in kPayMethods)
                            if (_amt(m) > 0) PaymentInput(m, _amt(m), m == 'cash' ? null : ref),
                        ],
                        customerId: _credit > 0 ? _cust?.id : null,
                        customerName: _credit > 0 ? _cust?.name : null,
                        dueAt: _credit > 0 && _due != null
                            ? DateTime(_due!.year, _due!.month, _due!.day, 23, 59).millisecondsSinceEpoch
                            : null,
                        discount: _discount,
                        discountNote: _discNote,
                      ),
                    );
                  }
                : null,
            child: Padding(padding: const EdgeInsets.all(12), child: Text(t('confirm_sale'))),
          ),
        ),
      ]),
    );
  }
}
