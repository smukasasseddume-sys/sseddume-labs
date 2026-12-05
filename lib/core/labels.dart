import 'dart:typed_data';
import 'package:barcode/barcode.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../data/models.dart';

/// A4 sheet of cut-out labels, 3 per row (27 per page). Print on sticker paper and cut along the grey lines.
/// [qr] = true gives QR labels (read fastest and best from small or scratched stickers);
/// false gives classic EAN-13 barcodes. Both scan with the app's camera.
/// [showPrice] prints the selling price on each label.
Future<Uint8List> buildLabelPdf(List<LabelEntry> entries, {bool qr = true, bool showPrice = false}) async {
  final doc = pw.Document();
  final labels = <pw.Widget>[];
  for (final e in entries) {
    for (var i = 0; i < e.copies; i++) {
      labels.add(qr ? _qrLabel(e.product, showPrice) : _barLabel(e.product, showPrice));
    }
  }
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(18),
      build: (ctx) => [pw.Wrap(children: labels)],
    ),
  );
  return doc.save();
}

pw.BoxDecoration _cutLine() =>
    pw.BoxDecoration(border: pw.Border.all(color: PdfColors.grey400, width: 0.5));

pw.Widget _qrLabel(Product p, bool showPrice) {
  return pw.Container(
    width: 170,
    height: 84,
    padding: const pw.EdgeInsets.all(5),
    decoration: _cutLine(),
    child: pw.Row(
      crossAxisAlignment: pw.CrossAxisAlignment.center,
      children: [
        pw.BarcodeWidget(
          barcode: Barcode.qrCode(),
          data: p.code,
          width: 70,
          height: 70,
          drawText: false,
        ),
        pw.SizedBox(width: 6),
        pw.Expanded(
          child: pw.Column(
            mainAxisAlignment: pw.MainAxisAlignment.center,
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(p.name, maxLines: 2, style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)),
              if (showPrice) ...[
                pw.SizedBox(height: 2),
                pw.Text(p.priceLabel, maxLines: 2, style: const pw.TextStyle(fontSize: 8)),
              ],
              pw.SizedBox(height: 3),
              pw.Text(p.code, style: const pw.TextStyle(fontSize: 7)),
            ],
          ),
        ),
      ],
    ),
  );
}

pw.Widget _barLabel(Product p, bool showPrice) {
  return pw.Container(
    width: 170,
    height: 84,
    padding: const pw.EdgeInsets.all(4),
    decoration: _cutLine(),
    child: pw.Column(
      mainAxisAlignment: pw.MainAxisAlignment.center,
      children: [
        pw.Text(p.name, maxLines: 1, style: const pw.TextStyle(fontSize: 8)),
        pw.SizedBox(height: 2),
        pw.BarcodeWidget(
          barcode: Barcode.ean13(),
          data: p.code,
          width: 140,
          height: showPrice ? 38 : 46,
          drawText: true,
          textStyle: const pw.TextStyle(fontSize: 7),
        ),
        if (showPrice) pw.Text(p.priceLabel, maxLines: 1, style: const pw.TextStyle(fontSize: 8)),
      ],
    ),
  );
}
