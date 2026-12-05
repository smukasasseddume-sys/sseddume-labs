import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import '../core/receipt.dart';
import '../core/util.dart';
import '../data/repo.dart';
import 'common.dart';

Future<void> printReceiptText(String text) async {
  final bytes = await buildReceiptPdf(text);
  await Printing.layoutPdf(onLayout: (_) async => bytes, name: 'Receipt');
}

/// Receipt on screen with Print (receipt printer or PDF) and WhatsApp buttons.
Future<void> showReceiptDialog(BuildContext context, String text, {String titleKey = 'receipt'}) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(ctx.tr(titleKey)),
      content: SingleChildScrollView(child: Text(text)),
      actions: [
        TextButton.icon(
          icon: const Icon(Icons.print),
          label: Text(ctx.tr('print_receipt')),
          onPressed: () => printReceiptText(text),
        ),
        TextButton.icon(
          icon: const Icon(Icons.send),
          label: Text(ctx.tr('share_whatsapp')),
          onPressed: () => shareWhatsApp(text),
        ),
        FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.tr('done'))),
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
  final text = buildReceipt(
    app,
    at: s['created_at'] as int,
    lines: [
      for (final i in d['items']!)
        ReceiptLine(i['name'] as String, fmtQty(i['qty'] as int, i['base_unit'] as String), i['total'] as int),
    ],
    total: total,
    paid: paid,
    credit: total - paid.values.fold<int>(0, (a, b) => a + b),
    customer: s['customer'] as String?,
    cashier: s['cashier'] as String?,
    voided: s['status'] == 'void',
  );
  await showReceiptDialog(context, text);
}
