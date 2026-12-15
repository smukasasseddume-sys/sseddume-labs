import 'dart:io' show Platform;

import 'package:barcode_widget/barcode_widget.dart';
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import '../cloud/efris.dart';
import '../core/receipt.dart';
import '../core/receipt_printer.dart' show PrinterConfig, ReceiptPrinter;
import '../core/util.dart';
import '../data/models.dart';
import '../data/repo.dart';
import 'common.dart';

/// Windows with a chosen receipt printer: prints straight to it.
/// Everything else (Android, or a PC with no printer chosen yet): the normal print dialog.
/// [qr] is URA's verification QR (printed under the receipt when the sale was fiscalised).
Future<void> printReceiptText(String text, {BuildContext? context, String? qr}) async {
  if (Platform.isWindows) {
    final cfg = await PrinterConfig.load();
    if (cfg.printer.isNotEmpty) {
      final err = await ReceiptPrinter.printText(text, qr: qr);
      if (context != null && context.mounted) {
        toast(context, err ?? 'Sent to the printer.');
      }
      return;
    }
  }
  final bytes = await buildReceiptPdf(text, qr: qr);
  await Printing.layoutPdf(onLayout: (_) async => bytes, name: 'Receipt');
}

/// Receipt on screen with Print (receipt printer or PDF) and WhatsApp buttons.
Future<void> showReceiptDialog(
  BuildContext context,
  String text, {
  String titleKey = 'receipt',
  String? qr,
  List<Widget> extraActions = const [],
}) {
  final hasQr = qr != null && qr.isNotEmpty;
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(ctx.tr(titleKey)),
      content: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(text),
          if (hasQr)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Center(
                child: Container(
                  color: Colors.white,
                  padding: const EdgeInsets.all(6),
                  child: BarcodeWidget(barcode: Barcode.qrCode(), data: qr, width: 140, height: 140),
                ),
              ),
            ),
        ]),
      ),
      actions: [
        ...extraActions,
        TextButton.icon(
          icon: const Icon(Icons.print),
          label: Text(ctx.tr('print_receipt')),
          onPressed: () => printReceiptText(text, context: ctx, qr: qr),
        ),
        TextButton.icon(
          icon: const Icon(Icons.send),
          label: Text(ctx.tr('share_whatsapp')),
          onPressed: () => shareWhatsApp(text),
        ),
        FilledButton(
          autofocus: Platform.isWindows,
          onPressed: () => Navigator.pop(ctx),
          child: Text(ctx.tr('done')),
        ),
      ],
    ),
  );
}

/// Opens the receipt of a past sale (a row from [Repo.recentSales]) so it can be printed or re-sent.
Future<void> showSaleReceipt(BuildContext context, Map<String, Object?> s) async {
  final app = context.app;
  final d = await Repo.saleDetail(s['id'] as String);
  if (!context.mounted) return;
  final paid = <String, int>{};
  for (final p in d['pays']!) {
    final m = p['method'] as String;
    paid[m] = (paid[m] ?? 0) + (p['amount'] as int);
  }
  final total = s['total'] as int;
  final fiscal = FiscalInfo.fromRow(s);
  final voided = s['status'] == 'void';
  final text = buildReceipt(
    app,
    at: s['created_at'] as int,
    lines: [
      for (final i in d['items']!)
        ReceiptLine(i['name'] as String, fmtQty(i['qty'] as int, i['base_unit'] as String), i['total'] as int,
            (i['tax_cat'] as String?) ?? '01', (i['list_total'] as int) - (i['total'] as int)),
    ],
    total: total,
    paid: paid,
    credit: total - paid.values.fold<int>(0, (a, b) => a + b),
    customer: s['customer'] as String?,
    cashier: s['cashier'] as String?,
    voided: voided,
    fiscal: fiscal,
    tin: app.efrisTin,
    wholesale: s['sale_type'] == 'wholesale' && app.sellsBoth,
  );
  await showReceiptDialog(
    context,
    text,
    qr: (fiscal != null && fiscal.done && !voided) ? fiscal.qr : null,
    extraActions: [
      // A sale URA has not accepted yet can be sent from here.
      if (fiscal != null && !fiscal.done && !voided && app.efrisOn)
        Builder(
          builder: (ctx) => TextButton.icon(
            icon: const Icon(Icons.cloud_upload),
            label: Text(ctx.tr('send_to_ura')),
            onPressed: () async {
              final nav = Navigator.of(ctx);
              final messenger = ScaffoldMessenger.of(ctx);
              final f = await Efris.submit(s['id'] as String);
              nav.pop();
              messenger.showSnackBar(SnackBar(
                content: Text(f.done ? 'FDN ${f.fdn}' : (f.error ?? ctx.tr('fiscal_pending'))),
              ));
            },
          ),
        ),
    ],
  );
}
