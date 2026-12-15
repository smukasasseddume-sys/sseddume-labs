import 'package:flutter/material.dart';
import '../core/util.dart';
import '../data/models.dart';
import '../data/repo.dart';
import 'common.dart';
import 'receipt_view.dart';

/// Recent sales: reprint or re-send a receipt, or cancel a sale (if allowed).
/// Cashiers see their own sales; owner and managers see everyone's.
class SalesScreen extends StatefulWidget {
  const SalesScreen({super.key});
  @override
  State<SalesScreen> createState() => _SalesScreenState();
}

class _SalesScreenState extends State<SalesScreen> {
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
    final me = context.me;
    final all = await Repo.recentSales(150);
    final mine = me.has(Perm.reports) ? all : all.where((r) => r['user_id'] == me.id).toList();
    if (mounted) setState(() => _rows = mine);
  }

  Future<void> _void(String saleId, {bool fiscalDone = false}) async {
    if (fiscalDone) {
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

  /// " · URA ok" / " · URA waiting" / " · URA refused" / " · credit note needed" for fiscal sales.
  String _fiscalTag(Map<String, Object?> s) {
    switch (s['efris_state']) {
      case 'done':
        return ' · URA ✓';
      case 'pending':
        return ' · ${context.tr('fiscal_tag_pending')}';
      case 'failed':
        return ' · ${context.tr('fiscal_tag_failed')}';
      case 'credit_todo':
        return ' · ${context.tr('fiscal_tag_credit')}';
    }
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final me = context.me;
    return Scaffold(
      appBar: AppBar(title: Text(t('receipts'))),
      body: _rows.isEmpty
          ? Center(child: Text(t('no_receipts')))
          : ListView.builder(
              itemCount: _rows.length,
              itemBuilder: (_, i) {
                final s = _rows[i];
                final voided = s['status'] == 'void';
                return ListTile(
                  onTap: () => showSaleReceipt(context, s),
                  title: Text(fmtMoney(s['total'] as int),
                      style: TextStyle(decoration: voided ? TextDecoration.lineThrough : null)),
                  subtitle: Text(
                      '${fmtDateTime(s['created_at'] as int)} · ${s['cashier'] ?? ''}${s['customer'] == null ? '' : ' · ${s['customer']}'}${s['sale_type'] == 'wholesale' && context.app.sellsBoth ? ' · ${t('ws_short')}' : ''}${_fiscalTag(s)}'),
                  trailing: voided
                      ? Text(t('voided'), style: const TextStyle(color: kDebt))
                      : (me.has(Perm.voidSale)
                          ? IconButton(
                              icon: const Icon(Icons.undo),
                              tooltip: t('void'),
                              onPressed: () => _void(s['id'] as String, fiscalDone: s['efris_state'] == 'done'),
                            )
                          : null),
                );
              },
            ),
    );
  }
}
