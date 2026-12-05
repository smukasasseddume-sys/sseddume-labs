import 'package:flutter/material.dart';
import '../core/util.dart';
import '../data/models.dart';
import '../data/repo.dart';
import 'common.dart';

const List<String> kExpenseCats = [
  'rent',
  'transport',
  'power',
  'airtime',
  'wages',
  'packaging',
  'other',
];

class ExpensesScreen extends StatefulWidget {
  const ExpensesScreen({super.key});
  @override
  State<ExpensesScreen> createState() => _ExpensesScreenState();
}

class _ExpensesScreenState extends State<ExpensesScreen> {
  List<Map<String, Object?>> _rows = [];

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

  Future<void> _load() async {
    final r = await Repo.expenses();
    if (mounted) setState(() => _rows = r);
  }

  Future<void> _add() async {
    final amount = TextEditingController();
    final note = TextEditingController();
    String cat = 'transport';
    String method = 'cash';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(ctx.tr('add_expense')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(ctx.tr('expense_category')),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 4, children: [
                for (final c in kExpenseCats)
                  ChoiceChip(
                    label: Text(ctx.tr('exp_$c')),
                    selected: cat == c,
                    onSelected: (_) => setS(() => cat = c),
                  ),
              ]),
              const SizedBox(height: 12),
              moneyField(amount, ctx.tr('amount'), autofocus: true),
              const SizedBox(height: 10),
              Wrap(spacing: 6, children: [
                for (final m in kPayMethods)
                  ChoiceChip(
                    label: Text(ctx.tr('m_$m')),
                    selected: method == m,
                    onSelected: (_) => setS(() => method = m),
                  ),
              ]),
              const SizedBox(height: 10),
              TextField(controller: note, decoration: deco(ctx.tr('note'))),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.tr('cancel'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ctx.tr('save'))),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await Repo.addExpense(
        category: cat,
        amount: int.tryParse(amount.text) ?? 0,
        method: method,
        note: note.text.trim().isEmpty ? null : note.text.trim(),
        by: context.me,
      );
    } catch (e) {
      if (mounted) toast(context, errMsg(context, e));
    }
  }

  Future<void> _delete(Map<String, Object?> r) async {
    final ok = await confirmDialog(context, context.tr('delete'), body: context.tr('delete_entry_q'));
    if (!ok || !mounted) return;
    final label = '${r['category']}: ${r['amount']}';
    await Repo.deleteExpense(r['id'] as String, label, context.me);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final me = context.me;
    final now = DateTime.now();
    final today0 = DateTime(now.year, now.month, now.day).millisecondsSinceEpoch;
    final d30 = DateTime(now.year, now.month, now.day).subtract(const Duration(days: 29)).millisecondsSinceEpoch;
    var today = 0, last30 = 0;
    for (final r in _rows) {
      final at = r['created_at'] as int;
      final a = r['amount'] as int;
      if (at >= today0) today += a;
      if (at >= d30) last30 += a;
    }
    return Scaffold(
      appBar: AppBar(title: Text(t('expenses'))),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _add,
        icon: const Icon(Icons.add),
        label: Text(t('add_expense')),
      ),
      body: Column(children: [
        Container(
          width: double.infinity,
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: panel(context), borderRadius: BorderRadius.circular(16)),
          child: Column(children: [
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Text(t('today_total')),
              Text(fmtMoney(today), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
            ]),
            const SizedBox(height: 4),
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Text(t('last30')),
              Text(fmtMoney(last30), style: const TextStyle(fontWeight: FontWeight.w700)),
            ]),
          ]),
        ),
        Expanded(
          child: _rows.isEmpty
              ? Center(child: Text(t('no_expenses')))
              : ListView.builder(
                  itemCount: _rows.length,
                  itemBuilder: (_, i) {
                    final r = _rows[i];
                    final note = r['note'] as String?;
                    return ListTile(
                      title: Text(t('exp_${r['category']}')),
                      subtitle: Text(
                          '${fmtDateTime(r['created_at'] as int)} · ${t('m_${r['method']}')} · ${r['who'] ?? ''}${note == null ? '' : '\n$note'}'),
                      isThreeLine: note != null,
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text(fmtNum(r['amount'] as int),
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                        if (me.has(Perm.deleteData))
                          IconButton(
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => _delete(r),
                          ),
                      ]),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}
