import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

/// Detects barcode-scanner input (a USB scanner "types" very fast).
/// Works whatever key the scanner ends with (Enter, Tab or nothing).
/// Windows only: on other platforms start() does nothing.
class ScanKeys {
  ScanKeys({
    required this.active,
    required this.onScan,
    this.maxGapMs = 70,
    this.minLen = 4,
  });

  /// Return false to ignore keys (for example while a pop-up is open).
  final bool Function() active;
  final void Function(String code) onScan;

  /// Keys closer together than this belong to the same scan.
  final int maxGapMs;

  /// A burst shorter than this is treated as normal typing.
  final int minLen;

  final StringBuffer _buf = StringBuffer();
  DateTime _last = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _timer;
  bool _on = false;

  void start() {
    if (!Platform.isWindows || _on) return;
    HardwareKeyboard.instance.addHandler(_handle);
    _on = true;
  }

  void stop() {
    if (_on) HardwareKeyboard.instance.removeHandler(_handle);
    _on = false;
    _timer?.cancel();
    _buf.clear();
  }

  void _reset() {
    _timer?.cancel();
    _buf.clear();
  }

  void _arm(int ms) {
    _timer?.cancel();
    _timer = Timer(Duration(milliseconds: ms), _fire);
  }

  void _fire() {
    final code = _buf.toString().trim();
    _buf.clear();
    if (code.length >= minLen && active()) onScan(code);
  }

  // Never consumes the key, so normal typing is never blocked.
  bool _handle(KeyEvent e) {
    if (e is! KeyDownEvent) return false;
    if (!active()) {
      _reset();
      return false;
    }
    final now = DateTime.now();
    final gap = now.difference(_last).inMilliseconds;
    _last = now;

    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.enter ||
        k == LogicalKeyboardKey.numpadEnter ||
        k == LogicalKeyboardKey.tab) {
      if (_buf.length >= minLen) {
        _arm(30); // let the last characters land, then deliver
      } else {
        _reset();
      }
      return false;
    }

    final ch = e.character;
    if (ch == null || ch.isEmpty || ch.codeUnitAt(0) < 32) return false;
    if (gap > maxGapMs) _buf.clear();
    _buf.write(ch);
    if (_buf.length >= minLen) {
      _arm(120); // scanner with no ending key
    } else {
      _timer?.cancel();
    }
    return false;
  }
}
