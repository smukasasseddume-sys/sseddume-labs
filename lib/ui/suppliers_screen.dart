import 'package:flutter/material.dart';
import '../core/util.dart';
import '../data/models.dart';
import '../data/repo.dart';
import 'common.dart';

Future<Supplier?> addSupplierDialog(BuildContext context) {
  final name = TextEditingController();
  final phone = TextEditingController();
  return showDialog<Supplier>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(ctx.tr('add_supplier')),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, autofocus: true, decoration: deco(ctx.tr('name'))),
          const SizedBox(height: 10),
          TextField(
            controller: phone,
            keyboardType: TextInputType.phone,
            decoration: deco(ctx.tr('phone'), hint: '07xx xxx xxx'),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.tr('cancel'))),
        FilledButton(
          onPressed: () async {
            if (name.text.trim().isEmpty) return;
            final s = await Repo.addSupplier(
              name.text.trim(),
              phone.text.trim().isEmpty ? null : phone.text.trim(),
              ctx.me,
            );
            if (ctx.mounted) Navigator.pop(ctx, s);
          },
          child: Text(ctx.tr('save')),
        ),
      ],
    ),
  );
}

Future<Supplier?> pickSupplier(BuildContext context) {
  return showModalBottomSheet<Supplier>(
    context: context,
    isScrollControlled: true,
    builder: (_) => const _PickSupplier(),
  );
}

class _PickSupplier extends StatefulWidget {
  const _PickSupplier();
  @override
  State<_PickSupplier> createState() => _PickSupplierState();
}

class _PickSupplierState extends State<_PickSupplier> {
  List<Supplier> _all = [];

  @override
  void initState() {
    super.initState();
    Repo.suppliers().then((r) {
      if (mounted) setState(() => _all = r);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.6,
      child: Padding(
        padding: sheetPadding(context),
        child: Column(children: [
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              icon: const Icon(Icons.add),
              label: Text(t('add_supplier')),
              onPressed: () async {
                final s = await addSupplierDialog(context);
                if (s != null && context.mounted) Navigator.pop(context, s);
              },
            ),
          ),
          Expanded(
            child: ListView(children: [
              for (final s in _all)
                ListTile(
                  leading: const Icon(Icons.local_shipping),
                  title: Text(s.name),
                  trailing: s.balance > 0
                      ? Text(fmtMoney(s.balance), style: const TextStyle(color: kDebt))
                      : null,
                  onTap: () => Navigator.pop(context, s),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}

class SuppliersScreen extends StatefulWidget {
  const SuppliersScreen({super.key});
  @override
  State<SuppliersScreen> createState() => _SuppliersScreenState();
}

class _SuppliersScreenState extends State<SuppliersScreen> {
  List<Supplier> _items = [];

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
    final r = await Repo.suppliers();
    if (mounted) setState(() => _items = r);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final owed = _items.fold<int>(0, (s, c) => s + (c.balance > 0 ? c.balance : 0));
    return Scaffold(
      appBar: AppBar(title: Text(t('suppliers'))),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => addSupplierDialog(context),
        icon: const Icon(Icons.add),
        label: Text(t('add_supplier')),
      ),
      body: Column(children: [
        Container(
          width: double.infinity,
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: panel(context),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: kDebt),
          ),
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Text(t('owed_suppliers')),
            Text(fmtMoney(owed),
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: kDebt)),
          ]),
        ),
        Expanded(
          child: _items.isEmpty
              ? Center(child: Text(t('no_suppliers')))
              : ListView.builder(
                  itemCount: _items.length,
                  itemBuilder: (_, i) {
                    final s = _items[i];
                    return ListTile(
                      leading: const Icon(Icons.local_shipping),
                      title: Text(s.name),
                      subtitle: s.phone == null ? null : Text(s.phone!),
                      trailing: Text(
                        s.balance > 0 ? fmtMoney(s.balance) : '—',
                        style: TextStyle(
                            color: s.balance > 0 ? kDebt : Theme.of(context).hintColor,
                            fontWeight: FontWeight.w700),
                      ),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => SupplierDetail(supplier: s)),
                      ),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}

class SupplierDetail extends StatefulWidget {
  final Supplier supplier;
  const SupplierDetail({super.key, required this.supplier});
  @override
  State<SupplierDetail> createState() => _SupplierDetailState();
}

class _SupplierDetailState extends State<SupplierDetail> {
  List<Map<String, Object?>> _ledger = [];

  int get _balance => _ledger.fold<int>(0, (s, r) => s + (r['amount'] as int));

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
    final r = await Repo.supplierLedger(widget.supplier.id);
    if (mounted) setState(() => _ledger = r);
  }

  Future<void> _pay() async {
    final amount = TextEditingController();
    final ref = TextEditingController();
    String method = 'cash';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(ctx.tr('pay_supplier')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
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
              TextField(controller: ref, decoration: deco(ctx.tr('reference'))),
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
      await Repo.paySupplier(
        supplierId: widget.supplier.id,
        amount: int.tryParse(amount.text) ?? 0,
        method: method,
        ref: ref.text.trim().isEmpty ? null : ref.text.trim(),
        by: context.me,
      );
      if (mounted) toast(context, context.tr('saved'));
    } catch (e) {
      if (mounted) toast(context, errMsg(context, e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final s = widget.supplier;
    return Scaffold(
      appBar: AppBar(title: Text(s.name)),
      body: Column(children: [
        Container(
          width: double.infinity,
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: panel(context), borderRadius: BorderRadius.circular(16)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(t('we_owe')),
            Text(fmtMoney(_balance > 0 ? _balance : 0),
                style: TextStyle(
                    fontSize: 28, fontWeight: FontWeight.w800, color: _balance > 0 ? kDebt : kGreen)),
            if (s.phone != null) Text(s.phone!),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _balance > 0 ? _pay : null,
              icon: const Icon(Icons.payments),
              label: Text(t('pay_supplier')),
            ),
          ]),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: _ledger.length,
            itemBuilder: (_, i) {
              final r = _ledger[i];
              final a = r['amount'] as int;
              final note = r['note'] as String?;
              return ListTile(
                leading: Icon(a > 0 ? Icons.north_east : Icons.south_west, color: a > 0 ? kDebt : kGreen),
                title: Text(fmtMoney(a.abs())),
                subtitle: Text(
                    '${fmtDateTime(r['created_at'] as int)} · ${a > 0 ? t('purchase_entry') : t('paid_entry')}${note == null ? '' : ' · $note'}'),
              );
            },
          ),
        ),
      ]),
    );
  }
}
