import 'package:flutter/material.dart';
import '../core/util.dart';
import '../data/models.dart';
import '../data/repo.dart';
import 'common.dart';
import 'customers_screen.dart';

class OrdersScreen extends StatefulWidget {
  const OrdersScreen({super.key});
  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> {
  List<SpecialOrder> _all = [];
  int _filter = 0; // 0 open, 1 ready, 2 done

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
    final r = await Repo.orders();
    if (mounted) setState(() => _all = r);
  }

  List<SpecialOrder> get _shown {
    final l = _all
        .where((o) => _filter == 0 ? o.isOpen : (_filter == 1 ? o.status == 'ready' : o.isDone))
        .toList();
    if (_filter != 2) {
      l.sort((a, b) => (a.dueAt ?? (1 << 60)).compareTo(b.dueAt ?? (1 << 60)));
    }
    return l;
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final shown = _shown;
    final now = nowMs();
    return Scaffold(
      appBar: AppBar(title: Text(t('orders'))),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const OrderForm())),
        icon: const Icon(Icons.add),
        label: Text(t('new_order')),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: SegmentedButton<int>(
            segments: [
              ButtonSegment(value: 0, label: Text(t('filter_open'))),
              ButtonSegment(value: 1, label: Text(t('filter_ready'))),
              ButtonSegment(value: 2, label: Text(t('filter_done'))),
            ],
            selected: {_filter},
            onSelectionChanged: (s) => setState(() => _filter = s.first),
          ),
        ),
        Expanded(
          child: shown.isEmpty
              ? Center(child: Text(t('no_orders')))
              : ListView.builder(
                  itemCount: shown.length,
                  itemBuilder: (_, i) {
                    final o = shown[i];
                    final overdue = !o.isDone && o.dueAt != null && o.dueAt! < now;
                    return ListTile(
                      isThreeLine: o.dueAt != null,
                      title: Text(o.customerName),
                      subtitle: Text(
                        o.dueAt == null
                            ? o.description
                            : '${o.description}\n${t('due_date')}: ${fmtDate(o.dueAt!)}',
                        style: TextStyle(color: overdue ? kDebt : null),
                      ),
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(t('st_${o.status}'), style: const TextStyle(fontWeight: FontWeight.w700)),
                          if (!o.isDone && o.balance > 0)
                            Text(fmtMoney(o.balance), style: const TextStyle(color: kDebt)),
                        ],
                      ),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => OrderDetail(orderId: o.id)),
                      ),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}

class OrderForm extends StatefulWidget {
  const OrderForm({super.key});
  @override
  State<OrderForm> createState() => _OrderFormState();
}

class _OrderFormState extends State<OrderForm> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _desc = TextEditingController();
  final _price = TextEditingController();
  final _cost = TextEditingController();
  final _deposit = TextEditingController();
  final _ref = TextEditingController();
  String _method = 'cash';
  DateTime? _due;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_name, _phone, _desc, _price, _cost, _deposit, _ref]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pick() async {
    final c = await pickCustomer(context);
    if (c != null && mounted) {
      setState(() {
        _name.text = c.name;
        _phone.text = c.phone ?? '';
      });
    }
  }

  Future<void> _date() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _due ?? now.add(const Duration(days: 3)),
      firstDate: now.subtract(const Duration(days: 1)),
      lastDate: now.add(const Duration(days: 365)),
    );
    if (d != null) setState(() => _due = d);
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty || _desc.text.trim().isEmpty) {
      toast(context, context.tr('fill_all'));
      return;
    }
    setState(() => _busy = true);
    try {
      await Repo.addOrder(
        customerName: _name.text.trim(),
        phone: _phone.text.trim().isEmpty ? null : _phone.text.trim(),
        description: _desc.text.trim(),
        price: int.tryParse(_price.text) ?? 0,
        cost: int.tryParse(_cost.text) ?? 0,
        deposit: int.tryParse(_deposit.text) ?? 0,
        depositMethod: _method,
        ref: _ref.text.trim().isEmpty ? null : _ref.text.trim(),
        dueAt: _due?.millisecondsSinceEpoch,
        by: context.me,
      );
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        toast(context, errMsg(context, e));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final dep = int.tryParse(_deposit.text) ?? 0;
    return Scaffold(
      appBar: AppBar(title: Text(t('new_order'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: _pick,
            icon: const Icon(Icons.person_search),
            label: Text(t('existing_customer')),
          ),
        ),
        const SizedBox(height: 12),
        TextField(controller: _name, decoration: deco(t('name'), icon: Icons.person)),
        const SizedBox(height: 12),
        TextField(
          controller: _phone,
          keyboardType: TextInputType.phone,
          decoration: deco(t('phone'), icon: Icons.phone),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _desc,
          minLines: 2,
          maxLines: 5,
          decoration: deco(t('order_item')),
        ),
        const SizedBox(height: 12),
        moneyField(_price, t('agreed_price')),
        if (context.me.has(Perm.viewCost)) ...[
          const SizedBox(height: 12),
          moneyField(_cost, t('order_cost')),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
            child: Text(t('order_cost_hint'), style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
          ),
        ],
        const SizedBox(height: 12),
        moneyField(_deposit, t('deposit'), onChanged: (_) => setState(() {})),
        if (dep > 0) ...[
          const SizedBox(height: 8),
          Wrap(spacing: 6, children: [
            for (final m in kPayMethods)
              ChoiceChip(
                label: Text(t('m_$m')),
                selected: _method == m,
                onSelected: (_) => setState(() => _method = m),
              ),
          ]),
          if (_method != 'cash') ...[
            const SizedBox(height: 8),
            TextField(controller: _ref, decoration: deco(t('reference'))),
          ],
        ],
        const SizedBox(height: 12),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.event),
          title: Text(_due == null ? t('due_date') : fmtDate(_due!.millisecondsSinceEpoch)),
          trailing: const Icon(Icons.chevron_right),
          onTap: _date,
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Padding(padding: const EdgeInsets.all(12), child: Text(t('save'))),
        ),
      ]),
    );
  }
}

class OrderDetail extends StatefulWidget {
  final String orderId;
  const OrderDetail({super.key, required this.orderId});
  @override
  State<OrderDetail> createState() => _OrderDetailState();
}

class _OrderDetailState extends State<OrderDetail> {
  SpecialOrder? _o;
  List<Map<String, Object?>> _pays = [];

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
    final all = await Repo.orders();
    final found = all.where((o) => o.id == widget.orderId).toList();
    final pays = await Repo.orderPayments(widget.orderId);
    if (!mounted) return;
    setState(() {
      _o = found.isEmpty ? null : found.first;
      _pays = pays;
    });
  }

  String? get _next {
    final o = _o;
    if (o == null) return null;
    final i = kOrderFlow.indexOf(o.status);
    return (i >= 0 && i < kOrderFlow.length - 1) ? kOrderFlow[i + 1] : null;
  }

  Future<void> _advance() async {
    final o = _o!;
    final next = _next!;
    if (next == 'delivered' && o.balance > 0) {
      final ok = await confirmDialog(
        context,
        context.tr('mark_delivered'),
        body: context.tr('unpaid_deliver', {'amount': fmtMoney(o.balance)}),
      );
      if (!ok || !mounted) return;
    }
    if (next == 'delivered' && o.cost == 0 && context.me.has(Perm.viewCost)) {
      final c = await _askCost();
      if (!mounted) return;
      if (c != null && c > 0) await Repo.setOrderCost(o.id, c, context.me);
    }
    await Repo.setOrderStatus(o.id, next, context.me);
  }

  /// Asks what the item cost. Returns null when skipped.
  Future<int?> _askCost({bool skippable = true}) async {
    final c = TextEditingController(text: (_o?.cost ?? 0) > 0 ? '${_o!.cost}' : '');
    final r = await showDialog<int?>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.tr('ask_cost_title')),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          moneyField(c, ctx.tr('order_cost'), autofocus: true),
          const SizedBox(height: 6),
          Text(ctx.tr('order_cost_hint'), style: TextStyle(fontSize: 12, color: Theme.of(ctx).hintColor)),
        ]),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, null),
              child: Text(ctx.tr(skippable ? 'ask_cost_skip' : 'cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, int.tryParse(c.text) ?? 0), child: Text(ctx.tr('save'))),
        ],
      ),
    );
    c.dispose();
    return r;
  }

  Future<void> _setCost() async {
    final c = await _askCost(skippable: false);
    if (c == null || !mounted) return;
    try {
      await Repo.setOrderCost(_o!.id, c, context.me);
    } catch (e) {
      if (mounted) toast(context, errMsg(context, e));
    }
  }

  Future<void> _cancel() async {
    final ok = await confirmDialog(context, context.tr('cancel_order'), body: context.tr('cancel_order_q'));
    if (!ok || !mounted) return;
    await Repo.setOrderStatus(_o!.id, 'cancelled', context.me);
  }

  Future<void> _addPayment() async {
    final amount = TextEditingController();
    final ref = TextEditingController();
    String method = 'cash';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(ctx.tr('add_payment')),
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
      await Repo.addOrderPayment(
        orderId: widget.orderId,
        amount: int.tryParse(amount.text) ?? 0,
        method: method,
        ref: ref.text.trim().isEmpty ? null : ref.text.trim(),
        by: context.me,
      );
    } catch (e) {
      if (mounted) toast(context, errMsg(context, e));
    }
  }

  Future<void> _tell() async {
    final o = _o!;
    final app = context.app;
    final msg = app.tr('order_msg', {
      'name': o.customerName,
      'item': o.description,
      'shop': app.shopName,
      'amount': fmtMoney(o.balance > 0 ? o.balance : 0),
    });
    await shareWhatsApp(msg, phone: o.phone);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final o = _o;
    if (o == null) {
      return Scaffold(appBar: AppBar(), body: const Center(child: CircularProgressIndicator()));
    }
    final next = _next;
    return Scaffold(
      appBar: AppBar(title: Text(o.customerName)),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: panel(context), borderRadius: BorderRadius.circular(16)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Chip(label: Text(t('st_${o.status}'))),
            const SizedBox(height: 8),
            Text(o.description, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            if (o.phone != null) Text(o.phone!),
            if (o.dueAt != null) Text('${t('due_date')}: ${fmtDate(o.dueAt!)}'),
            const Divider(height: 24),
            _line(t('agreed_price'), fmtMoney(o.price)),
            _line(t('order_paid'), fmtMoney(o.paid)),
            _line(t('order_balance'), fmtMoney(o.balance > 0 ? o.balance : 0),
                color: o.balance > 0 ? kDebt : kGreen),
            if (context.me.has(Perm.viewCost)) ...[
              const Divider(height: 24),
              _line(t('order_cost'), o.cost > 0 ? fmtMoney(o.cost) : '-'),
              if (o.cost > 0)
                _line(o.status == 'delivered' ? t('order_profit') : t('order_profit_expected'), fmtMoney(o.profit),
                    color: o.profit >= 0 ? kGreen : kDebt),
            ],
          ]),
        ),
        if (context.me.has(Perm.viewCost) && o.status != 'cancelled') ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: _setCost,
              icon: const Icon(Icons.sell),
              label: Text(t('set_cost')),
            ),
          ),
        ],
        const SizedBox(height: 12),
        if (!o.isDone)
          Wrap(spacing: 8, runSpacing: 8, children: [
            if (next != null)
              FilledButton.icon(
                onPressed: _advance,
                icon: const Icon(Icons.arrow_forward),
                label: Text(t('mark_$next')),
              ),
            OutlinedButton.icon(
              onPressed: _addPayment,
              icon: const Icon(Icons.payments),
              label: Text(t('add_payment')),
            ),
            if (o.phone != null)
              OutlinedButton.icon(
                onPressed: _tell,
                icon: const Icon(Icons.send),
                label: Text(t('tell_customer')),
              ),
            OutlinedButton.icon(
              onPressed: _cancel,
              icon: const Icon(Icons.cancel_outlined, color: kDebt),
              label: Text(t('cancel_order'), style: const TextStyle(color: kDebt)),
            ),
          ]),
        const SizedBox(height: 16),
        Text(t('payments'), style: const TextStyle(fontWeight: FontWeight.w700)),
        for (final p in _pays)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(fmtMoney(p['amount'] as int)),
            subtitle: Text(
                '${fmtDateTime(p['created_at'] as int)} · ${t('m_${p['method']}')}${p['ref'] == null ? '' : ' · ${p['ref']}'}'),
          ),
      ]),
    );
  }

  Widget _line(String a, String b, {Color? color}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(a),
          Text(b, style: TextStyle(fontWeight: FontWeight.w700, color: color)),
        ]),
      );
}
