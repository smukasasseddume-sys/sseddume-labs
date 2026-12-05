import 'dart:convert';
import 'dart:io';

/// Result of asking Windows about a receipt printer.
class PaperGuess {
  final int mm; // roll width to print for
  final bool sure; // true when the driver (or driver + name) was clear
  final bool sheet; // true when it looks like a normal office printer
  final String how; // plain-words reason, shown to the user
  const PaperGuess(this.mm, this.how, {this.sure = false, this.sheet = false});
}

class PaperDetect {
  // PowerShell part that asks the printer driver for its paper forms.
  static const String _body = r'''
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class SseddumeCaps {
  [DllImport("winspool.drv", EntryPoint="DeviceCapabilitiesW", CharSet=CharSet.Unicode)]
  public static extern int DeviceCapabilities(string device, string port, short cap, IntPtr output, IntPtr devmode);
}
'@
$n = [SseddumeCaps]::DeviceCapabilities($Name, $null, 3, [IntPtr]::Zero, [IntPtr]::Zero)
$nn = [SseddumeCaps]::DeviceCapabilities($Name, $null, 16, [IntPtr]::Zero, [IntPtr]::Zero)
if ($n -le 0 -or $nn -le 0) { 'ERR'; exit }
$sz = [Runtime.InteropServices.Marshal]::AllocHGlobal($n * 8)
$nm = [Runtime.InteropServices.Marshal]::AllocHGlobal($nn * 128)
[void][SseddumeCaps]::DeviceCapabilities($Name, $null, 3, $sz, [IntPtr]::Zero)
[void][SseddumeCaps]::DeviceCapabilities($Name, $null, 16, $nm, [IntPtr]::Zero)
$m = [Math]::Min($n, $nn)
for ($i = 0; $i -lt $m; $i++) {
  $w = [Runtime.InteropServices.Marshal]::ReadInt32($sz, $i * 8)
  $h = [Runtime.InteropServices.Marshal]::ReadInt32($sz, $i * 8 + 4)
  $s = [Runtime.InteropServices.Marshal]::PtrToStringUni([IntPtr]($nm.ToInt64() + $i * 128))
  "$w|$h|$s"
}
''';

  static final RegExp _standardPaper = RegExp(
      r'^(A\d|B\d|C\d|Letter|Legal|Executive|Statement|Envelope|Tabloid|Card|Postcard|Folio|Quarto|Note|Ledger|Japanese|PRC|Oufuku)',
      caseSensitive: false);

  /// Returns a guess, or null when not on Windows.
  /// Never throws: any failure falls back to the safe narrow width.
  static Future<PaperGuess?> detect(String printerName,
      {String model = ''}) async {
    if (!Platform.isWindows) return null;
    final hint = _fromName('$printerName $model');

    final forms = await _readForms(printerName);
    final widths = <int>{};
    var standardCount = 0;
    for (final f in forms) {
      final name = f.name.trim();
      if (_standardPaper.hasMatch(name)) {
        standardCount++;
        continue;
      }
      final w = _snap((f.w < f.h ? f.w : f.h) / 10.0);
      if (w != null) widths.add(w);
      final m = RegExp(r'(\d{2,3})\s*mm', caseSensitive: false).firstMatch(name);
      if (m != null) {
        final s = _snap((int.tryParse(m.group(1)!) ?? 0).toDouble());
        if (s != null) widths.add(s);
      }
    }

    if (widths.isNotEmpty) {
      if (hint != null && widths.contains(hint)) {
        return PaperGuess(hint,
            'The driver lists a $hint mm roll and the printer name agrees.',
            sure: true);
      }
      if (widths.length == 1) {
        final w = widths.first;
        return PaperGuess(w, 'The printer driver lists a $w mm roll.',
            sure: true);
      }
      final list = widths.toList()..sort();
      return PaperGuess(
          list.first,
          'The driver lists several rolls (${list.join(', ')} mm). '
          'Using the narrowest so nothing is cut off. Pick a width by hand if you want wider.');
    }

    if (forms.isNotEmpty && standardCount == forms.length) {
      return PaperGuess(hint ?? 80,
          'This looks like a normal office printer. It will print a narrow receipt on the sheet.',
          sheet: true);
    }
    if (hint != null) {
      return PaperGuess(hint, 'The driver was silent; the printer name says $hint mm.');
    }
    return const PaperGuess(
        57,
        'Could not tell from the driver or the name. Using the safe narrow 57 mm. '
        'Print the test receipt; if there is space at the right, choose a wider size.');
  }

  /// Turns a measured width (mm) into a roll width, or null if it is not a roll.
  static int? _snap(double mm) {
    if (mm >= 48 && mm <= 62) return 57;
    if (mm >= 63 && mm < 79) return mm.round();
    if (mm >= 79 && mm <= 90) return 80;
    if (mm >= 100 && mm <= 115) return 112;
    return null;
  }

  static int? _fromName(String s) {
    final t = s.toLowerCase();
    if (RegExp(r'(^|\D)(57|58)(\D|$)').hasMatch(t) ||
        t.contains('pos58') ||
        t.contains('xp-58')) {
      return 57;
    }
    if (RegExp(r'(^|\D)(80|82|83)(\D|$)').hasMatch(t) ||
        t.contains('pos80') ||
        t.contains('xp-80') ||
        RegExp(r'tm-?t(20|82|88)').hasMatch(t)) {
      return 80;
    }
    return null;
  }

  static Future<List<_Form>> _readForms(String printerName) async {
    try {
      final esc = printerName.replaceAll("'", "''");
      final script = "\$Name = '$esc'\n$_body";
      final bytes = <int>[];
      for (final u in script.codeUnits) {
        bytes.add(u & 0xff);
        bytes.add((u >> 8) & 0xff);
      }
      final r = await Process.run('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-EncodedCommand',
        base64Encode(bytes),
      ]).timeout(const Duration(seconds: 15));
      if (r.exitCode != 0) return const [];
      final out = <_Form>[];
      for (final line in r.stdout.toString().split(RegExp(r'\r?\n'))) {
        final p = line.trim().split('|');
        if (p.length < 3) continue;
        final w = int.tryParse(p[0]);
        final h = int.tryParse(p[1]);
        if (w == null || h == null) continue;
        out.add(_Form(w, h, p.sublist(2).join('|')));
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// Font size (pt) so the longest line fits the paper width.
  /// Courier characters are 0.6 em wide. Margins are 2 mm each side.
  static double fitFont(String text, int paperMm,
      {double max = 9, double min = 5.5}) {
    final usablePt = (paperMm - 4) * 72 / 25.4;
    var cols = 0;
    for (final l in text.split('\n')) {
      if (l.length > cols) cols = l.length;
    }
    if (cols == 0) return max;
    final f = usablePt / (cols * 0.6);
    if (f > max) return max;
    if (f < min) return min;
    return f;
  }

  /// A line like |-----------| that spans the full printable width.
  /// Used on the test receipt: if both | marks print, the width is right.
  static String ruler(int paperMm, {double font = 7}) {
    final usablePt = (paperMm - 4) * 72 / 25.4;
    final cols = (usablePt / (font * 0.6)).floor();
    if (cols < 4) return '|--|';
    return '|${'-' * (cols - 2)}|';
  }
}

class _Form {
  final int w, h; // tenths of a millimetre
  final String name;
  const _Form(this.w, this.h, this.name);
}
