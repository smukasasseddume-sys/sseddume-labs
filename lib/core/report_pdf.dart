import 'dart:typed_data';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

class ReportSection {
  final String title;
  final List<List<String>> rows; // each row: [left, right]
  const ReportSection(this.title, this.rows);
}

/// A clean one-or-two page A4 report the owner can send on WhatsApp or print.
Future<Uint8List> buildReportPdf({
  required String title,
  required String subtitle,
  required List<ReportSection> sections,
}) async {
  final doc = pw.Document();
  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(32),
      header: (ctx) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Text(title, style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 2),
        pw.Text(subtitle, style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey700)),
        pw.Divider(color: PdfColors.grey500),
      ]),
      build: (ctx) => [
        for (final s in sections) ...[
          pw.SizedBox(height: 10),
          pw.Text(s.title, style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 3),
          for (final r in s.rows)
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
              child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
                pw.Expanded(child: pw.Text(r[0], style: const pw.TextStyle(fontSize: 10))),
                pw.Text(r.length > 1 ? r[1] : '', style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
              ]),
            ),
        ],
      ],
    ),
  );
  return doc.save();
}
