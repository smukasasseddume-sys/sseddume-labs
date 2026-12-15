import 'package:flutter/material.dart';
import '../data/models.dart';
import '../data/repo.dart';
import 'common.dart';
import 'label_actions.dart';
import 'products_screen.dart';

/// Labels waiting to be printed. Products land here when stock is added or a product is created
/// without a code; print them together as one sheet, or send the PDF to wherever a printer is.
class LabelQueueScreen extends StatefulWidget {
  const LabelQueueScreen({super.key});
  @override
  State<LabelQueueScreen> createState() => _LabelQueueScreenState();
}

class _LabelQueueScreenState extends State<LabelQueueScreen> {
  List<LabelEntry> _entries = [];
  bool _qr = true;
  bool _price = false;
  bool _busy = false;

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
    final r = await Repo.labelQueue();
    if (mounted) setState(() => _entries = r);
  }

  int get _total => _entries.fold<int>(0, (s, e) => s + e.copies);

  Future<void> _addProducts() async {
    final p = await pickProduct(context);
    if (p != null) await Repo.queueProductLabels(p.id, 1);
  }

  Future<void> _addUnlabeled() async {
    final all = await Repo.products();
    final missing = all.where((p) => p.labeledAt == null).toList();
    for (final p in missing) {
      await Repo.queueProductLabels(p.id, 1);
    }
    if (mounted && missing.isNotEmpty) toast(context, context.tr('added_to_queue'));
  }

  Future<void> _output(bool share) async {
    if (_entries.isEmpty || _busy) return;
    setState(() => _busy = true);
    await outputLabels(context, _entries, qr: _qr, showPrice: _price, share: share);
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _clear() async {
    final ok = await confirmDialog(context, context.tr('clear_queue'));
    if (ok) await Repo.clearLabelQueue();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return Scaffold(
      appBar: AppBar(
        title: Text(t('label_queue')),
        actions: [
          if (_entries.isNotEmpty)
            IconButton(tooltip: t('clear_queue'), icon: const Icon(Icons.delete_sweep), onPressed: _clear),
        ],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
            OutlinedButton.icon(onPressed: _addProducts, icon: const Icon(Icons.add), label: Text(t('add_products'))),
            OutlinedButton.icon(
                onPressed: _addUnlabeled, icon: const Icon(Icons.label_off), label: Text(t('add_unlabeled'))),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            ChoiceChip(label: Text(t('lbl_qr')), selected: _qr, onSelected: (_) => setState(() => _qr = true)),
            ChoiceChip(
                label: Text(t('lbl_barcode')), selected: !_qr, onSelected: (_) => setState(() => _qr = false)),
            FilterChip(
              label: Text(t('show_price')),
              selected: _price,
              onSelected: (v) => setState(() => _price = v),
            ),
          ]),
        ),
        Expanded(
          child: _entries.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(t('queue_empty'), textAlign: TextAlign.center),
                  ),
                )
              : ListView.builder(
                  itemCount: _entries.length,
                  itemBuilder: (_, i) {
                    final e = _entries[i];
                    return ListTile(
                      title: Text(e.product.name),
                      subtitle: Text(e.product.labeledAt == null ? t('no_label') : e.product.code),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        IconButton(
                          icon: const Icon(Icons.remove_circle_outline),
                          onPressed: () => Repo.setQueueCopies(e.product.id, e.copies - 1, variantId: e.product.variantId),
                        ),
                        Text('${e.copies}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                        IconButton(
                          icon: const Icon(Icons.add_circle_outline),
                          onPressed: () => Repo.setQueueCopies(e.product.id, e.copies + 1, variantId: e.product.variantId),
                        ),
                      ]),
                    );
                  },
                ),
        ),
        SafeArea(
          top: false,
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            color: panel(context),
            child: Row(children: [
              Expanded(child: Text(t('labels_total', {'n': '$_total'}), style: const TextStyle(fontWeight: FontWeight.w700))),
              OutlinedButton.icon(
                onPressed: _entries.isEmpty || _busy ? null : () => _output(false),
                icon: const Icon(Icons.print),
                label: Text(t('print_now')),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: _entries.isEmpty || _busy ? null : () => _output(true),
                icon: const Icon(Icons.send),
                label: Text(t('send_pdf')),
              ),
            ]),
          ),
        ),
      ]),
    );
  }
}
