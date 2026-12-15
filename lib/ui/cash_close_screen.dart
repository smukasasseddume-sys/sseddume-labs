import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import '../core/util.dart';
import '../data/models.dart';
import '../data/repo.dart';
import 'common.dart';
import 'drawer_actions.dart';

/// End-of-shift cash count. Expected cash = starting cash + cash received - cash paid out
/// since the last close (or since midnight). The difference is recorded so shortages are visible.
class CashCloseScreen extends StatefulWidget {
  const CashCloseScreen({super.key});
  @override
  State<CashCloseScreen> createState() => _CashCloseScreenState();
}

class _CashCloseScreenState extends State<CashCloseScreen> {
  Summary? _s;
  int _base = 0;
  int? _since;
  List<Map<String, Object?>> _history = [];
  final _counted = TextEditingController();
  final _note = TextEditingController();
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    DataBus.i.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    DataBus.i.removeListener(_load);
    _counted.dispose();
    _note.dispose();
    super.dispose();
  }

  int get _expected => _base + (_s?.cashNet ?? 0);

  Future<void> _load() async {
    final app = context.app;
    final shifts = await Repo.shifts(limit: 20);
    final now = DateTime.now();
    final day0 = DateTime(now.year, now.month, now.day).millisecondsSinceEpoch;
    Map<String, Object?>? lastToday;
    for (final s in shifts) {
      if ((s['created_at'] as int) >= day0) {
        lastToday = s; // shifts come newest first
        break;
      }
    }
    final from = lastToday != null ? lastToday['created_at'] as int : day0;
    final base = lastToday != null ? lastToday['counted'] as int : app.openingFloat;
    final sum = await Repo.summary(from, nowMs() + 60000);
    if (!mounted) return;
    setState(() {
      _s = sum;
      _base = base;
      _since = lastToday != null ? from : null;
      _history = shifts;
    });
  }

  Future<void> _save() async {
    if (_saving || _counted.text.isEmpty) return;
    _saving = true;
    try {
      await Repo.addShift(
        expected: _expected,
        counted: int.tryParse(_counted.text) ?? 0,
        note: _note.text.trim().isEmpty ? null : _note.text.trim(),
        by: context.me,
      );
      _counted.clear();
      _note.clear();
      if (mounted) toast(context, context.tr('saved'));
    } catch (e) {
      if (mounted) toast(context, errMsg(context, e));
    } finally {
      _saving = false;
    }
  }

  Widget _row(String a, int v, {bool minus = false, bool bold = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Expanded(child: Text(a, style: TextStyle(fontWeight: bold ? FontWeight.w800 : null))),
          Text('${minus && v > 0 ? '-' : ''}${fmtMoney(v)}',
              style: TextStyle(fontWeight: bold ? FontWeight.w800 : FontWeight.w600)),
        ]),
      );

  Widget _varianceText(BuildContext context, int v, {double size = 16}) {
    final t = context.t;
    final color = v == 0 ? kGreen : (v < 0 ? kDebt : Theme.of(context).colorScheme.tertiary);
    final label = v == 0
        ? t('cash_balanced')
        : (v < 0 ? t('cash_short', {'n': fmtMoney(-v)}) : t('cash_over', {'n': fmtMoney(v)}));
    return Text(label, style: TextStyle(color: color, fontWeight: FontWeight.w800, fontSize: size));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final s = _s;
    final counted = int.tryParse(_counted.text);
    return Scaffold(
      appBar: AppBar(
        title: Text(t('close_cash')),
        actions: [
          if (Platform.isWindows)
            IconButton(
              tooltip: t('open_drawer'),
              icon: const Icon(Icons.point_of_sale),
              onPressed: () => openDrawerNoSale(context, reason: 'cash count'),
            ),
        ],
      ),
      body: s == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.all(12), children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: panel(context), borderRadius: BorderRadius.circular(16)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (_since != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(t('since_last_close', {'t': fmtDateTime(_since!)}),
                          style: TextStyle(color: Theme.of(context).hintColor)),
                    ),
                  _row(t('float_line'), _base),
                  _row(t('cash_sales_line'), s.byMethod['cash'] ?? 0),
                  _row(t('debt_cash_line'), s.debtByMethod['cash'] ?? 0),
                  _row(t('orders_cash_line'), s.orderByMethod['cash'] ?? 0),
                  _row(t('expenses_cash_line'), s.expenseByMethod['cash'] ?? 0, minus: true),
                  _row(t('suppliers_cash_line'), s.supplierByMethod['cash'] ?? 0, minus: true),
                  const Divider(height: 20),
                  _row(t('expected_cash'), _expected, bold: true),
                ]),
              ),
              const SizedBox(height: 12),
              moneyField(_counted, t('counted_cash'), onChanged: (_) => setState(() {})),
              if (counted != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: _varianceText(context, counted - _expected, size: 18),
                ),
              const SizedBox(height: 12),
              TextField(controller: _note, decoration: deco(t('note'))),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: counted == null ? null : _save,
                icon: const Icon(Icons.lock_clock),
                label: Padding(padding: const EdgeInsets.all(10), child: Text(t('close_cash'))),
              ),
              const SizedBox(height: 20),
              Text(t('shift_history'), style: const TextStyle(fontWeight: FontWeight.w700)),
              for (final h in _history)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: _varianceText(context, h['variance'] as int, size: 15),
                  subtitle: Text(
                      '${fmtDateTime(h['created_at'] as int)} · ${h['who'] ?? ''}\n${t('expected_cash')}: ${fmtMoney(h['expected'] as int)} · ${t('counted_cash')}: ${fmtMoney(h['counted'] as int)}${h['note'] == null ? '' : '\n${h['note']}'}'),
                  isThreeLine: true,
                ),
            ]),
    );
  }
}
