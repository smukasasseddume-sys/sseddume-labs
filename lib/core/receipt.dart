import 'dart:typed_data';
import 'package:barcode/barcode.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../data/models.dart';
import 'app_state.dart';
import 'util.dart';

/// The receipt as a narrow roll-paper PDF (57 mm) for receipt printers, or "Save as PDF".
Future<Uint8List> buildReceiptPdf(String text, {String? qr}) async {
  final doc = pw.Document();
  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.roll57,
      build: (ctx) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Text(text, style: pw.TextStyle(font: pw.Font.courier(), fontSize: 8)),
        if (qr != null && qr.isNotEmpty) ...[
          pw.SizedBox(height: 6),
          pw.Center(
            child: pw.BarcodeWidget(
              barcode: Barcode.qrCode(errorCorrectLevel: BarcodeQRCorrectionLevel.low),
              data: qr,
              width: 110,
              height: 110,
            ),
          ),
        ],
      ]),
    ),
  );
  return doc.save();
}

class ReceiptLine {
  final String name, qty;
  final int total;

  /// URA tax category of the product: 01 standard 18%, 02 zero-rated, 03 exempt.
  final String taxCat;

  /// Discount taken off this line ([total] is what was charged, after it).
  final int discount;
  const ReceiptLine(this.name, this.qty, this.total, [this.taxCat = '01', this.discount = 0]);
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
  bool voided = false,
  FiscalInfo? fiscal,
  String? tin,
  bool wholesale = false,
}) {
  final b = StringBuffer();
  b.writeln(app.shopName);
  b.writeln('${app.tr('receipt')} · ${fmtDateTime(at)}');
  if (wholesale) b.writeln(app.tr('ws_sale'));
  if (voided) b.writeln(app.tr('voided'));
  b.writeln('');
  // Lines are shown at their full price; a discount (if any) is taken off below, so the customer can see it.
  for (final l in lines) {
    b.writeln('${l.name}  ${l.qty}  ${fmtNum(l.total + l.discount)}');
  }
  final disc = lines.fold<int>(0, (a, l) => a + l.discount);
  b.writeln('');
  if (disc > 0) {
    b.writeln('${app.tr('subtotal')}: ${fmtNum(total + disc)}');
    b.writeln('${app.tr('discount')}: -${fmtNum(disc)}');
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
  if (fiscal != null) {
    // URA EFRIS: the VAT inside the total, then the proof URA gave (or a note that it is still to come).
    final vat = lines.fold<double>(0, (a, l) => a + vatInside(l.total, l.taxCat));
    b.writeln('');
    if (vat > 0) b.writeln('${app.tr('vat_incl', {'p': '$kVatPercent'})}: ${fmtNum(vat.round())}');
    if (tin != null && tin.isNotEmpty) b.writeln('TIN: $tin');
    if (fiscal.done) {
      b.writeln('FDN: ${fiscal.fdn}');
      if ((fiscal.code ?? '').isNotEmpty) b.writeln('${app.tr('verify_code')}: ${fiscal.code}');
    } else if (fiscal.state == 'failed') {
      b.writeln(app.tr('fiscal_failed'));
    } else if (!voided) {
      b.writeln(app.tr('fiscal_pending'));
    }
  }
  if (cashier != null) {
    b.writeln('');
    b.writeln('${app.tr('cashier')}: $cashier');
  }
  b.writeln(app.tr('thanks'));
  return b.toString();
}
