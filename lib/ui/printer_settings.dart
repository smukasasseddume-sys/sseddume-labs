import 'dart:io';

import 'package:flutter/material.dart';

import '../core/receipt_printer.dart';

class PrinterSettingsScreen extends StatefulWidget {
  const PrinterSettingsScreen({super.key});

  @override
  State<PrinterSettingsScreen> createState() => _PrinterSettingsScreenState();
}

class _PrinterSettingsScreenState extends State<PrinterSettingsScreen> {
  PrinterConfig? _c;
  List<String> _names = [];
  bool _busy = false;
  String _msg = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _busy = true);
    final c = await PrinterConfig.load();
    final list = await ReceiptPrinter.listPrinters();
    if (!mounted) return;
    setState(() {
      _c = c;
      _names = list.map((e) => e.name).toList();
      _busy = false;
      if (c.printer.isNotEmpty && !_names.contains(c.printer)) {
        _msg = 'The saved printer "${c.printer}" is not found. '
            'Plug it in or choose another one.';
      }
    });
  }

  Future<void> _save() async {
    await _c?.save();
    if (mounted) setState(() {});
  }

  Future<void> _choose(String? name) async {
    final c = _c;
    if (c == null || name == null) return;
    setState(() {
      c.printer = name;
      c.detectedMm = 0;
      c.detectedWhy = '';
      _busy = true;
      _msg = '';
    });
    await ReceiptPrinter.redetect(c);
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _redetect() async {
    final c = _c;
    if (c == null || c.printer.isEmpty) return;
    setState(() => _busy = true);
    await ReceiptPrinter.redetect(c);
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _test() async {
    await _c?.save();
    setState(() {
      _busy = true;
      _msg = '';
    });
    final e = await ReceiptPrinter.printTest();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _msg = e ??
          'Test receipt sent. Check the paper: both | marks should show. '
              'If it prints nothing or strange symbols, change the print method.';
    });
  }

  Future<void> _drawer() async {
    await _c?.save();
    setState(() => _busy = true);
    final e = await ReceiptPrinter.openDrawer();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _msg = e ?? 'Drawer command sent.';
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = _c;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Receipt printer'),
        actions: [
          IconButton(
            tooltip: 'Refresh printers',
            icon: const Icon(Icons.refresh),
            onPressed: _busy ? null : _load,
          ),
        ],
      ),
      body: !Platform.isWindows
          ? const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                  'Direct receipt printing is for the Windows PC version.'),
            )
          : c == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    if (_busy) const LinearProgressIndicator(),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      value: _names.contains(c.printer) ? c.printer : null,
                      isExpanded: true,
                      decoration: const InputDecoration(
                          labelText: 'Printer', border: OutlineInputBorder()),
                      hint: const Text('Choose a printer'),
                      items: [
                        for (final n in _names)
                          DropdownMenuItem(value: n, child: Text(n)),
                      ],
                      onChanged: _busy ? null : _choose,
                    ),
                    const SizedBox(height: 16),
                    DropdownButtonFormField<int>(
                      value: const [0, 57, 72, 80, 112].contains(c.paperMm)
                          ? c.paperMm
                          : 0,
                      decoration: const InputDecoration(
                          labelText: 'Paper width',
                          border: OutlineInputBorder()),
                      items: const [
                        DropdownMenuItem(value: 0, child: Text('Auto (detect)')),
                        DropdownMenuItem(value: 57, child: Text('57 / 58 mm')),
                        DropdownMenuItem(value: 72, child: Text('72 mm')),
                        DropdownMenuItem(value: 80, child: Text('80 mm')),
                        DropdownMenuItem(value: 112, child: Text('112 mm')),
                      ],
                      onChanged: (v) {
                        c.paperMm = v ?? 0;
                        _save();
                      },
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 6, bottom: 4),
                      child: Text(
                        c.paperMm > 0
                            ? 'Set by hand: ${c.paperMm} mm.'
                            : (c.printer.isEmpty
                                ? 'Choose a printer to detect the width.'
                                : 'Using ${c.widthMm} mm. ${c.detectedWhy}'),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed:
                            (_busy || c.printer.isEmpty) ? null : _redetect,
                        icon: const Icon(Icons.search),
                        label: const Text('Detect again'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      value: c.mode,
                      isExpanded: true,
                      decoration: const InputDecoration(
                          labelText: 'Print method',
                          border: OutlineInputBorder()),
                      items: const [
                        DropdownMenuItem(
                            value: 'auto', child: Text('Auto (from printer name)')),
                        DropdownMenuItem(
                            value: 'raw',
                            child: Text('Thermal receipt printer (direct)')),
                        DropdownMenuItem(
                            value: 'pdf',
                            child: Text('Normal printer (Windows driver)')),
                      ],
                      onChanged: (v) {
                        c.mode = v ?? 'auto';
                        _save();
                      },
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 6, bottom: 8),
                      child: Text(
                        'In use: ${ReceiptPrinter.modeFor(c.mode, c.printer) == 'raw' ? 'thermal (direct)' : 'normal (driver)'}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Print receipt automatically after a sale'),
                      value: c.autoPrint,
                      onChanged: (v) {
                        c.autoPrint = v;
                        _save();
                      },
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Cut the paper after each receipt'),
                      subtitle: const Text('Thermal (direct) only'),
                      value: c.cut,
                      onChanged: (v) {
                        c.cut = v;
                        _save();
                      },
                    ),
                    const SizedBox(height: 8),
                    const Text('Cash drawer', style: TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    Text(
                      'The drawer plugs into the receipt printer and opens when the printer sends it a pulse. '
                      'It opens the moment the sale is saved (it does not wait for the receipt).',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    SegmentedButton<String>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(value: 'off', label: Text('Never')),
                        ButtonSegment(value: 'cash', label: Text('Cash sales')),
                        ButtonSegment(value: 'all', label: Text('Every sale')),
                      ],
                      selected: {c.drawerMode},
                      onSelectionChanged: (s) {
                        c.drawerMode = s.first;
                        _save();
                      },
                    ),
                    if (c.drawer && ReceiptPrinter.modeFor(c.mode, c.printer) != 'raw')
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          'The drawer needs the printer in thermal (direct) mode. Set "Print method" above to Thermal.',
                          style: TextStyle(color: Theme.of(context).colorScheme.error),
                        ),
                      ),
                    const SizedBox(height: 12),
                    Row(children: [
                      const Expanded(child: Text('Drawer is wired to')),
                      SegmentedButton<int>(
                        showSelectedIcon: false,
                        segments: const [
                          ButtonSegment(value: 0, label: Text('Pin 2')),
                          ButtonSegment(value: 1, label: Text('Pin 5')),
                        ],
                        selected: {c.drawerPin},
                        onSelectionChanged: (s) {
                          c.drawerPin = s.first;
                          _save();
                        },
                      ),
                    ]),
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        'If "Open cash drawer now" does nothing, try Pin 5, then a longer pulse. '
                        'Also check that the drawer cable is in the printer\'s DK / drawer socket (not the phone socket).',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(children: [
                      Expanded(child: Text('Pulse length: ${c.drawerPulseMs} ms')),
                      Expanded(
                        flex: 2,
                        child: Slider(
                          min: 50,
                          max: 400,
                          divisions: 7,
                          value: c.drawerPulseMs.clamp(50, 400).toDouble(),
                          onChanged: (v) => setState(() => c.drawerPulseMs = v.round()),
                          onChangeEnd: (_) => _save(),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: (_busy || c.printer.isEmpty) ? null : _test,
                      icon: const Icon(Icons.print),
                      label: const Text('Print a test receipt'),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: (_busy || c.printer.isEmpty) ? null : _drawer,
                      icon: const Icon(Icons.point_of_sale),
                      label: const Text('Open cash drawer now'),
                    ),
                    if (_msg.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 16),
                        child: Text(_msg),
                      ),
                  ],
                ),
    );
  }
}
