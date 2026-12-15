import 'package:flutter/material.dart';
import '../core/util.dart';
import '../data/models.dart';
import '../data/repo.dart';
import 'common.dart';
import 'scan_page.dart';
import 'variants_screen.dart';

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
  final _wprice = TextEditingController(); // wholesale price (shops that sell both)
  final _vWPrice = TextEditingController();
  final _per = TextEditingController(text: '1');
  final _reorder = TextEditingController();
  late final TextEditingController _code;
  bool _saving = false;
  String _base = 'g';
  List<ProductUnit> _custom = [];
  int _perIdx = 0;
  bool _loading = true;
  String _taxCat = '01';
  String _kind = 'good'; // good | service
  final _efrisCat = TextEditingController();
  final _efrisUnit = TextEditingController();
  bool _unitFree = true; // the unit can change only while the product has no real stock history
  final _vSizes = TextEditingController();
  final _vStyles = TextEditingController();
  final _vColors = TextEditingController();
  final _vPrice = TextEditingController();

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
    _wprice.dispose();
    _vWPrice.dispose();
    _per.dispose();
    _reorder.dispose();
    _code.dispose();
    _efrisCat.dispose();
    _efrisUnit.dispose();
    _vSizes.dispose();
    _vStyles.dispose();
    _vColors.dispose();
    _vPrice.dispose();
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
      _wprice.text = p.wholesalePrice > 0 ? '${p.wholesalePrice}' : '';
      _base = p.baseUnit;
      _reorder.text = p.reorderLevel == 0 ? '' : '${p.reorderLevel}';
      _taxCat = p.taxCat;
      _kind = p.kind;
      _efrisCat.text = p.efrisCat ?? '';
      _efrisUnit.text = p.efrisUnit ?? '';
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

  String _unitLabel(String u) {
    final s = context.tr('u_$u');
    return s == 'u_$u' ? u : s;
  }

  /// "Other...": any name for the smallest unit (a crate, a jerrycan, a roll...).
  Future<void> _otherUnit() async {
    final c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.tr('other_unit')),
        content: TextField(
          controller: c,
          autofocus: true,
          maxLength: 12,
          decoration: deco(ctx.tr('unit_name'), hint: 'jerrycan, roll, pair'),
          onSubmitted: (_) => Navigator.pop(ctx, true),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ctx.tr('ok'))),
        ],
      ),
    );
    final n = cleanUnit(c.text);
    c.dispose();
    if (ok == true && n.isNotEmpty && mounted) setState(() => _seed(n));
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
        wholesalePrice: int.tryParse(_wprice.text) ?? 0,
        priceQty: priceQty,
        reorder: _kind == 'service' ? 0 : (int.tryParse(_reorder.text) ?? 0),
        units: _custom,
        factoryCode: isNew && factory.isNotEmpty ? factory : null,
        kind: _kind,
        taxCat: _taxCat,
        efrisCat: _efrisCat.text,
        efrisUnit: _efrisUnit.text,
        by: context.me,
      );
      // Sizes / styles / colours typed in the form: make every combination.
      final sizes = splitVariantList(_vSizes.text);
      final styles = splitVariantList(_vStyles.text);
      final colors = splitVariantList(_vColors.text);
      if (_kind != 'service' && variantCombos(sizes, styles, colors) > 0) {
        await Repo.addVariants(
          productId: pid,
          sizes: sizes,
          styles: styles,
          colors: colors,
          price: int.tryParse(_vPrice.text),
          wholesalePrice: int.tryParse(_vWPrice.text),
          by: context.me,
        );
      }
      if (isNew && factory.isEmpty && mounted) {
        // No code on the item: offer a QR label for it (for each size / colour when it has them).
        final yes = await confirmDialog(context, context.tr('queue_labels'), body: context.tr('label_after_save'));
        if (yes) await Repo.queueProductLabels(pid, 1);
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
        const SizedBox(height: 16),
        SegmentedButton<String>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: 'good', label: Text(t('kind_good')), icon: const Icon(Icons.inventory_2_outlined)),
            ButtonSegment(value: 'service', label: Text(t('kind_service')), icon: const Icon(Icons.handyman_outlined)),
          ],
          selected: {_kind},
          onSelectionChanged: (isNew || _unitFree)
              ? (s) => setState(() {
                    _kind = s.first;
                    _seed(_kind == 'service' ? 'job' : 'pc');
                  })
              : null,
        ),
        if (_kind == 'service')
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(t('service_hint'), style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
          ),
        const SizedBox(height: 16),
        Text(t('base_unit')),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 4, children: [
          for (final u in [
            ...(_kind == 'service' ? kServiceUnits : kBaseUnits),
            // a unit typed with "Other..." (or an older product's own) stays visible and selected
            if (!(_kind == 'service' ? kServiceUnits : kBaseUnits).contains(_base)) _base,
          ])
            ChoiceChip(
              label: Text(_unitLabel(u)),
              selected: _base == u,
              onSelected: (isNew || _unitFree) ? (_) => setState(() => _seed(u)) : null,
            ),
          ActionChip(
            avatar: const Icon(Icons.edit, size: 18),
            label: Text(t('other_unit')),
            onPressed: (isNew || _unitFree) ? _otherUnit : null,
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
          Expanded(
              flex: 3,
              child: moneyField(
                  _price,
                  t(context.app.priceMode == 'wholesale'
                      ? 'price_wholesale'
                      : (context.app.sellsBoth ? 'price_retail' : 'selling_price')),
                  suffix: '')),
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
        if (context.app.sellsBoth) ...[
          const SizedBox(height: 12),
          moneyField(_wprice, t('price_wholesale')),
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(t('price_wholesale_hint'), style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
          ),
        ],
        const SizedBox(height: 16),
        if (_kind != 'service')
        TextField(
          controller: _reorder,
          keyboardType: TextInputType.number,
          decoration: deco(t('reorder_level', {'u': _base}), suffix: _base),
        ),
        if (_kind != 'service') ...[
          const SizedBox(height: 20),
          Text(t('variants'), style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(t('var_form_hint'), style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
          if (!isNew && widget.product!.hasVariants)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.palette_outlined),
                label: Text('${t('variants')} (${widget.product!.variantCount})'),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => VariantsScreen(product: widget.product!)),
                ),
              ),
            ),
          const SizedBox(height: 8),
          TextField(
            controller: _vSizes,
            decoration: deco(t('var_sizes'), hint: t('var_sizes_hint')),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _vStyles,
            decoration: deco(t('var_styles'), hint: t('var_styles_hint')),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _vColors,
            decoration: deco(t('var_colors'), hint: t('var_colors_hint')),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 10),
          moneyField(_vPrice, t('var_price')),
          if (context.app.sellsBoth) ...[
            const SizedBox(height: 10),
            moneyField(_vWPrice, t('price_wholesale')),
          ],
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(t('var_price_hint'), style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
          ),
          if (variantCombos(splitVariantList(_vSizes.text), splitVariantList(_vStyles.text), splitVariantList(_vColors.text)) > 0)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                t('var_will_make', {
                  'n':
                      '${variantCombos(splitVariantList(_vSizes.text), splitVariantList(_vStyles.text), splitVariantList(_vColors.text))}'
                }),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
        ],
        if (context.app.efrisOn) ...[
          const SizedBox(height: 20),
          Text(t('ura_section'), style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final c in const ['01', '02', '03'])
              ChoiceChip(
                label: Text(t('tax_$c')),
                selected: _taxCat == c,
                onSelected: (_) => setState(() => _taxCat = c),
              ),
          ]),
          const SizedBox(height: 12),
          TextField(
            controller: _efrisCat,
            keyboardType: TextInputType.number,
            decoration: deco(t('ura_category'), hint: t('ura_blank_default')),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _efrisUnit,
            decoration: deco(t('ura_unit'), hint: t('ura_blank_default')),
          ),
        ],
        const SizedBox(height: 24),
        FilledButton(
          onPressed: _save,
          child: Padding(padding: const EdgeInsets.all(12), child: Text(t('save'))),
        ),
      ]),
    );
  }
}
