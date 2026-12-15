import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:barcode/barcode.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'paper_detect.dart';

/// Builds ESC/POS bytes (the language most receipt printers speak).
class Escpos {
  static const Map<String, String> _map = {
    'à': 'a', 'á': 'a', 'â': 'a', 'ä': 'a', 'ã': 'a', 'å': 'a',
    'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e',
    'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i',
    'ò': 'o', 'ó': 'o', 'ô': 'o', 'ö': 'o', 'õ': 'o',
    'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u',
    'ç': 'c', 'ñ': 'n', 'ß': 'ss',
    'À': 'A', 'Á': 'A', 'Â': 'A', 'Ä': 'A', 'Ã': 'A',
    'È': 'E', 'É': 'E', 'Ê': 'E', 'Ë': 'E',
    'Ì': 'I', 'Í': 'I', 'Î': 'I', 'Ï': 'I',
    'Ò': 'O', 'Ó': 'O', 'Ô': 'O', 'Ö': 'O',
    'Ù': 'U', 'Ú': 'U', 'Û': 'U', 'Ü': 'U',
    'Ç': 'C', 'Ñ': 'N',
    '–': '-', '—': '-', '‘': "'", '’': "'", '“': '"', '”': '"',
    '•': '*', '×': 'x', '…': '...', '\u00A0': ' ',
  };

  /// Printable columns for a roll width (12-dot characters, 8 dots per mm).
  static int colsFor(int mm) {
    final printable = mm <= 60 ? 48 : mm - 8;
    final c = (printable * 8 / 12).floor();
    return c < 24 ? 24 : c;
  }

  /// Plain ASCII only, because printers have no UTF-8.
  static String ascii(String s) {
    final b = StringBuffer();
    for (final r in s.runes) {
      final ch = String.fromCharCode(r);
      if (r == 10) {
        b.write('\n');
      } else if (r == 13) {
        // skip
      } else if (r == 9) {
        b.write(' ');
      } else if (r >= 32 && r < 127) {
        b.write(ch);
      } else {
        b.write(_map[ch] ?? '?');
      }
    }
    return b.toString();
  }

  /// Makes every line fit: squeeze wide gaps first, then wrap.
  static List<String> layout(String text, int cols) {
    final out = <String>[];
    for (final raw in text.split('\n')) {
      var l = raw.trimRight();
      while (l.length > cols) {
        final ms = RegExp(r' {2,}').allMatches(l).toList();
        if (ms.isEmpty) break;
        var best = ms.first;
        for (final m in ms) {
          if (m.end - m.start > best.end - best.start) best = m;
        }
        final run = best.end - best.start;
        final over = l.length - cols;
        final canCut = run - 1;
        final cut = over < canCut ? over : canCut;
        l = l.substring(0, best.start) +
            ' ' * (run - cut) +
            l.substring(best.end);
      }
      while (l.length > cols) {
        out.add(l.substring(0, cols));
        l = l.substring(cols);
      }
      out.add(l);
    }
    return out;
  }

  static Uint8List receipt(String text, {required int mm, bool cut = true, int feed = 4, String? qr}) {
    final b = BytesBuilder();
    b.add([0x1B, 0x40]); // initialise
    b.add([0x1B, 0x74, 0x00]); // code page 0
    final lines = layout(ascii(text.trimRight()), colsFor(mm));
    for (final l in lines) {
      b.add(l.codeUnits);
      b.addByte(0x0A);
    }
    if (qr != null && qr.isNotEmpty) b.add(qrCode(qr, mm: mm));
    b.add([0x1B, 0x64, feed]); // feed lines
    if (cut) b.add([0x1D, 0x56, 0x42, 0x00]); // partial cut
    return b.toBytes();
  }

  /// The printer's own QR command (GS ( k): centred, low error correction so URA's long text still fits.
  static List<int> qrCode(String data, {required int mm}) {
    final d = ascii(data).codeUnits;
    if (d.isEmpty || d.length > 700) return const [];
    final n = d.length + 3;
    final size = mm <= 60 ? 5 : 6;
    return [
      0x1B, 0x61, 0x01, // centre
      0x1D, 0x28, 0x6B, 0x04, 0x00, 0x31, 0x41, 0x32, 0x00, // model 2
      0x1D, 0x28, 0x6B, 0x03, 0x00, 0x31, 0x43, size, // module size
      0x1D, 0x28, 0x6B, 0x03, 0x00, 0x31, 0x45, 0x30, // error correction L
      0x1D, 0x28, 0x6B, n & 0xFF, (n >> 8) & 0xFF, 0x31, 0x50, 0x30, ...d, // store
      0x1D, 0x28, 0x6B, 0x03, 0x00, 0x31, 0x51, 0x30, // print
      0x0A,
      0x1B, 0x61, 0x00, // left again
    ];
  }

  /// Cash-drawer pulse (ESC p). [pin] 0 = connector pin 2 (almost every drawer), 1 = pin 5.
  /// [onMs] / [offMs] are the pulse on and off times (the printer counts in 2 ms steps).
  static List<int> kick({int pin = 0, int onMs = 100, int offMs = 500}) {
    int step(int ms) => (ms ~/ 2).clamp(1, 255).toInt();
    return [0x1B, 0x70, pin == 1 ? 1 : 0, step(onMs), step(offMs)];
  }

  static Uint8List drawerOnly({int pin = 0, int onMs = 100, int offMs = 500}) =>
      Uint8List.fromList([0x1B, 0x40, ...kick(pin: pin, onMs: onMs, offMs: offMs)]);
}

/// Per-PC printer settings, stored as a small file (never synced).
class PrinterConfig {
  String printer = '';
  String mode = 'auto'; // auto | raw | pdf
  int paperMm = 0; // 0 = auto
  int detectedMm = 0;
  String detectedWhy = '';
  bool autoPrint = true;
  bool cut = true;

  /// When the cash drawer opens by itself after a sale: off | cash (only when cash was received) | all.
  String drawerMode = 'off';
  int drawerPin = 0; // 0 = pin 2 (most drawers), 1 = pin 5
  int drawerPulseMs = 100;

  bool get drawer => drawerMode != 'off';

  int get widthMm =>
      paperMm > 0 ? paperMm : (detectedMm > 0 ? detectedMm : 57);

  static File _file() {
    final sep = Platform.pathSeparator;
    final base = Platform.environment['APPDATA'] ?? Directory.systemTemp.path;
    return File('$base${sep}SseddumeLabs${sep}printer.json');
  }

  static Future<PrinterConfig> load() async {
    final c = PrinterConfig();
    try {
      final f = _file();
      if (!await f.exists()) return c;
      final m = jsonDecode(await f.readAsString());
      if (m is Map) {
        c.printer = (m['printer'] ?? '').toString();
        final md = (m['mode'] ?? 'auto').toString();
        c.mode = (md == 'raw' || md == 'pdf') ? md : 'auto';
        c.paperMm = (m['paperMm'] as num?)?.toInt() ?? 0;
        c.detectedMm = (m['detectedMm'] as num?)?.toInt() ?? 0;
        c.detectedWhy = (m['detectedWhy'] ?? '').toString();
        c.autoPrint = m['autoPrint'] != false;
        c.cut = m['cut'] != false;
        // Older versions only had a yes/no switch that opened the drawer after every printed receipt.
        final dm = (m['drawerMode'] ?? (m['drawer'] == true ? 'cash' : 'off')).toString();
        c.drawerMode = (dm == 'cash' || dm == 'all') ? dm : 'off';
        c.drawerPin = (m['drawerPin'] as num?)?.toInt() == 1 ? 1 : 0;
        c.drawerPulseMs = ((m['drawerPulseMs'] as num?)?.toInt() ?? 100).clamp(20, 500).toInt();
      }
    } catch (_) {}
    return c;
  }

  Future<void> save() async {
    try {
      final f = _file();
      await f.parent.create(recursive: true);
      await f.writeAsString(jsonEncode({
        'printer': printer,
        'mode': mode,
        'paperMm': paperMm,
        'detectedMm': detectedMm,
        'detectedWhy': detectedWhy,
        'autoPrint': autoPrint,
        'cut': cut,
        'drawerMode': drawerMode,
        'drawerPin': drawerPin,
        'drawerPulseMs': drawerPulseMs,
      }));
    } catch (_) {}
  }
}

class ReceiptPrinter {
  // Sends raw bytes to a Windows print queue (Microsoft's documented method).
  static const String _ps = r'''
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public class RawP {
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
  public class DOCINFO {
    [MarshalAs(UnmanagedType.LPWStr)] public string pDocName;
    [MarshalAs(UnmanagedType.LPWStr)] public string pOutputFile;
    [MarshalAs(UnmanagedType.LPWStr)] public string pDataType;
  }
  [DllImport("winspool.drv", EntryPoint="OpenPrinterW", SetLastError=true, CharSet=CharSet.Unicode)]
  public static extern bool OpenPrinter(string n, out IntPtr h, IntPtr d);
  [DllImport("winspool.drv", SetLastError=true)]
  public static extern bool ClosePrinter(IntPtr h);
  [DllImport("winspool.drv", EntryPoint="StartDocPrinterW", SetLastError=true, CharSet=CharSet.Unicode)]
  public static extern bool StartDocPrinter(IntPtr h, int level, [In, MarshalAs(UnmanagedType.LPStruct)] DOCINFO di);
  [DllImport("winspool.drv", SetLastError=true)]
  public static extern bool EndDocPrinter(IntPtr h);
  [DllImport("winspool.drv", SetLastError=true)]
  public static extern bool StartPagePrinter(IntPtr h);
  [DllImport("winspool.drv", SetLastError=true)]
  public static extern bool EndPagePrinter(IntPtr h);
  [DllImport("winspool.drv", SetLastError=true)]
  public static extern bool WritePrinter(IntPtr h, IntPtr b, int c, out int w);
  public static string Send(string printer, byte[] data) {
    IntPtr h;
    if (!OpenPrinter(printer, out h, IntPtr.Zero)) return "ERR open " + Marshal.GetLastWin32Error();
    string res = "OK";
    DOCINFO di = new DOCINFO();
    di.pDocName = "Sseddume receipt";
    di.pDataType = "RAW";
    if (StartDocPrinter(h, 1, di)) {
      if (StartPagePrinter(h)) {
        IntPtr p = Marshal.AllocCoTaskMem(data.Length);
        Marshal.Copy(data, 0, p, data.Length);
        int w;
        if (!WritePrinter(h, p, data.Length, out w) || w != data.Length) res = "ERR write " + Marshal.GetLastWin32Error();
        Marshal.FreeCoTaskMem(p);
        EndPagePrinter(h);
      } else { res = "ERR page " + Marshal.GetLastWin32Error(); }
      EndDocPrinter(h);
    } else { res = "ERR doc " + Marshal.GetLastWin32Error(); }
    ClosePrinter(h);
    return res;
  }
}
'@
$bytes = [IO.File]::ReadAllBytes($File)
[RawP]::Send($Name, $bytes)
''';

  static Future<List<Printer>> listPrinters() async {
    if (!Platform.isWindows) return [];
    try {
      return await Printing.listPrinters();
    } catch (_) {
      return [];
    }
  }

  /// True when the name looks like a receipt (thermal) printer.
  static bool looksThermal(String name) {
    final t = name.toLowerCase();
    if (RegExp(r'pdf|xps|onenote|fax|anydesk|virtual').hasMatch(t)) {
      return false;
    }
    return RegExp(
            r'(pos|thermal|receipt|xprinter|xp-?\d|tm-?[a-z]?\d|rp-?\d|gp-?\d|srp|tsp\d|bixolon|rongta|sewoo|zj-?\d|citizen\s?ct|text only|58mm|80mm)')
        .hasMatch(t);
  }

  static String modeFor(String setting, String printerName) {
    if (setting == 'raw' || setting == 'pdf') return setting;
    return looksThermal(printerName) ? 'raw' : 'pdf';
  }

  /// Ask the driver for the paper width and remember it for this PC.
  static Future<void> redetect(PrinterConfig c) async {
    if (c.printer.isEmpty) return;
    final g = await PaperDetect.detect(c.printer);
    if (g != null) {
      c.detectedMm = g.mm;
      c.detectedWhy = g.how;
    }
    await c.save();
  }

  /// Silent when auto-print is off or no printer is chosen.
  static Future<String?> autoPrint(String text, {String? qr}) async {
    if (!Platform.isWindows) return null;
    final c = await PrinterConfig.load();
    if (!c.autoPrint || c.printer.isEmpty) return null;
    return _send(text, qr: qr);
  }

  /// Returns null on success, or a message.
  static Future<String?> printText(String text, {String? qr}) => _send(text, qr: qr);

  static Future<String?> printTest() => _send(null);

  /// Opens the drawer on request (the test button, "No sale").
  static Future<String?> openDrawer() async {
    if (!Platform.isWindows) return 'This works on the Windows PC version only.';
    final c = await PrinterConfig.load();
    if (c.printer.isEmpty) return 'Choose a printer first.';
    return _spool(c.printer, Escpos.drawerOnly(pin: c.drawerPin, onMs: c.drawerPulseMs));
  }

  /// Right after a sale: opens the drawer when the PC is set to (every sale, or only when cash came in).
  /// It does not depend on auto-print and does not wait for the receipt, so the cashier can give change at once.
  static Future<String?> drawerForSale({required bool hasCash}) async {
    if (!Platform.isWindows) return null;
    final c = await PrinterConfig.load();
    if (c.printer.isEmpty) return null;
    final want = c.drawerMode == 'all' || (c.drawerMode == 'cash' && hasCash);
    if (!want) return null;
    // The pulse is a thermal-printer command. A normal (PDF) printer would print it as rubbish.
    if (modeFor(c.mode, c.printer) != 'raw') {
      return 'The drawer needs the printer in thermal mode (Printer settings > Print mode).';
    }
    return _spool(c.printer, Escpos.drawerOnly(pin: c.drawerPin, onMs: c.drawerPulseMs));
  }

  static Future<String?> _send(String? text, {String? qr}) async {
    if (!Platform.isWindows) {
      return 'Direct printing works on the Windows PC version only.';
    }
    try {
      final cfg = await PrinterConfig.load();
      final all = await listPrinters();
      if (all.isEmpty) {
        return 'Windows reports no printers. Install the printer and try again.';
      }
      Printer? p;
      for (final x in all) {
        if (x.name == cfg.printer) p = x;
      }
      final matched = p != null;
      if (p == null) {
        for (final x in all) {
          if (x.isDefault) p = x;
        }
        p ??= all.first;
      }
      final name = p.name;
      final note = (!matched && cfg.printer.isNotEmpty)
          ? 'Saved printer "${cfg.printer}" was not found, so it printed on "$name".'
          : null;

      int mm;
      if (cfg.paperMm > 0) {
        mm = cfg.paperMm;
      } else if (matched && cfg.detectedMm > 0) {
        mm = cfg.detectedMm;
      } else {
        final g = await PaperDetect.detect(name);
        mm = g?.mm ?? 57;
        if (matched) {
          cfg.detectedMm = mm;
          cfg.detectedWhy = g?.how ?? '';
          await cfg.save();
        }
      }

      final mode = modeFor(cfg.mode, name);
      var body = text;
      if (body == null) {
        final cols = Escpos.colsFor(mm);
        final ruler =
            mode == 'raw' ? '|${'-' * (cols - 2)}|' : PaperDetect.ruler(mm);
        final shortName = name.length > 28 ? name.substring(0, 28) : name;
        body = 'SSEDDUME LABS\n'
            'Test receipt\n'
            '$shortName\n'
            'Width $mm mm, ${mode == 'raw' ? 'thermal' : 'normal'}\n'
            '$ruler\n'
            'Both | marks should show\n'
            'at the paper edges.\n'
            'Thank you';
      }
      body = Escpos.ascii(body);

      String? err;
      if (mode == 'raw') {
        err = await _spool(name, Escpos.receipt(body, mm: mm, cut: cfg.cut, qr: qr));
      } else {
        final bytes = await _pdf(body, mm, qr: qr);
        final ok = await Printing.directPrintPdf(
          printer: p,
          onLayout: (_) async => bytes,
          name: 'Sseddume receipt',
        );
        if (!ok) err = 'The printer did not accept the job.';
      }
      return err ?? note;
    } catch (e) {
      return 'Printing failed: $e';
    }
  }

  static Future<Uint8List> _pdf(String text, int mm, {String? qr}) async {
    final fs = PaperDetect.fitFont(text, mm);
    final lines = text.split('\n').length;
    final w = mm * PdfPageFormat.mm;
    final margin = 2 * PdfPageFormat.mm;
    final hasQr = qr != null && qr.isNotEmpty;
    final qrSize = (mm <= 60 ? 30 : 36) * PdfPageFormat.mm;
    final h = (lines + 2) * fs * 1.4 + margin * 2 + (hasQr ? qrSize + 8 : 0);
    final doc = pw.Document();
    doc.addPage(pw.Page(
      pageFormat: PdfPageFormat(w, h, marginAll: margin),
      build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Text(text,
            softWrap: false,
            style: pw.TextStyle(font: pw.Font.courier(), fontSize: fs)),
        if (hasQr) ...[
          pw.SizedBox(height: 4),
          pw.Center(
            child: pw.BarcodeWidget(
              barcode: Barcode.qrCode(errorCorrectLevel: BarcodeQRCorrectionLevel.low),
              data: qr,
              width: qrSize,
              height: qrSize,
            ),
          ),
        ],
      ]),
    ));
    return doc.save();
  }

  static Future<String?> _spool(String printer, Uint8List bytes) async {
    Directory? dir;
    try {
      dir = await Directory.systemTemp.createTemp('sseddume_');
      final f = File('${dir.path}${Platform.pathSeparator}job.bin');
      await f.writeAsBytes(bytes, flush: true);
      String q(String s) => s.replaceAll("'", "''");
      final script = "\$Name = '${q(printer)}'\n\$File = '${q(f.path)}'\n$_ps";
      final enc = <int>[];
      for (final u in script.codeUnits) {
        enc.add(u & 0xff);
        enc.add((u >> 8) & 0xff);
      }
      final r = await Process.run('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-EncodedCommand',
        base64Encode(enc),
      ]).timeout(const Duration(seconds: 25));
      final lines = r.stdout
          .toString()
          .trim()
          .split(RegExp(r'\r?\n'))
          .where((s) => s.trim().isNotEmpty)
          .toList();
      final out = lines.isEmpty ? '' : lines.last.trim();
      if (out == 'OK') return null;
      if (out.isNotEmpty) return 'Could not send to the printer ($out).';
      final e = r.stderr.toString().trim();
      return 'Could not send to the printer. ${e.length > 120 ? e.substring(0, 120) : e}';
    } catch (e) {
      return 'Could not send to the printer: $e';
    } finally {
      try {
        dir?.deleteSync(recursive: true);
      } catch (_) {}
    }
  }
}
