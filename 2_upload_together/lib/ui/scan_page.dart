import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';
import '../core/scan_keys.dart';
import 'common.dart';

class ScanReply {
  final String message;
  final bool close;
  const ScanReply(this.message, {this.close = false});
}

/// Scanner page.
///  * Android: camera scanner. Asks for camera permission FIRST, then starts the camera.
///    Shows the real reason if the camera cannot start, with Retry. Always offers "Type code".
///  * Windows: no camera. A USB scanner (or typing) is read through an always-focused box,
///    and scans are also recognised by speed, whatever key the scanner ends with.
class ScanPage extends StatefulWidget {
  final String title;
  final Future<ScanReply> Function(String code) onCode;
  const ScanPage({super.key, required this.title, required this.onCode});
  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> with WidgetsBindingObserver {
  MobileScannerController? _controller;
  int _gen = 0;
  bool _checking = true;
  bool _granted = false;
  bool _forever = false;
  String? _last;
  DateTime _lastAt = DateTime(2000);
  bool _busy = false;
  String _msg = '';

  // Windows only
  final TextEditingController _typed = TextEditingController();
  final FocusNode _focus = FocusNode();
  ScanKeys? _keys;

  MobileScannerController _newController() => MobileScannerController(
        formats: const [
          BarcodeFormat.ean13,
          BarcodeFormat.ean8,
          BarcodeFormat.upcA,
          BarcodeFormat.upcE,
          BarcodeFormat.code128,
          BarcodeFormat.code39,
          BarcodeFormat.qrCode,
        ],
      );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (Platform.isWindows) {
      _checking = false;
      _keys = ScanKeys(
        active: () => mounted && (ModalRoute.of(context)?.isCurrent ?? false),
        onScan: _onBurst,
      )..start();
    } else {
      _askPermission();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (Platform.isWindows) return;
    // Coming back from the phone's settings screen after allowing the camera.
    if (state == AppLifecycleState.resumed && !_granted && !_checking) {
      _askPermission();
    }
  }

  Future<void> _askPermission() async {
    if (mounted) setState(() => _checking = true);
    var st = await Permission.camera.status;
    if (!st.isGranted) st = await Permission.camera.request();
    if (!mounted) return;
    setState(() {
      _checking = false;
      _granted = st.isGranted;
      _forever = st.isPermanentlyDenied;
      if (_granted && _controller == null) _controller = _newController();
    });
  }

  void _retry() {
    _controller?.dispose();
    setState(() {
      _controller = _newController();
      _gen++;
      _busy = false;
    });
  }

  Future<void> _deliver(String code) async {
    _busy = true;
    final reply = await widget.onCode(code);
    if (!Platform.isWindows) HapticFeedback.mediumImpact();
    if (!mounted) return;
    if (reply.close) {
      Navigator.pop(context);
      return;
    }
    setState(() => _msg = reply.message);
    _busy = false;
    if (Platform.isWindows) _focus.requestFocus();
  }

  Future<void> _handle(BarcodeCapture cap) async {
    if (_busy || cap.barcodes.isEmpty) return;
    final code = cap.barcodes.first.rawValue;
    if (code == null || code.isEmpty) return;
    final now = DateTime.now();
    if (code == _last && now.difference(_lastAt) < const Duration(milliseconds: 1500)) return;
    _last = code;
    _lastAt = now;
    await _deliver(code);
  }

  // ---- Windows: scanner burst or typed code ----
  Future<void> _windowsCode(String raw) async {
    final code = raw.trim();
    if (code.isEmpty || _busy) return;
    final now = DateTime.now();
    // The same scan can arrive twice (speed detector + Enter key): count it once.
    if (code == _last && now.difference(_lastAt) < const Duration(milliseconds: 400)) return;
    _last = code;
    _lastAt = now;
    await _deliver(code);
  }

  void _onBurst(String code) {
    _typed.clear();
    _windowsCode(code);
  }

  void _onSubmitted(String v) {
    _typed.clear();
    _windowsCode(v);
    _focus.requestFocus();
  }

  Future<void> _typeCode() async {
    final c = await askText(context, context.tr('type_code'), label: context.tr('code'));
    if (c != null && c.isNotEmpty && mounted) await _deliver(c);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _keys?.stop();
    _typed.dispose();
    _focus.dispose();
    _controller?.dispose();
    super.dispose();
  }

  Widget _centered(IconData icon, String text, List<Widget> buttons, {String? detail}) {
    return Container(
      color: Colors.black,
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(icon, color: Colors.white, size: 48),
        const SizedBox(height: 12),
        Text(text,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600)),
        if (detail != null) ...[
          const SizedBox(height: 8),
          Text(detail, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70)),
        ],
        const SizedBox(height: 20),
        Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: buttons),
      ]),
    );
  }

  Widget _camera(MobileScannerController c, Tr t) {
    return Stack(children: [
      MobileScanner(key: ValueKey(_gen), controller: c, onDetect: _handle),
      AnimatedBuilder(
        animation: c,
        builder: (ctx, _) {
          final err = c.value.error;
          if (err == null) return const SizedBox.shrink();
          return Positioned.fill(
            child: _centered(
              Icons.videocam_off,
              t('scan_error'),
              [
                FilledButton(onPressed: _retry, child: Text(t('retry'))),
                FilledButton.tonal(onPressed: _typeCode, child: Text(t('type_code'))),
              ],
              detail: '${err.errorCode.name}\n$err',
            ),
          );
        },
      ),
      Positioned(
        left: 16,
        right: 16,
        bottom: 24,
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Text(
              _msg.isEmpty ? t('scan_hint') : _msg,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ),
    ]);
  }

  Widget _windowsBody(Tr t) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.qr_code_scanner, size: 56),
            const SizedBox(height: 16),
            Text(
              _msg.isEmpty ? t('scan_hint') : _msg,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 20),
            TextField(
              controller: _typed,
              focusNode: _focus,
              autofocus: true,
              decoration: deco(t('code'), icon: Icons.keyboard),
              onSubmitted: _onSubmitted,
            ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final win = Platform.isWindows;
    final c = _controller;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          if (!win)
            IconButton(
              tooltip: t('type_code'),
              icon: const Icon(Icons.keyboard),
              onPressed: _typeCode,
            ),
          if (!win && _granted && c != null)
            IconButton(icon: const Icon(Icons.flash_on), onPressed: () => c.toggleTorch()),
          TextButton(onPressed: () => Navigator.pop(context), child: Text(t('done'))),
        ],
      ),
      body: win
          ? _windowsBody(t)
          : _checking
              ? const Center(child: CircularProgressIndicator())
              : (!_granted || c == null)
                  ? _centered(
                      Icons.no_photography,
                      t('cam_denied'),
                      [
                        FilledButton(
                          onPressed: _forever ? openAppSettings : _askPermission,
                          child: Text(_forever ? t('open_settings') : t('allow_camera')),
                        ),
                        FilledButton.tonal(onPressed: _typeCode, child: Text(t('type_code'))),
                      ],
                    )
                  : _camera(c, t),
    );
  }
}
