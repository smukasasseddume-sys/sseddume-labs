import 'package:flutter/material.dart';
import '../core/util.dart';
import '../data/models.dart';
import '../data/repo.dart';
import 'common.dart';
import 'label_actions.dart';
import 'products_screen.dart';
import 'scan_page.dart';

/// "Black, White, Red" or "38 39 40" typed by the user -> a clean list (commas, semicolons and new lines separate;
/// a space only separates when there is no comma at all, so "Navy blue" stays one colour).
List<String> splitVariantList(String raw) {
  final hasSep = raw.contains(',') || raw.contains(';') || raw.contains('\n');
  final parts = hasSep ? raw.split(RegExp(r'[,;\n]')) : raw.split(RegExp(r'\s+'));
  return [for (final s in parts) if (s.trim().isNotEmpty) s.trim()];
}

/// How many variants sizes x styles x colours make (an empty list does not multiply).
int variantCombos(List<String> sizes, List<String> styles, List<String> colors) {
  if (sizes.isEmpty && styles.isEmpty && colors.isEmpty) return 0;
  return (sizes.isEmpty ? 1 : sizes.length) * (styles.isEmpty ? 1 : styles.length) * (colors.isEmpty ? 1 : colors.length);
}

/// While selling: choose which size / style / colour of the product the customer takes.
Future<ProductVariant?> pickVariant(BuildContext context, Product p, {bool wholesale = false}) async {
  final vs = await Repo.variants(p.id);
  if (!context.mounted) return null;
  if (vs.isEmpty) return null;
  return showModalBottomSheet<ProductVariant>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _VariantPicker(product: p, variants: vs, wholesale: wholesale),
  );
}

class _VariantPicker extends StatefulWidget {
  final Product product;
  final List<ProductVariant> variants;
  final bool wholesale;
  const _VariantPicker({required this.product, required this.variants, this.wholesale = false});
  @override
  State<_VariantPicker> createState() => _VariantPickerState();
}

class _VariantPickerState extends State<_VariantPicker> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final p = widget.product;
    final shown = [
      for (final v in widget.variants)
        if (_q.isEmpty || v.label.toLowerCase().contains(_q.toLowerCase())) v,
    ];
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.7,
      child: Padding(
        padding: sheetPadding(context),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(p.name, style: Theme.of(context).textTheme.titleLarge),
          Text(t('var_choose')),
          const SizedBox(height: 8),
          if (widget.variants.length > 6) ...[
            TextField(
              decoration: deco(t('search'), icon: Icons.search),
              onChanged: (s) => setState(() => _q = s.trim()),
            ),
            const SizedBox(height: 8),
          ],
          Expanded(
            child: ListView.builder(
              itemCount: shown.length,
              itemBuilder: (_, i) {
                final v = shown[i];
                final pv = p.withVariant(v).atTier(widget.wholesale);
                final out = v.stock <= 0;
                return ListTile(
                  title: Text(v.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(pv.priceLabel),
                  trailing: Text(
                    fmtQty(v.stock, p.baseUnit),
                    style: TextStyle(fontWeight: FontWeight.w700, color: out ? kDebt : kGreen),
                  ),
                  onTap: () => Navigator.pop(context, v),
                );
              },
            ),
          ),
        ]),
      ),
    );
  }
}

/// Asks for sizes, styles and colours and makes every combination. Returns how many were new and how many existing
/// ones got the price (null = cancelled).
Future<({int added, int priced})?> showAddVariantsDialog(BuildContext context, Product p) async {
  final have = {for (final v in await Repo.variants(p.id)) Repo.variantKey(v.size, v.style, v.color)};
  final sizes = TextEditingController();
  final styles = TextEditingController();
  final colors = TextEditingController();
  final price = TextEditingController();
  final wprice = TextEditingController();
  final n = await showDialog<({int added, int priced})>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) {
        final plan = Repo.planVariants(
            splitVariantList(sizes.text), splitVariantList(styles.text), splitVariantList(colors.text), have);
        final c = plan.fresh + plan.existing;
        final priceTyped = price.text.isNotEmpty || wprice.text.isNotEmpty;
        return AlertDialog(
          title: Text(ctx.tr('var_add')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(ctx.tr('var_list_hint'), style: TextStyle(color: Theme.of(ctx).hintColor, fontSize: 12)),
              const SizedBox(height: 10),
              TextField(
                controller: sizes,
                autofocus: true,
                decoration: deco(ctx.tr('var_sizes'), hint: ctx.tr('var_sizes_hint')),
                onChanged: (_) => setS(() {}),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: styles,
                decoration: deco(ctx.tr('var_styles'), hint: ctx.tr('var_styles_hint')),
                onChanged: (_) => setS(() {}),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: colors,
                decoration: deco(ctx.tr('var_colors'), hint: ctx.tr('var_colors_hint')),
                onChanged: (_) => setS(() {}),
              ),
              const SizedBox(height: 10),
              moneyField(price, ctx.tr('var_price'), onChanged: (_) => setS(() {})),
              if (ctx.app.sellsBoth) ...[
                const SizedBox(height: 10),
                moneyField(wprice, ctx.tr('price_wholesale')),
              ],
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(ctx.tr('var_price_hint'), style: TextStyle(color: Theme.of(ctx).hintColor, fontSize: 12)),
              ),
              if (plan.fresh > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(ctx.tr('var_will_make', {'n': '${plan.fresh}'}), style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
              if (plan.existing > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    priceTyped
                        ? '${plan.existing} already exist. The price you typed will be set on them too.'
                        : '${plan.existing} already exist and are left as they are. Type a price to change theirs.',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.tr('cancel'))),
            FilledButton(
              onPressed: c == 0
                  ? null
                  : () async {
                      try {
                        final made = await Repo.addVariants(
                          productId: p.id,
                          sizes: splitVariantList(sizes.text),
                          styles: splitVariantList(styles.text),
                          colors: splitVariantList(colors.text),
                          price: int.tryParse(price.text),
                          wholesalePrice: int.tryParse(wprice.text),
                          by: ctx.me,
                        );
                        if (ctx.mounted) Navigator.pop(ctx, made);
                      } catch (e) {
                        if (ctx.mounted) toast(ctx, errMsg(ctx, e));
                      }
                    },
              child: Text(ctx.tr('ok')),
            ),
          ],
        );
      },
    ),
  );
  sizes.dispose();
  styles.dispose();
  colors.dispose();
  price.dispose();
  wprice.dispose();
  return n;
}

/// Manage the sizes / styles / colours of one product: stock of each, edit, remove, labels, barcodes.
class VariantsScreen extends StatefulWidget {
  final Product product;
  const VariantsScreen({super.key, required this.product});
  @override
  State<VariantsScreen> createState() => _VariantsScreenState();
}

class _VariantsScreenState extends State<VariantsScreen> {
  late Product _p = widget.product;
  List<ProductVariant> _vs = [];
  int _unassigned = 0;
  bool _loaded = false;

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
    final p = await Repo.productById(widget.product.id) ?? widget.product;
    final vs = await Repo.variants(p.id);
    final un = await Repo.unassignedStock(p.id);
    if (!mounted) return;
    setState(() {
      _p = p;
      _vs = vs;
      _unassigned = un;
      _loaded = true;
    });
  }

  Future<void> _add() async {
    final r = await showAddVariantsDialog(context, _p);
    if (r == null || !mounted) return;
    final parts = <String>[
      if (r.added > 0) context.tr('var_added', {'n': '${r.added}'}),
      if (r.priced > 0) 'Price set on ${r.priced} existing variants',
    ];
    toast(context, parts.isEmpty ? 'Nothing changed: they all exist already.' : parts.join('. '));
  }

  /// One price (and wholesale price) for every variant of this product.
  Future<void> _priceAll() async {
    final price = TextEditingController();
    final wprice = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Set the price for all variants'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
            '${_vs.length} variants of ${_p.name}. Leave a box empty to keep each variant as it is. Type 0 to go back to the product price.',
            style: TextStyle(color: Theme.of(ctx).hintColor, fontSize: 12),
          ),
          const SizedBox(height: 10),
          moneyField(price, ctx.tr('var_price')),
          if (ctx.app.sellsBoth) ...[
            const SizedBox(height: 10),
            moneyField(wprice, ctx.tr('price_wholesale')),
          ],
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ctx.tr('ok'))),
        ],
      ),
    );
    final pr = int.tryParse(price.text), wpr = int.tryParse(wprice.text);
    if (ok != true || (pr == null && wpr == null) || !mounted) return;
    try {
      final n = await Repo.setVariantPrices(_p.id, price: pr, wholesalePrice: wpr, by: context.me);
      if (mounted) toast(context, 'Price set on $n variants');
    } catch (e) {
      if (mounted) toast(context, errMsg(context, e));
    }
  }

  Future<void> _edit(ProductVariant v) async {
    final size = TextEditingController(text: v.size ?? '');
    final style = TextEditingController(text: v.style ?? '');
    final color = TextEditingController(text: v.color ?? '');
    final price = TextEditingController(text: v.price == null ? '' : '${v.price}');
    final wprice = TextEditingController(text: v.wholesalePrice == null ? '' : '${v.wholesalePrice}');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.tr('var_edit')),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: size, decoration: deco(ctx.tr('var_size'))),
            const SizedBox(height: 10),
            TextField(controller: style, decoration: deco(ctx.tr('var_style'))),
            const SizedBox(height: 10),
            TextField(controller: color, decoration: deco(ctx.tr('var_color'))),
            const SizedBox(height: 10),
            moneyField(price, ctx.tr('var_price')),
            if (ctx.app.sellsBoth) ...[
              const SizedBox(height: 10),
              moneyField(wprice, ctx.tr('price_wholesale')),
            ],
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(ctx.tr('var_price_hint'), style: TextStyle(color: Theme.of(ctx).hintColor, fontSize: 12)),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ctx.tr('save'))),
        ],
      ),
    );
    final s = size.text, st = style.text, c = color.text, pr = int.tryParse(price.text);
    final wpr = int.tryParse(wprice.text);
    wprice.dispose();
    size.dispose();
    style.dispose();
    color.dispose();
    price.dispose();
    if (ok != true || !mounted) return;
    try {
      await Repo.updateVariant(id: v.id, size: s, style: st, color: c, price: pr, wholesalePrice: wpr, by: context.me);
      if (mounted) toast(context, context.tr('saved'));
    } catch (e) {
      if (mounted) toast(context, errMsg(context, e));
    }
  }

  Future<void> _remove(ProductVariant v) async {
    final ok = await confirmDialog(context, context.tr('var_remove'), body: v.label);
    if (!ok || !mounted) return;
    try {
      await Repo.removeVariant(v.id, context.me);
    } catch (e) {
      if (mounted) toast(context, errMsg(context, e));
    }
  }

  Future<void> _print(ProductVariant v) async {
    final c = await askLabelOptions(context, copies: v.stock > 0 ? (v.stock > 600 ? 600 : v.stock) : 12);
    if (c == null || !mounted) return;
    await outputLabels(context, [LabelEntry(_p.withVariant(v), c.copies)],
        qr: c.qr, showPrice: c.showPrice, share: c.share);
  }

  Future<void> _queue(ProductVariant v) async {
    final n = await askNumber(context, context.tr('labels_copies'), initial: 1);
    if (n == null || n <= 0 || !mounted) return;
    await Repo.queueLabels(_p.id, n, variantId: v.id);
    if (mounted) toast(context, context.tr('added_to_queue'));
  }

  Future<void> _link(ProductVariant v) async {
    String? code;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ScanPage(
          title: context.tr('scan_to_link'),
          onCode: (c) async {
            code = c;
            return ScanReply(c, close: true);
          },
        ),
      ),
    );
    final c = code;
    if (c == null || !mounted) return;
    try {
      await Repo.linkCode(_p.id, c, context.me, variantId: v.id);
      if (mounted) toast(context, context.tr('linked'));
    } catch (e) {
      if (mounted) toast(context, errMsg(context, e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final me = context.me;
    final canEdit = me.has(Perm.editProducts);
    final canStock = me.has(Perm.stockIn);
    return Scaffold(
      appBar: AppBar(
        title: Text('${t('variants')}: ${_p.name}'),
        actions: [
          if (canEdit && _vs.isNotEmpty)
            IconButton(icon: const Icon(Icons.sell), tooltip: 'Set the price for all variants', onPressed: _priceAll),
        ],
      ),
      floatingActionButton: canEdit
          ? FloatingActionButton.extended(onPressed: _add, icon: const Icon(Icons.add), label: Text(t('var_add')))
          : null,
      body: !_loaded
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.only(bottom: 90), children: [
              if (_unassigned != 0)
                Container(
                  margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                  padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(children: [
                    Expanded(
                      child: Text(
                        t('var_unassigned', {'n': fmtQty(_unassigned, _p.baseUnit)}),
                        style: TextStyle(color: Theme.of(context).colorScheme.onErrorContainer),
                      ),
                    ),
                    if (me.has(Perm.adjustStock))
                      TextButton(onPressed: () => showCountStock(context, _p), child: Text(t('count_stock'))),
                  ]),
                ),
              if (_vs.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(t('var_none'), textAlign: TextAlign.center),
                ),
              for (final v in _vs)
                ListTile(
                  title: Text(v.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text(_p.withVariant(v).priceLine(context.app.sellsBoth, t('ws_short'))),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    Text(
                      fmtQty(v.stock, _p.baseUnit),
                      style: TextStyle(fontWeight: FontWeight.w700, color: v.stock <= 0 ? kDebt : kGreen),
                    ),
                    PopupMenuButton<String>(
                      onSelected: (a) {
                        switch (a) {
                          case 'in':
                            showStockIn(context, _p, focusVariantId: v.id);
                          case 'edit':
                            _edit(v);
                          case 'print':
                            _print(v);
                          case 'queue':
                            _queue(v);
                          case 'link':
                            _link(v);
                          case 'remove':
                            _remove(v);
                        }
                      },
                      itemBuilder: (_) => [
                        if (canStock) PopupMenuItem(value: 'in', child: Text(t('stock_in'))),
                        if (canEdit) PopupMenuItem(value: 'edit', child: Text(t('var_edit'))),
                        if (canEdit || canStock) PopupMenuItem(value: 'print', child: Text(t('print_labels'))),
                        if (canEdit || canStock) PopupMenuItem(value: 'queue', child: Text(t('queue_add'))),
                        if (canEdit) PopupMenuItem(value: 'link', child: Text(t('link_barcode'))),
                        if (canEdit) PopupMenuItem(value: 'remove', child: Text(t('var_remove'))),
                      ],
                    ),
                  ]),
                ),
            ]),
    );
  }
}

/// Count the shelf variant by variant. A box left empty means "no change" for that variant.
class VariantCountSheet extends StatefulWidget {
  final Product product;
  final List<ProductVariant> variants;
  final int unassigned;
  const VariantCountSheet({super.key, required this.product, required this.variants, required this.unassigned});
  @override
  State<VariantCountSheet> createState() => _VariantCountSheetState();
}

class _VariantCountSheetState extends State<VariantCountSheet> {
  late final Map<String?, TextEditingController> _c = {
    for (final v in widget.variants) v.id: TextEditingController(),
    if (widget.unassigned != 0) null: TextEditingController(),
  };
  final _reason = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    _reason.dispose();
    super.dispose();
  }

  Map<String?, int> get _typed => {
        for (final e in _c.entries)
          if (e.value.text.trim().isNotEmpty) e.key: int.tryParse(e.value.text.trim()) ?? 0,
      };

  bool get _invalid => _c.values.any((c) {
        final s = c.text.trim();
        return s.isNotEmpty && ((int.tryParse(s) ?? -1) < 0);
      });

  Future<void> _save() async {
    if (_saving) return;
    if (_invalid) {
      toast(context, errMsg(context, const AppError('bad_qty')));
      return;
    }
    _saving = true;
    try {
      await Repo.setVariantCounts(
        p: widget.product,
        actual: _typed,
        reason: _reason.text.trim().isEmpty ? null : _reason.text.trim(),
        by: context.me,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      _saving = false;
      if (mounted) toast(context, errMsg(context, e));
    }
  }

  Widget _row(String? id, String label, int stock) {
    final p = widget.product;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
            Text('${context.tr('stock')}: ${fmtQty(stock, p.baseUnit)}',
                style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
          ]),
        ),
        SizedBox(
          width: 110,
          child: TextField(
            controller: _c[id],
            keyboardType: TextInputType.number,
            decoration: deco(context.tr('var_count_label')),
            onChanged: (_) => setState(() {}),
          ),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final p = widget.product;
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.85,
      child: Padding(
        padding: sheetPadding(context),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${t('count_stock')}: ${p.name}', style: Theme.of(context).textTheme.titleLarge),
          Text(t('var_count_hint'), style: TextStyle(color: Theme.of(context).hintColor, fontSize: 12)),
          const SizedBox(height: 10),
          Expanded(
            child: ListView(children: [
              if (widget.unassigned != 0) _row(null, t('var_unassigned_short'), widget.unassigned),
              for (final v in widget.variants) _row(v.id, v.label, v.stock),
            ]),
          ),
          TextField(controller: _reason, decoration: deco(t('reason'))),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _typed.isNotEmpty ? _save : null,
              child: Padding(padding: const EdgeInsets.all(12), child: Text(t('save'))),
            ),
          ),
        ]),
      ),
    );
  }
}
