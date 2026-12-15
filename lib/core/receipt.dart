import 'dart:typed_data';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../data/models.dart';
import 'app_state.dart';
import 'util.dart';

/// The receipt as a narrow roll-paper PDF (57 mm) for receipt printers, or "Save as PDF".
Future<Uint8List> buildReceiptPdf(String text) async {
  final doc = pw.Document();
  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.roll57,
      build: (ctx) => pw.Text(text, style: pw.TextStyle(font: pw.Font.courier(), fontSize: 8)),
    ),
  );
  return doc.save();
}

class ReceiptLine {
  final String name, qty;
  final int total;
  const ReceiptLine(this.name, this.qty, this.total);
}

/// Plain-text receipt, ready to send on WhatsApp. Used right after a sale and when re-sending an old one.
String buildReceipt(
  AppState app, {
  required int at,
  required List<ReceiptLine> lines,
  required int total,
  required Map<String, int> paid,
  required int credit,
  String? customer,
  String? cashier,
  int discount = 0,
  bool voided = false,
}) {
  final b = StringBuffer();
  b.writeln(app.shopName);
  b.writeln('${app.tr('receipt')} · ${fmtDateTime(at)}');
  if (voided) b.writeln(app.tr('voided'));
  b.writeln('');
  for (final l in lines) {
    b.writeln('${l.name}  ${l.qty}  ${fmtNum(l.total)}');
  }
  b.writeln('');
  if (discount > 0) {
    b.writeln('${app.tr('subtotal')}: ${fmtMoney(total + discount)}');
    b.writeln('${app.tr('discount')}: -${fmtMoney(discount)}');
  }
  b.writeln('${app.tr('total')}: ${fmtMoney(total)}');
  for (final m in kPayMethods) {
    final a = paid[m] ?? 0;
    if (a > 0) b.writeln('${app.tr('m_$m')}: ${fmtNum(a)}');
  }
  if (credit > 0) {
    final who = customer == null ? '' : ' ($customer)';
    b.writeln('${app.tr('m_credit')}: ${fmtNum(credit)}$who');
  }
  if (cashier != null) {
    b.writeln('');
    b.writeln('${app.tr('cashier')}: $cashier');
  }
  b.writeln(app.tr('thanks'));
  return b.toString();
}
