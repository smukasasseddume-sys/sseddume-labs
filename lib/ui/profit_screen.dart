import 'package:flutter/material.dart';
import '../core/util.dart';
import '../data/models.dart';
import '../data/repo.dart';
import 'common.dart';

enum _Range { today, week, month, year, all }

enum _Sort { profit, margin, qty, loss }

class _Row {
  final String name, unit;
  final int qty, revenue, cost, noCost;
  final bool special;
  const _Row(this.name, this.unit, this.qty, this.revenue, this.cost, this.special, this.noCost);
  int get profit => revenue - cost;
  double get margin => revenue > 0 ? profit * 100 / revenue : 0;
}

/// Profit for every product: items sold from stock and special orders (which are never in stock).
class ProfitByProductScreen extends StatefulWidget {
  const ProfitByProductScreen({super.key});
  @override
  State<ProfitByProductScreen> createState() => _ProfitByProductScreenState();
}

class _ProfitByProductScreenState extends State<ProfitByProductScreen> {
  _Range _range = _Range.month;
  _Sort _sort = _Sort.profit;
  String _q = '';
  List<_Row> _rows = [];
  bool _loading = true;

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

  (int, int) _bounds() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final end = today.add(const Duration(days: 1)).millisecondsSinceEpoch;
    switch (_range) {
      case _Range.today:
        return (today.millisecondsSinceEpoch, end);
      case _Range.week:
        return (today.subtract(const Duration(days: 6)).millisecondsSinceEpoch, end);
      case _Range.month:
        return (today.subtract(const Duration(days: 29)).millisecondsSinceEpoch, end);
      case _Range.year:
        return (DateTime(now.year, 1, 1).millisecondsSinceEpoch, end);
      case _Range.all:
        return (0, end);
    }
  }

  Future<void> _load() async {
    final (from, to) = _bounds();
    final r = await Repo.profitByProduct(from, to);
    final rows = [
      for (final m in r)
        _Row(
          '${m['name']}',
          '${m['base_unit']}',
          (m['qty'] as num?)?.toInt() ?? 0,
          (m['revenue'] as num?)?.toInt() ?? 0,
          (m['cost'] as num?)?.toInt() ?? 0,
          (m['special'] as num?)?.toInt() == 1,
          (m['nocost'] as num?)?.toInt() ?? 0,
        ),
    ];
    if (mounted) {
      setState(() {
        _rows = rows;
        _loading = false;
      });
    }
  }

  List<_Row> get _shown {
    final q = _q.trim().toLowerCase();
    final l = _rows.where((r) => q.isEmpty || r.name.toLowerCase().contains(q)).toList();
    int by(_Row a, _Row b) {
      switch (_sort) {
        case _Sort.profit:
          return b.profit.compareTo(a.profit);
        case _Sort.margin:
          return b.margin.compareTo(a.margin);
        case _Sort.qty:
          return b.qty.compareTo(a.qty);
        case _Sort.loss:
          return a.profit.compareTo(b.profit);
      }
    }

    l.sort(by);
    return l;
  }

  String _rangeLabel(_Range r, Tr t) {
    switch (r) {
      case _Range.today:
        return t('today');
      case _Range.week:
        return t('days7');
      case _Range.month:
        return t('days30');
      case _Range.year:
        return t('this_year');
      case _Range.all:
        return t('all_time');
    }
  }

  String _sortLabel(_Sort s, Tr t) {
    switch (s) {
      case _Sort.profit:
        return t('sort_profit');
      case _Sort.margin:
        return t('sort_margin');
      case _Sort.qty:
        return t('sort_qty');
      case _Sort.loss:
        return t('sort_loss');
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    final hint = Theme.of(context).hintColor;
    if (!context.me.has(Perm.profit)) {
      return Scaffold(appBar: AppBar(title: Text(t('profit_by_product'))), body: Center(child: Text(t('pp_no_access'))));
    }
    final shown = _shown;
    final totalProfit = _rows.fold<int>(0, (a, r) => a + r.profit);
    final totalRev = _rows.fold<int>(0, (a, r) => a + r.revenue);
    final totalCost = _rows.fold<int>(0, (a, r) => a + r.cost);
    final margin = totalRev > 0 ? totalProfit * 100 / totalRev : 0.0;
    final missing = _rows.fold<int>(0, (a, r) => a + r.noCost);
    return Scaffold(
      appBar: AppBar(title: Text(t('profit_by_product'))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.only(bottom: 24), children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                child: Wrap(spacing: 8, runSpacing: 4, children: [
                  for (final r in _Range.values)
                    ChoiceChip(
                      label: Text(_rangeLabel(r, t)),
                      selected: _range == r,
                      onSelected: (_) {
                        setState(() => _range = r);
                        _load();
                      },
                    ),
                ]),
              ),
              Container(
                margin: const EdgeInsets.all(12),
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: panel(context), borderRadius: BorderRadius.circular(16)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(t('total_profit')),
                  Text(fmtMoney(totalProfit),
                      style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: totalProfit >= 0 ? kGreen : kDebt)),
                  const SizedBox(height: 4),
                  Text('${t('pp_sales')}: ${fmtMoney(totalRev)} · ${t('pp_cost')}: ${fmtMoney(totalCost)} · '
                      '${t('pp_margin')}: ${margin.toStringAsFixed(0)}%'),
                  const SizedBox(height: 6),
                  Text(t('profit_by_product_hint'), style: TextStyle(color: hint, fontSize: 12)),
                  if (missing > 0) ...[
                    const SizedBox(height: 6),
                    Text(t('cost_missing_n', {'n': '$missing'}),
                        style: const TextStyle(color: Colors.orange, fontWeight: FontWeight.w600)),
                  ],
                ]),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: TextField(
                  decoration: deco(t('search'), icon: Icons.search),
                  onChanged: (v) => setState(() => _q = v),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                child: Wrap(spacing: 8, runSpacing: 4, children: [
                  for (final s in _Sort.values)
                    ChoiceChip(
                      label: Text(_sortLabel(s, t)),
                      selected: _sort == s,
                      onSelected: (_) => setState(() => _sort = s),
                    ),
                ]),
              ),
              if (shown.isEmpty)
                Padding(padding: const EdgeInsets.all(32), child: Center(child: Text(t('nothing_yet'))))
              else
                for (final r in shown)
                  ListTile(
                    title: Row(children: [
                      Flexible(child: Text(r.name, maxLines: 2, overflow: TextOverflow.ellipsis)),
                      if (r.special) ...[
                        const SizedBox(width: 6),
                        Chip(
                          label: Text(t('special_order_tag'), style: const TextStyle(fontSize: 11)),
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                        ),
                      ],
                    ]),
                    subtitle: Text(
                      '${r.special ? t('profit_orders_n', {'n': '${r.qty}'}) : fmtQty(r.qty, r.unit)} · '
                      '${t('pp_sales')} ${fmtMoney(r.revenue)} · ${t('pp_cost')} ${fmtMoney(r.cost)}'
                      '${r.noCost > 0 ? '\n${t('cost_missing_n', {'n': '${r.noCost}'})}' : ''}',
                      style: TextStyle(color: r.noCost > 0 ? Colors.orange : null),
                    ),
                    isThreeLine: r.noCost > 0,
                    trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Text(fmtMoney(r.profit),
                          style: TextStyle(fontWeight: FontWeight.w800, color: r.profit >= 0 ? kGreen : kDebt)),
                      Text('${r.margin.toStringAsFixed(0)}%', style: TextStyle(color: hint, fontSize: 12)),
                    ]),
                  ),
            ]),
    );
  }
}
