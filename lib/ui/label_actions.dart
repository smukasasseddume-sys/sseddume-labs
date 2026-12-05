import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:printing/printing.dart';
import '../core/labels.dart';
import '../data/models.dart';
import '../data/repo.dart';
import 'common.dart';

class LabelChoice {
  final int copies;
  final bool qr;
  final bool showPrice;
  final bool share;
  const LabelChoice(this.copies, this.qr, this.showPrice, this.share);
}

/// Copies, label type and price option, then Print or Send PDF.
Future<LabelChoice?> askLabelOptions(BuildContext context, {int copies = 12}) {
  final ctl = TextEditingController(text: '$copies');
  bool qr = true;
  bool price = false;
  return showDialog<LabelChoice>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) {
        int n() => int.tryParse(ctl.text) ?? 0;
        return AlertDialog(
          title: Text(ctx.tr('print_labels')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextField(
                controller: ctl,
                autofocus: true,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: deco(ctx.tr('labels_copies')),
              ),
              const SizedBox(height: 12),
              Text(ctx.tr('label_style')),
              const SizedBox(height: 6),
              Wrap(spacing: 8, children: [
                ChoiceChip(
                  label: Text(ctx.tr('lbl_qr')),
                  selected: qr,
                  onSelected: (_) => setS(() => qr = true),
                ),
                ChoiceChip(
                  label: Text(ctx.tr('lbl_barcode')),
                  selected: !qr,
                  onSelected: (_) => setS(() => qr = false),
                ),
              ]),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(ctx.tr('show_price')),
                value: price,
                onChanged: (v) => setS(() => price = v),
              ),
              Text(ctx.tr('labels_hint'), style: TextStyle(color: Theme.of(ctx).hintColor)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.tr('cancel'))),
            OutlinedButton.icon(
              icon: const Icon(Icons.print),
              label: Text(ctx.tr('print_now')),
              onPressed: () {
                if (n() > 0) Navigator.pop(ctx, LabelChoice(n(), qr, price, false));
              },
            ),
            FilledButton.icon(
              icon: const Icon(Icons.send),
              label: Text(ctx.tr('send_pdf')),
              onPressed: () {
                if (n() > 0) Navigator.pop(ctx, LabelChoice(n(), qr, price, true));
              },
            ),
          ],
        );
      },
    ),
  );
}

/// Builds the label sheet and prints it or sends it (WhatsApp, email, Drive...).
/// Products are marked "has a label" once the sheet was actually printed or shared.
Future<bool> outputLabels(
  BuildContext context,
  List<LabelEntry> entries, {
  required bool qr,
  required bool showPrice,
  required bool share,
}) async {
  try {
    final bytes = await buildLabelPdf(entries, qr: qr, showPrice: showPrice);
    final ok = share
        ? await Printing.sharePdf(bytes: bytes, filename: 'Sseddume-labels.pdf')
        : await Printing.layoutPdf(onLayout: (_) async => bytes, name: 'Sseddume labels');
    if (ok) await Repo.markLabeled(entries.map((e) => e.product.id).toList());
    return ok;
  } catch (e) {
    if (context.mounted) toast(context, errMsg(context, e));
    return false;
  }
}
