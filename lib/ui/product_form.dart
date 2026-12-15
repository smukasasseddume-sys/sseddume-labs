import 'package:flutter/material.dart';
import '../core/util.dart';
import '../data/models.dart';
import '../data/repo.dart';
import 'common.dart';
import 'scan_page.dart';

class ProductForm extends StatefulWidget {
  final Product? product;

  /// A code already read from the item (a manufacturer barcode), e.g. from "scan to add stock".
  final String? initialCode;
  const ProductForm({super.key, this.product, this.initialCode});
  @override
  State<ProductForm> createState() => _ProductFormState();
}

class _ProductFormState extends State<ProductForm> {
  final _name = TextEditingController();
  final _cat = TextEditingController();
  final _price = TextEditingController();
  final _per = TextEditingController(text: '1');
  final _reorder = TextEditingController();
  final _unitCost = TextEditingController();
  bool _service = false;
  late final TextEditingController _code;
  bool _saving = false;
  String _base = 'g';
  List<ProductUnit> _custom = [];
  int _perIdx = 0;
  bool _loading = true;
  bool _unitFree = true; // the unit can change only while the product has no real stock history

  List<ProductUnit> get _all {
    final l = [ProductUnit(_base, 1), ..._custom];
    l.sort((a, b) => a.baseQty.compareTo(b.baseQty));
    return l;
  }

  @override
  void initState() {
    super.initState();
    _code = TextEditingController(text: widget.initialCode ?? '');
    _init();
  }

  @override
  void dispose() {
    _name.dispose();
    _cat.dispose();
    _price.dispose();
    _per.dispose();
    _reorder.dispose();
    _unitCost.dispose();
    _code.dispose();
    super.dispose();
  }

  void _seed(String base) {
    _base = base;
    _custom = base == 'g'
        ? [const ProductUnit('kg', 1000)]
        : base == 'ml'
            ? [const ProductUnit('L', 1000)]
            : [];
    _perIdx = _all.length - 1;
    _per.text = '1';
  }

  Future<void> _init() async {
    final p = widget.product;
    if (p == null) {
      _seed('g');
    } else {
      _name.text = p.name;
      _cat.text = p.category ?? '';
      _price.text = '${p.price}';
      _base = p.baseUnit;
      _reorder.text = p.reorderLevel == 0 ? '' : '${p.reorderLevel}';
      _service = p.isService;
      _unitCost.text = p.unitCost == 0 ? '' : '${p.unitCost}';
      _custom = await Repo.customUnits(p.id);
      _unitFree = await Repo.canChangeBaseUnit(p.id);
      final all = _all;
      var idx = 0;
      for (var i = 0; i < all.length; i++) {
        if (p.priceQty % all[i].baseQty == 0) idx = i;
      }
      _perIdx = idx;
      _per.text = '${p.priceQty ~/ all[idx].baseQty}';
    }
    if (mounted) setState(() => _loading = false);
  }

  String _unitLabel(Tr t, String u) {
    final s = t('u_$u');
    return s == 'u_$u' ? u : s;
  }

  /// The units shown as buttons; the one in use is always there, the rest are under "More units".
  List<String> get _shownUnits {
    final l = _service ? ['session', 'night', 'hour', 'day', 'pc'] : ['g', 'ml', 'pc', 'bottle', 'tin', 'packet', 'sachet'];
    if (!l.contains(_base)) l.add(_base);
    return l;
  }

  Future<void> _pickUnit() async {
    final other = TextEditingController();
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SingleChildScrollView(
        padding: sheetPadding(ctx),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(ctx.tr('more_units'), style: Theme.of(ctx).textTheme.titleLarge),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final u in ['g', 'ml', 'pc', ...kCountUnits])
              ActionChip(label: Text(_unitLabel(ctx.tr, u)), onPressed: () => Navigator.pop(ctx, u)),
          ]),
          const SizedBox(height: 16),
          TextField(
            controller: other,
            decoration: deco(ctx.tr('other_unit'), hint: 'debe, heap, bundle'),
            onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
          ),
          const SizedBox(height: 10),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, other.text.trim()),
            child: Padding(padding: const EdgeInsets.all(12), child: Text(ctx.tr('ok'))),
          ),
        ]),
      ),
    );
    other.dispose();
    if (picked != null && picked.isNotEmpty && mounted) setState(() => _seed(picked.toLowerCase()));
  }

  Future<void> _addUnit() async {
    final name = TextEditingController();
    final qty = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.tr('add_unit')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, autofocus: true, decoration: deco(ctx.tr('unit_name'), hint: 'tin, heap, debe')),
          const SizedBox(height: 10),
          TextField(
            controller: qty,
            keyboardType: TextInputType.number,
            decoration: deco(ctx.tr('unit_equals', {'u': _base})),
          ),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ctx.tr('ok'))),
        ],
      ),
    );
    final n = name.text.trim();
    final q = int.tryParse(qty.text) ?? 0;
    if (ok == true && n.isNotEmpty && q > 1) {
      final dup = _all.any((u) => u.baseQty == q || u.name.toLowerCase() == n.toLowerCase());
      if (dup) {
        toast(context, context.tr('unit_exists'));
        return;
      }
      setState(() => _custom = [..._custom, ProductUnit(n, q)]);
    }
  }

  Future<void> _scanCode() async {
    String? got;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ScanPage(
          title: context.tr('scan'),
          onCode: (c) async {
            got = c;
            return ScanReply(c, close: true);
          },
        ),
      ),
    );
    final c = got;
    if (c != null && mounted) setState(() => _code.text = c);
  }

  Future<void> _save() async {
    if (_saving) return;
    final all = _all;
    final idx = _perIdx.clamp(0, all.length - 1).toInt();
    final price = int.tryParse(_price.text) ?? 0;
    final priceQty = parseUnits(_per.text, all[idx].baseQty) ?? 0;
    if (_name.text.trim().isEmpty || price <= 0 || priceQty <= 0) {
      toast(context, context.tr('fill_all'));
      return;
    }
    _saving = true;
    try {
      final isNew = widget.product == null;
      final factory = _code.text.trim();
      final pid = await Repo.saveProduct(
        id: widget.product?.id,
        name: _name.text.trim(),
        category: _cat.text.trim().isEmpty ? null : _cat.text.trim(),
        baseUnit: _base,
        price: price,
        priceQty: priceQty,
        reorder: _service ? 0 : (int.tryParse(_reorder.text) ?? 0),
        isService: _service,
        unitCost: int.tryParse(_unitCost.text) ?? 0,
        units: _custom,
        factoryCode: isNew && factory.isNotEmpty ? factory : null,
        by: context.me,
      );
      if (isNew && factory.isEmpty && mounted) {
        // No code on the item: offer a QR label for it.
        final yes = await confirmDialog(context, context.tr('queue_labels'), body: context.tr('label_after_save'));
        if (yes) await Repo.queueLabels(pid, 1);
      }
      if (mounted) Navigator.pop(context, pid);
    } catch (e) {
      _saving = false;
      if (mounted) toast(context, errMsg(context, e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final isNew = widget.product == null;
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final all = _all;
    final idx = _perIdx.clamp(0, all.length - 1).toInt();
    return Scaffold(
      appBar: AppBar(title: Text(isNew ? t('add_product') : t('edit_product'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        TextField(controller: _name, decoration: deco(t('name'))),
        const SizedBox(height: 12),
        TextField(controller: _cat, decoration: deco(t('category'))),
        if (isNew) ...[
          const SizedBox(height: 12),
          TextField(
            controller: _code,
            decoration: deco(t('existing_barcode'), hint: t('existing_barcode_hint')).copyWith(
              suffixIcon: IconButton(icon: const Icon(Icons.qr_code_scanner), onPressed: _scanCode),
            ),
          ),
        ],
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(t('is_service')),
          subtitle: Text(t('service_hint')),
          value: _service,
          onChanged: (isNew || _unitFree)
              ? (v) => setState(() {
                    _service = v;
                    if (v && isNew && (_base == 'g' || _base == 'ml')) _seed('session');
                  })
              : null,
        ),
        const SizedBox(height: 8),
        Text(t('base_unit')),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 4, children: [
          for (final u in _shownUnits)
            ChoiceChip(
              label: Text(_unitLabel(t, u)),
              selected: _base == u,
              onSelected: (isNew || _unitFree) ? (_) => setState(() => _seed(u)) : null,
            ),
          ActionChip(
            avatar: const Icon(Icons.more_horiz, size: 18),
            label: Text(t('more_units')),
            onPressed: (isNew || _unitFree) ? _pickUnit : null,
          ),
        ]),
        if (!isNew && !_unitFree)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(t('unit_locked'), style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
          ),
        const SizedBox(height: 16),
        Text(t('units')),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 4, children: [
          for (final u in _custom)
            InputChip(
              label: Text('${u.name} = ${fmtQty(u.baseQty, _base)}'),
              onDeleted: () => setState(() {
                _custom = _custom.where((x) => x != u).toList();
                _perIdx = 0;
              }),
            ),
          ActionChip(avatar: const Icon(Icons.add, size: 18), label: Text(t('add_unit')), onPressed: _addUnit),
        ]),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(flex: 3, child: moneyField(_price, t('selling_price'), suffix: '')),
          const SizedBox(width: 10),
          Text(t('per')),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: TextField(
              controller: _per,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: deco(''),
            ),
          ),
        ]),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [
          for (var i = 0; i < all.length; i++)
            ChoiceChip(
              label: Text(all[i].name),
              selected: idx == i,
              onSelected: (_) => setState(() => _perIdx = i),
            ),
        ]),
        const SizedBox(height: 16),
        if (_service)
          TextField(
            controller: _unitCost,
            keyboardType: TextInputType.number,
            decoration: deco(t('service_cost', {'u': _base}), suffix: 'UGX'),
          )
        else
          TextField(
            controller: _reorder,
            keyboardType: TextInputType.number,
            decoration: deco(t('reorder_level', {'u': _base}), suffix: _base),
          ),
        const SizedBox(height: 24),
        FilledButton(
          onPressed: _save,
          child: Padding(padding: const EdgeInsets.all(12), child: Text(t('save'))),
        ),
      ]),
    );
  }
}
