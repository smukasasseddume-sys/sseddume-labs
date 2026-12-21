import 'dart:typed_data';
import 'package:barcode/barcode.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../data/models.dart';
import 'app_state.dart';
import 'util.dart';

/// Every receipt is laid out on this many characters (a 58 mm roll). Wider rolls simply print it on the left.
const int kReceiptCols = 32;

/// The receipt as a narrow roll-paper PDF (57 mm) for receipt printers, or "Save as PDF".
Future<Uint8List> buildReceiptPdf(String text, {String? qr}) async {
  final doc = pw.Document();
  doc.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.roll57.copyWith(
        marginLeft: 2 * PdfPageFormat.mm,
        marginRight: 2 * PdfPageFormat.mm,
        marginTop: 3 * PdfPageFormat.mm,
        marginBottom: 3 * PdfPageFormat.mm,
      ),
      build: (ctx) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        // 7 pt Courier is 32 characters across, so the columns line up exactly as on the screen
        pw.Text(text, style: pw.TextStyle(font: pw.Font.courier(), fontSize: 7)),
        if (qr != null && qr.isNotEmpty) ...[
          pw.SizedBox(height: 6),
          pw.Center(
            child: pw.BarcodeWidget(
              barcode: Barcode.qrCode(errorCorrectLevel: BarcodeQRCorrectionLevel.low),
              data: qr,
              width: 120,
              height: 120,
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

  /// Price of one piece before any discount; null for goods sold by weight or volume.
  final int? unit;
  const ReceiptLine(this.name, this.qty, this.total, [this.taxCat = '01', this.discount = 0, this.unit]);
}

/// Short number printed on the receipt: date and the end of the sale's id, e.g. R261220-7K2F.
/// The same sale always gets the same number, at the till and on every reprint.
String receiptNo(String saleId, int at) {
  final d = DateTime.fromMillisecondsSinceEpoch(at);
  String two(int n) => n.toString().padLeft(2, '0');
  final tail = saleId.length >= 4 ? saleId.substring(saleId.length - 4) : saleId;
  return 'R${two(d.year % 100)}${two(d.month)}${two(d.day)}-${tail.toUpperCase()}';
}

String _rule() => '-' * kReceiptCols;

String _center(String s) {
  final t = s.trim();
  return t.length >= kReceiptCols ? t : '${' ' * ((kReceiptCols - t.length) ~/ 2)}$t';
}

List<String> _wrap(String s, [int w = kReceiptCols]) {
  final out = <String>[];
  var line = '';
  for (final word in s.split(RegExp(r'\s+')).where((x) => x.isNotEmpty)) {
    var wd = word;
    while (wd.length > w) {
      if (line.isNotEmpty) {
        out.add(line);
        line = '';
      }
      out.add(wd.substring(0, w));
      wd = wd.substring(w);
    }
    if (line.isEmpty) {
      line = wd;
    } else if (line.length + 1 + wd.length <= w) {
      line = '$line $wd';
    } else {
      out.add(line);
      line = wd;
    }
  }
  if (line.isNotEmpty) out.add(line);
  return out;
}

/// A label on the left and an amount on the right edge.
String _row(String left, String right) {
  final gap = kReceiptCols - left.length - right.length;
  if (gap >= 1) return left + ' ' * gap + right;
  final keep = kReceiptCols - right.length - 1;
  return keep > 0 ? '${left.substring(0, keep)} $right' : right;
}

/// The one standard receipt: plain text on 32 columns. The same text is shown on screen, printed on a roll,
/// saved as PDF and sent on WhatsApp, for a new sale and for every reprint.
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
  String? receiptNo,
}) {
  final o = <String>[];
  // 1. who is selling
  for (final l in _wrap(app.shopName.trim().toUpperCase())) {
    o.add(_center(l));
  }
  if (app.shopPhone.trim().isNotEmpty) o.add(_center('Tel ${app.shopPhone.trim()}'));
  for (final l in _wrap(app.shopAddress)) {
    o.add(_center(l));
  }
  if (fiscal != null && tin != null && tin.isNotEmpty) o.add(_center('TIN $tin'));
  o.add(_rule());
  // 2. what this is
  o.add(_row(app.tr('receipt').toUpperCase(), receiptNo == null ? '' : 'No. $receiptNo'));
  o.add(fmtDateTime(at));
  if (cashier != null && cashier.isNotEmpty) o.add('${app.tr('cashier')}: $cashier');
  if (customer != null && customer.isNotEmpty) o.add('${app.tr('customer')}: $customer');
  if (voided) o.add(_center('*** ${app.tr('voided').toUpperCase()} ***'));
  if (wholesale) o.add(_center(app.tr('ws_sale')));
  o.add(_rule());
  // 3. the goods, at their full price; any discount is taken off below so the customer can see it
  var disc = 0;
  for (final l in lines) {
    disc += l.discount;
    o.addAll(_wrap(l.name));
    final qty = l.unit != null ? '  ${l.qty} x ${fmtNum(l.unit!)}' : '  ${l.qty}';
    o.add(_row(qty, fmtNum(l.total + l.discount)));
  }
  o.add(_rule());
  // 4. the sum
  if (disc > 0) {
    o.add(_row(app.tr('subtotal'), fmtNum(total + disc)));
    o.add(_row(app.tr('discount'), '-${fmtNum(disc)}'));
  }
  o.add(_row('${app.tr('total').toUpperCase()} UGX', fmtNum(total)));
  // 5. how it was paid
  for (final m in kPayMethods) {
    final a = paid[m] ?? 0;
    if (a > 0) o.add(_row(app.tr('m_$m'), fmtNum(a)));
  }
  if (credit > 0) o.add(_row(app.tr('m_credit'), fmtNum(credit)));
  // 6. URA EFRIS: the VAT inside the total, then the proof URA gave (or a note that it is still to come)
  if (fiscal != null) {
    o.add(_rule());
    final vat = lines.fold<double>(0, (a, l) => a + vatInside(l.total, l.taxCat));
    if (vat > 0) o.add(_row(app.tr('vat_incl', {'p': '$kVatPercent'}), fmtNum(vat.round())));
    if (fiscal.done) {
      o.add('FDN: ${fiscal.fdn}');
      if ((fiscal.code ?? '').isNotEmpty) o.add('${app.tr('verify_code')}: ${fiscal.code}');
    } else if (fiscal.state == 'failed') {
      o.addAll(_wrap(app.tr('fiscal_failed')));
    } else if (!voided) {
      o.addAll(_wrap(app.tr('fiscal_pending')));
    }
  }
  // 7. goodbye
  o.add(_rule());
  final foot = app.receiptFooter.trim().isEmpty ? app.tr('thanks') : app.receiptFooter.trim();
  for (final l in _wrap(foot)) {
    o.add(_center(l));
  }
  return '${o.join('\n')}\n';
}
