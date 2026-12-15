import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import '../core/report_pdf.dart';
import '../core/util.dart';
import '../data/models.dart';
import '../data/repo.dart';
import 'common.dart';
import 'profit_screen.dart';
import 'receipt_view.dart';
import '../data/efris_repo.dart';

enum _Period { today, week, month }

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});
  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  _Period _p = _Period.today;
  Summary _cur = Summary();
  Summary _prev = Summary();
  List<Map<String, Object?>> _top = [];
  List<Product> _low = [];
  List<Map<String, Object?>> _sales = [];
  int _owed = 0;
  int _owedSup = 0;
  List<ExpiringLot> _exp = [];
  Map<String, int> _overdue = {};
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
    super.dispose();
  }

  int get _days => _p == _Period.today ? 1 : (_p == _Period.week ? 7 : 30);

  Future<void> _load() async {
    final seq = ++_seq;
    final now = DateTime.now();
    final today0 = DateTime(now.year, now.month, now.day);
    final start = today0.subtract(Duration(days: _days - 1));
    final end = today0.add(const Duration(days: 1));
    final prevStart = start.subtract(Duration(days: _days));
    final f = start.millisecondsSinceEpoch;
    final e = end.millisecondsSinceEpoch;
    final cur = await Repo.summary(f, e);
    final prev = await Repo.summary(prevStart.millisecondsSinceEpoch, f);
    final top = await Repo.topProducts(f, e);
    final all = await Repo.products();
    final sales = await Repo.recentSales(30);
    final owed = await Repo.totalOwed();
    final owedSup = await Repo.totalSupplierOwed();
    final exp = await Repo.expiringLots();
    final overdue = await Repo.overdue();
    if (!mounted || seq != _seq) return;
    setState(() {
      _cur = cur;
      _prev = prev;
      _top = top;
      _low = all.where((p) => p.low).toList();
      _sales = sales;
      _owed = owed;
      _owedSup = owedSup;
      _exp = exp;
      _overdue = overdue;
    });
  }

  String _summaryText() {
    final app = context.app;
    final b = StringBuffer();
    b.writeln('${app.shopName} - ${app.tr('reports')}');
    b.writeln('${fmtDateTime(nowMs())}');
    b.writeln('${app.tr('sales_total')}: ${fmtMoney(_cur.sales)} (${_cur.count})');
    if (_cur.discounts > 0) b.writeln('${app.tr('discounts_given')}: ${fmtMoney(_cur.discounts)}');
    if (app.sellsBoth) {
      b.writeln('${app.tr('retail_sales')}: ${fmtMoney(_cur.sales - _cur.wholesaleSales)}');
      b.writeln('${app.tr('ws_sales')}: ${fmtMoney(_cur.wholesaleSales)}');
    }
    if (app.user!.has(Perm.profit)) {
      b.writeln('${app.tr('gross_profit')}: ${fmtMoney(_cur.profit)}');
      b.writeln('${app.tr('expenses_total')}: ${fmtMoney(_cur.expenses)}');
      b.writeln('${app.tr('net_profit')}: ${fmtMoney(_cur.profit - _cur.expenses)}');
    }
    for (final m in kPayMethods) {
      final v = _cur.byMethod[m] ?? 0;
      if (v > 0) b.writeln('${app.tr('m_$m')}: ${fmtNum(v)}');
    }
    if (_cur.credit > 0) b.writeln('${app.tr('credit_given')}: ${fmtNum(_cur.credit)}');
    b.writeln('${app.tr('cash_net')}: ${fmtMoney(_cur.cashNet)}');
    b.writeln('${app.tr('total_owed')}: ${fmtMoney(_owed)}');
    b.writeln('${app.tr('owed_suppliers')}: ${fmtMoney(_owedSup)}');
    return b.toString();
  }

  String _periodLabel() {
    final t = context.tr;
    return _p == _Period.today ? t('today') : (_p == _Period.week ? t('days7') : t('days30'));
  }

  /// The same numbers as the screen, as a PDF to send on WhatsApp or print.
  Future<void> _sharePdf() async {
    final app = context.app;
    final tr = app.tr;
    final canProfit = app.user!.has(Perm.profit);
    final sections = <ReportSection>[
      ReportSection(tr('sales_total'), [
        [tr('sales_total'), fmtMoney(_cur.sales)],
        [tr('sales_count'), '${_cur.count}'],
        if (_cur.discounts > 0) [tr('discounts_given'), fmtMoney(_cur.discounts)],
        if (app.sellsBoth) [tr('retail_sales'), fmtMoney(_cur.sales - _cur.wholesaleSales)],
        if (app.sellsBoth) [tr('ws_sales'), fmtMoney(_cur.wholesaleSales)],
        if (canProfit) [tr('gross_profit'), fmtMoney(_cur.profit)],
        if (canProfit) [tr('expenses_total'), fmtMoney(_cur.expenses)],
        if (canProfit) [tr('net_profit'), fmtMoney(_cur.profit - _cur.expenses)],
      ]),
      ReportSection(tr('by_payment'), [
        for (final m in kPayMethods)
          if ((_cur.byMethod[m] ?? 0) > 0) [tr('m_$m'), fmtMoney(_cur.byMethod[m]!)],
        if (_cur.credit > 0) [tr('credit_given'), fmtMoney(_cur.credit)],
        if (_cur.debtCollected > 0) [tr('debt_collected'), fmtMoney(_cur.debtCollected)],
        if (_cur.ordersReceived > 0) [tr('order_payments_received'), fmtMoney(_cur.ordersReceived)],
        if (_cur.suppliersPaid > 0) [tr('paid_suppliers'), fmtMoney(_cur.suppliersPaid)],
        [tr('cash_net'), fmtMoney(_cur.cashNet)],
      ]),
      if (_top.isNotEmpty)
        ReportSection(tr('top_products'), [
          for (final r in _top)
            ['${r['name']} (${fmtQty(r['qty'] as int, r['base_unit'] as String)})', fmtMoney(r['revenue'] as int)],
        ]),
      if (_low.isNotEmpty)
        ReportSection(tr('low_stock'), [
          for (final p in _low) [p.name, fmtQty(p.stock, p.baseUnit)],
        ]),
      if (_exp.isNotEmpty)
        ReportSection(tr('expiring_soon'), [
          for (final l in _exp)
            ['${l.name} (${fmtQty(l.qty, l.baseUnit)})', fmtDate(l.expiry)],
        ]),
      ReportSection(tr('total_owed'), [
        [tr('total_owed'), fmtMoney(_owed)],
        if (_overdue.isNotEmpty) [tr('overdue_credit'), fmtMoney(_overdue.values.fold<int>(0, (a, b) => a + b))],
        if (app.user!.has(Perm.suppliers)) [tr('owed_suppliers'), fmtMoney(_owedSup)],
      ]),
    ];
    try {
      final bytes = await buildReportPdf(
        title: '${app.shopName} - ${tr('reports')}',
        subtitle: '${_periodLabel()} · ${fmtDateTime(nowMs())}',
        sections: sections,
      );
      await Printing.sharePdf(bytes: bytes, filename: 'Sseddume-report.pdf');
    } catch (e) {
      if (mounted) toast(context, errMsg(context, e));
    }
  }

  String _reorderText() {
    final app = context.app;
    final b = StringBuffer();
    b.writeln('${app.shopName} - ${app.tr('low_stock')}');
    for (final p in _low) {
      b.writeln('${p.name}: ${fmtQty(p.stock, p.baseUnit)}');
    }
    return b.toString();
  }

  Future<void> _void(String saleId) async {
    final fiscal = await EfrisRepo.fiscalRow(saleId);
    if (!mounted) return;
    if (fiscal?['efris_state'] == 'done') {
      // URA already has this sale: voiding it here does not undo it there.
      final ok = await confirmDialog(context, context.tr('void'), body: context.tr('void_fiscal_warn'));
      if (!ok || !mounted) return;
    }
    final reason = await askText(context, context.tr('void_reason'), label: context.tr('reason'));
    if (reason == null || reason.isEmpty || !mounted) return;
    try {
      await Repo.voidSale(saleId, reason, context.me);
    } catch (e) {
      if (mounted) toast(context, errMsg(context, e));
    }
  }

  Widget _card(String title, List<Widget> children) => Container(
        width: double.infinity,
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: panel(context), borderRadius: BorderRadius.circular(16)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          ...children,
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final me = context.me;
    final growth = _prev.sales == 0 ? null : ((_cur.sales - _prev.sales) * 100 / _prev.sales);
    return Scaffold(
      appBar: AppBar(
        title: Text(t('reports')),
        actions: [
          IconButton(
            tooltip: t('report_pdf'),
            icon: const Icon(Icons.picture_as_pdf),
            onPressed: _sharePdf,
          ),
          IconButton(
            tooltip: t('share_report'),
            icon: const Icon(Icons.share),
            onPressed: () => shareWhatsApp(_summaryText()),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: SegmentedButton<_Period>(
              segments: [
                ButtonSegment(value: _Period.today, label: Text(t('today'))),
                ButtonSegment(value: _Period.week, label: Text(t('days7'))),
                ButtonSegment(value: _Period.month, label: Text(t('days30'))),
              ],
              selected: {_p},
              onSelectionChanged: (s) {
                setState(() => _p = s.first);
                _load();
              },
            ),
          ),
          _card(t('sales_total'), [
            Text(fmtMoney(_cur.sales),
                style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: kGreen)),
            Text('${_cur.count} ${t('sales_count')}'),
            if (_cur.discounts > 0)
              Text('${t('discounts_given')}: ${fmtMoney(_cur.discounts)}', style: const TextStyle(color: kDebt)),
            if (context.app.sellsBoth)
              Text(
                  '${t('retail_sales')}: ${fmtMoney(_cur.sales - _cur.wholesaleSales)} · ${t('ws_sales')}: ${fmtMoney(_cur.wholesaleSales)}'),
            const SizedBox(height: 4),
            if (growth != null)
              Row(children: [
                Icon(growth >= 0 ? Icons.trending_up : Icons.trending_down,
                    color: growth >= 0 ? kGreen : kDebt),
                const SizedBox(width: 6),
                Text('${growth >= 0 ? '+' : ''}${growth.toStringAsFixed(0)}% ${t('vs_before')}',
                    style: TextStyle(color: growth >= 0 ? kGreen : kDebt, fontWeight: FontWeight.w700)),
              ])
            else
              Text(t('no_comparison')),
            if (me.has(Perm.profit)) ...[
              const Divider(height: 24),
              _row(t('gross_profit'), fmtMoney(_cur.profit)),
              if (_cur.orderCount > 0) _row(t('profit_special_orders'), fmtMoney(_cur.orderProfit)),
              _row(t('expenses_total'), fmtMoney(_cur.expenses), color: _cur.expenses > 0 ? kDebt : null),
              const SizedBox(height: 6),
              Text(t('net_profit')),
              Text(fmtMoney(_cur.profit - _cur.expenses),
                  style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      color: (_cur.profit - _cur.expenses) >= 0 ? kGreen : kDebt)),
              if (_cur.orderNoCost > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(t('cost_missing_n', {'n': '${_cur.orderNoCost}'}),
                      style: const TextStyle(color: Colors.orange, fontSize: 12)),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => Navigator.push(
                      context, MaterialPageRoute(builder: (_) => const ProfitByProductScreen())),
                  icon: const Icon(Icons.insights),
                  label: Text(t('profit_by_product')),
                ),
              ),
            ],
          ]),
          _card(t('by_payment'), [
            for (final m in kPayMethods)
              if ((_cur.byMethod[m] ?? 0) > 0) _row(t('m_$m'), fmtMoney(_cur.byMethod[m]!)),
            if (_cur.credit > 0) _row(t('credit_given'), fmtMoney(_cur.credit), color: kDebt),
            for (final m in kPayMethods)
              if ((_cur.debtByMethod[m] ?? 0) > 0)
                _row('${t('m_$m')} · ${t('debt_collected')}', fmtMoney(_cur.debtByMethod[m]!)),
            for (final m in kPayMethods)
              if ((_cur.orderByMethod[m] ?? 0) > 0)
                _row('${t('m_$m')} · ${t('order_payments_received')}', fmtMoney(_cur.orderByMethod[m]!)),
            for (final m in kPayMethods)
              if ((_cur.supplierByMethod[m] ?? 0) > 0)
                _row('${t('m_$m')} · ${t('paid_suppliers')}', fmtMoney(_cur.supplierByMethod[m]!)),
            if (_cur.sales == 0 &&
                _cur.debtCollected == 0 &&
                _cur.ordersReceived == 0 &&
                _cur.suppliersPaid == 0)
              Text(t('nothing_yet')),
          ]),
          _card(t('cash_net'), [
            Text(fmtMoney(_cur.cashNet),
                style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: _cur.cashNet >= 0 ? kGreen : kDebt)),
            Text(t('cash_net_hint'), style: TextStyle(color: Theme.of(context).hintColor)),
          ]),
          _card(t('top_products'), [
            for (final r in _top)
              _row('${r['name']}  (${fmtQty(r['qty'] as int, r['base_unit'] as String)})',
                  fmtMoney(r['revenue'] as int)),
            if (_top.isEmpty) Text(t('nothing_yet')),
          ]),
          _card(t('low_stock'), [
            for (final p in _low) _row(p.name, fmtQty(p.stock, p.baseUnit), color: kDebt),
            if (_low.isEmpty) Text(t('stock_ok')),
            if (_low.isNotEmpty)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => shareWhatsApp(_reorderText()),
                  icon: const Icon(Icons.send),
                  label: Text(t('share_reorder')),
                ),
              ),
          ]),
          if (_exp.isNotEmpty)
            _card(t('expiring_soon'), [
              for (final l in _exp.take(10))
                _row('${l.name} (${fmtQty(l.qty, l.baseUnit)})',
                    l.expiry < nowMs() ? t('expired_tag') : fmtDate(l.expiry),
                    color: l.expiry < nowMs() ? kDebt : null),
            ]),
          if (_overdue.isNotEmpty)
            _card(t('overdue_credit'), [
              Text(fmtMoney(_overdue.values.fold<int>(0, (a, b) => a + b)),
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: kDebt)),
              Text('${_overdue.length} ${t('customers')}'),
            ]),
          _card(t('total_owed'), [
            Text(fmtMoney(_owed),
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: _owed > 0 ? kDebt : kGreen)),
          ]),
          if (me.has(Perm.suppliers))
            _card(t('owed_suppliers'), [
              Text(fmtMoney(_owedSup),
                  style: TextStyle(
                      fontSize: 20, fontWeight: FontWeight.w800, color: _owedSup > 0 ? kDebt : kGreen)),
            ]),
          _card(t('recent_sales'), [
            for (final s in _sales)
              ListTile(
                contentPadding: EdgeInsets.zero,
                onTap: () => showSaleReceipt(context, s),
                title: Text(fmtMoney(s['total'] as int),
                    style: TextStyle(
                        decoration: s['status'] == 'void' ? TextDecoration.lineThrough : null)),
                subtitle: Text(
                    '${fmtDateTime(s['created_at'] as int)} · ${s['cashier'] ?? ''}${s['customer'] == null ? '' : ' · ${s['customer']}'}'),
                trailing: s['status'] == 'void'
                    ? Text(t('voided'), style: const TextStyle(color: kDebt))
                    : (me.has(Perm.voidSale)
                        ? IconButton(
                            icon: const Icon(Icons.undo),
                            tooltip: t('void'),
                            onPressed: () => _void(s['id'] as String),
                          )
                        : null),
              ),
          ]),
          const SizedBox(height: 24),
        ]),
      ),
    );
  }

  Widget _row(String a, String b, {Color? color}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Expanded(child: Text(a)),
          Text(b, style: TextStyle(fontWeight: FontWeight.w700, color: color)),
        ]),
      );
}
