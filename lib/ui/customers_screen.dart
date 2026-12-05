import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/util.dart';
import '../data/models.dart';
import '../data/repo.dart';
import 'common.dart';

/// New-customer dialog, or edit dialog when [edit] is given. Returns the saved customer or null.
Future<Customer?> addCustomerDialog(BuildContext context, {Customer? edit}) {
  final name = TextEditingController(text: edit?.name ?? '');
  final phone = TextEditingController(text: edit?.phone ?? '');
  final limit = TextEditingController(
      text: (edit == null || edit.creditLimit == 0) ? '' : '${edit.creditLimit}');
  return showDialog<Customer>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(ctx.tr(edit == null ? 'add_customer' : 'edit_customer')),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, autofocus: true, decoration: deco(ctx.tr('name'))),
          const SizedBox(height: 10),
          TextField(
              controller: phone,
              keyboardType: TextInputType.phone,
              decoration: deco(ctx.tr('phone'), hint: '07xx xxx xxx')),
          const SizedBox(height: 10),
          TextField(
            controller: limit,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: deco(ctx.tr('credit_limit_label'), suffix: 'UGX'),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.tr('cancel'))),
        FilledButton(
          onPressed: () async {
            if (name.text.trim().isEmpty) return;
            final ph = phone.text.trim().isEmpty ? null : phone.text.trim();
            final lim = int.tryParse(limit.text) ?? 0;
            final c = edit == null
                ? await Repo.addCustomer(name.text.trim(), ph, lim, ctx.me)
                : await Repo.updateCustomer(edit, name.text.trim(), ph, lim, ctx.me);
            if (ctx.mounted) Navigator.pop(ctx, c);
          },
          child: Text(ctx.tr('save')),
        ),
      ],
    ),
  );
}

Future<Customer?> pickCustomer(BuildContext context) {
  return showModalBottomSheet<Customer>(
    context: context,
    isScrollControlled: true,
    builder: (_) => const _PickCustomer(),
  );
}

class _PickCustomer extends StatefulWidget {
  const _PickCustomer();
  @override
  State<_PickCustomer> createState() => _PickCustomerState();
}

class _PickCustomerState extends State<_PickCustomer> {
  List<Customer> _all = [];
  String _q = '';

  @override
  void initState() {
    super.initState();
    Repo.customers().then((r) {
      if (mounted) setState(() => _all = r);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final shown = _all.where((c) => c.name.toLowerCase().contains(_q.toLowerCase())).toList();
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.7,
      child: Padding(
        padding: sheetPadding(context),
        child: Column(children: [
          Row(children: [
            Expanded(
              child: TextField(
                decoration: deco(t('search'), icon: Icons.search),
                onChanged: (v) => setState(() => _q = v),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              icon: const Icon(Icons.person_add),
              label: Text(t('new_customer')),
              onPressed: () async {
                final c = await addCustomerDialog(context);
                if (c != null && context.mounted) Navigator.pop(context, c);
              },
            ),
          ]),
          const SizedBox(height: 8),
          Expanded(
            child: ListView(children: [
              for (final c in shown)
                ListTile(
                  title: Text(c.name),
                  subtitle: c.phone == null ? null : Text(c.phone!),
                  trailing: c.balance > 0
                      ? Text(fmtMoney(c.balance), style: const TextStyle(color: kDebt))
                      : null,
                  onTap: () => Navigator.pop(context, c),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}

class CustomersScreen extends StatefulWidget {
  const CustomersScreen({super.key});
  @override
  State<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends State<CustomersScreen> {
  List<Customer> _items = [];
  Map<String, int> _overdue = {};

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
    final r = await Repo.customers();
    final od = await Repo.overdue();
    if (mounted) {
      setState(() {
        _items = r;
        _overdue = od;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final owed = _items.fold<int>(0, (s, c) => s + (c.balance > 0 ? c.balance : 0));
    return Scaffold(
      appBar: AppBar(title: Text(t('customers'))),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => addCustomerDialog(context),
        icon: const Icon(Icons.person_add),
        label: Text(t('add_customer')),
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
            Text(t('total_owed')),
            Text(fmtMoney(owed),
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: kDebt)),
          ]),
        ),
        Expanded(
          child: _items.isEmpty
              ? Center(child: Text(t('no_customers')))
              : ListView(children: [
                  for (final c in _items)
                    ListTile(
                      title: Text(c.name),
                      isThreeLine: _overdue.containsKey(c.id) && c.phone != null,
                      subtitle: (c.phone == null && !_overdue.containsKey(c.id))
                          ? null
                          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              if (c.phone != null) Text(c.phone!),
                              if (_overdue.containsKey(c.id))
                                Text('${t('overdue')}: ${fmtMoney(_overdue[c.id]!)}',
                                    style: const TextStyle(color: kDebt, fontWeight: FontWeight.w700)),
                            ]),
                      trailing: Text(
                        c.balance > 0 ? fmtMoney(c.balance) : '—',
                        style: TextStyle(
                            color: c.balance > 0 ? kDebt : Theme.of(context).hintColor,
                            fontWeight: FontWeight.w700),
                      ),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => CustomerDetail(customer: c)),
                      ),
                    ),
                ]),
        ),
      ]),
    );
  }
}

class CustomerDetail extends StatefulWidget {
  final Customer customer;
  const CustomerDetail({super.key, required this.customer});
  @override
  State<CustomerDetail> createState() => _CustomerDetailState();
}

class _CustomerDetailState extends State<CustomerDetail> {
  late Customer _c = widget.customer;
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
    final r = await Repo.ledger(_c.id);
    if (mounted) setState(() => _ledger = r);
  }

  Future<void> _receive() async {
    final amount = TextEditingController();
    final ref = TextEditingController();
    String method = 'cash';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(ctx.tr('receive_payment')),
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
      await Repo.receiveDebtPayment(
        customerId: _c.id,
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

  Future<void> _remind() async {
    final app = context.app;
    final msg = app.tr('reminder_msg', {
      'name': _c.name,
      'shop': app.shopName,
      'amount': fmtMoney(_balance),
    });
    await shareWhatsApp(msg, phone: _c.phone);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final c = _c;
    return Scaffold(
      appBar: AppBar(
        title: Text(c.name),
        actions: [
          IconButton(
            tooltip: t('edit_customer'),
            icon: const Icon(Icons.edit),
            onPressed: () async {
              final u = await addCustomerDialog(context, edit: _c);
              if (u != null && mounted) setState(() => _c = u);
            },
          ),
        ],
      ),
      body: Column(children: [
        Container(
          width: double.infinity,
          margin: const EdgeInsets.all(12),
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: panel(context), borderRadius: BorderRadius.circular(16)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(t('balance')),
            Text(fmtMoney(_balance),
                style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    color: _balance > 0 ? kDebt : kGreen)),
            if (c.phone != null) Text(c.phone!),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton.icon(
                onPressed: _balance > 0 ? _receive : null,
                icon: const Icon(Icons.payments),
                label: Text(t('receive_payment')),
              ),
              OutlinedButton.icon(
                onPressed: _balance > 0 ? _remind : null,
                icon: const Icon(Icons.send),
                label: Text(t('remind')),
              ),
            ]),
          ]),
        ),
        Expanded(
          child: ListView(children: [
            for (final r in _ledger)
              ListTile(
                leading: Icon((r['amount'] as int) > 0 ? Icons.north_east : Icons.south_west,
                    color: (r['amount'] as int) > 0 ? kDebt : kGreen),
                title: Text(fmtMoney((r['amount'] as int).abs())),
                subtitle: Text(
                    '${fmtDateTime(r['created_at'] as int)} · ${(r['amount'] as int) > 0 ? t('credit_sale_entry') : t('payment_entry')}${r['due_at'] == null ? '' : ' · ${t('due_date')}: ${fmtDate(r['due_at'] as int)}'}'),
              ),
          ]),
        ),
      ]),
    );
  }
}
