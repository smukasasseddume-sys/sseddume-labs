import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../cloud/efris.dart';
import '../core/util.dart';
import '../data/efris_repo.dart';
import '../data/models.dart';
import '../data/repo.dart';
import 'common.dart';

/// URA EFRIS: connect the shop to Uganda Revenue Authority, register products, and see sales still waiting.
/// Owner only. The certificate goes straight to the server (encrypted there); this phone never keeps it.
class EfrisScreen extends StatefulWidget {
  const EfrisScreen({super.key});
  @override
  State<EfrisScreen> createState() => _EfrisScreenState();
}

class _EfrisScreenState extends State<EfrisScreen> {
  final _c = <String, TextEditingController>{
    for (final k in [
      'tin',
      'device_no',
      'legal_name',
      'business_name',
      'address',
      'phone',
      'email',
      'branch_id',
      'default_unit',
      'default_category',
      'industry_code',
      'data_source',
    ])
      k: TextEditingController(),
  };
  final _p12Password = TextEditingController();

  bool _loading = true;
  bool _busy = false;
  bool _enabled = false;
  bool _hasKey = false;
  String _keyHint = '';
  String _mode = 'test';
  String _invoiceKind = '1';
  String? _fileName;
  List<int>? _fileBytes;
  String _msg = '';
  bool _msgBad = false;
  List<Map<String, Object?>> _queue = [];
  int _done = 0;
  int _unregistered = 0;

  @override
  void initState() {
    super.initState();
    DataBus.i.addListener(_loadLocal);
    _load();
  }

  @override
  void dispose() {
    DataBus.i.removeListener(_loadLocal);
    for (final c in _c.values) {
      c.dispose();
    }
    _p12Password.dispose();
    super.dispose();
  }

  void _say(String m, {bool bad = false}) {
    if (!mounted) return;
    setState(() {
      _msg = m;
      _msgBad = bad;
    });
  }

  Future<void> _loadLocal() async {
    final q = await EfrisRepo.queue();
    final d = await EfrisRepo.doneCount();
    final u = await EfrisRepo.unregistered();
    if (!mounted) return;
    setState(() {
      _queue = q;
      _done = d;
      _unregistered = u.length;
    });
  }

  Future<void> _load() async {
    await _loadLocal();
    final r = await Efris.status();
    if (!mounted) return;
    if (r.ok) {
      final d = r.data;
      setState(() {
        for (final e in _c.entries) {
          e.value.text = '${d[e.key] ?? ''}';
        }
        if ((_c['industry_code']!.text).isEmpty) _c['industry_code']!.text = '101';
        if ((_c['data_source']!.text).isEmpty) _c['data_source']!.text = '103';
        _enabled = d['enabled'] == true;
        _hasKey = d['has_key'] == true;
        _keyHint = '${d['key_hint'] ?? ''}';
        _mode = d['mode'] == 'live' ? 'live' : 'test';
        _invoiceKind = '${d['invoice_kind'] ?? '1'}' == '2' ? '2' : '1';
        _loading = false;
      });
      // keep this phone's copy of the TIN (printed on receipts) up to date
      await context.app.setEfris(on: context.app.efrisOn, tin: '${d['tin'] ?? ''}');
    } else {
      setState(() => _loading = false);
      _say(r.text, bad: true);
    }
  }

  Future<void> _pick() async {
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['pfx', 'p12'],
        withData: true,
      );
      if (res == null || res.files.isEmpty) return;
      final f = res.files.first;
      if (f.bytes == null) {
        _say('Could not read that file.', bad: true);
        return;
      }
      setState(() {
        _fileName = f.name;
        _fileBytes = f.bytes;
      });
    } catch (e) {
      _say('Could not open the file picker: $e', bad: true);
    }
  }

  Future<void> _save({bool? enable}) async {
    if (_busy) return;
    if (_fileBytes != null && _p12Password.text.isEmpty) {
      _say('Enter the password of the certificate file.', bad: true);
      return;
    }
    setState(() {
      _busy = true;
      _msg = '';
    });
    final on = enable ?? _enabled;
    final r = await Efris.save(
      {
        'enabled': on,
        'mode': _mode,
        'invoice_kind': _invoiceKind,
        for (final e in _c.entries) e.key: e.value.text.trim(),
      },
      p12: _fileBytes,
      p12Password: _p12Password.text,
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) {
      _say(r.text, bad: true);
      return;
    }
    final d = r.data;
    setState(() {
      _enabled = d['enabled'] == true;
      _hasKey = d['has_key'] == true;
      _keyHint = '${d['key_hint'] ?? ''}';
      _fileBytes = null;
      _fileName = null;
      _p12Password.clear();
    });
    await context.app.setEfris(on: _enabled, tin: _c['tin']!.text.trim());
    if (mounted) await Repo.auditSetting(context.me, 'efris', _enabled ? 'on ($_mode)' : 'off');
    _say(_enabled ? 'Saved. Sales are now sent to URA ($_mode).' : 'Saved. EFRIS is off.');
  }

  Future<void> _test() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _msg = '';
    });
    final r = await Efris.test();
    if (!mounted) return;
    setState(() => _busy = false);
    if (!r.ok) {
      _say(r.text, bad: true);
      return;
    }
    final d = r.data;
    final name = '${d['legal_name'] ?? ''}';
    _say('Connected to URA (${d['mode']}). ${name.isEmpty ? '' : 'Taxpayer: $name.'}');
    if (name.isNotEmpty && _c['legal_name']!.text.trim().isEmpty) {
      setState(() => _c['legal_name']!.text = name);
    }
  }

  Future<void> _register() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _msg = '';
    });
    final list = await EfrisRepo.unregistered();
    final r = await Efris.registerProducts(list);
    await _loadLocal();
    if (!mounted) return;
    setState(() => _busy = false);
    if (r.error != null) {
      _say('Registered ${r.done}. Stopped: ${r.error}', bad: true);
    } else if (r.problems.isNotEmpty) {
      final first = r.problems.entries.first;
      _say('Registered ${r.done}. ${r.problems.length} not accepted. First: ${first.value}', bad: true);
    } else {
      _say('Registered ${r.done} products with URA.');
    }
  }

  Future<void> _retry(String id) async {
    await EfrisRepo.retry(id);
    final f = await Efris.submit(id);
    await _loadLocal();
    _say(f.done ? 'Sent. FDN ${f.fdn}' : (f.error ?? 'Not sent yet.'), bad: !f.done);
  }

  Future<void> _retryAll() async {
    if (_busy) return;
    setState(() => _busy = true);
    for (final q in _queue.where((q) => q['efris_state'] == 'failed')) {
      await EfrisRepo.retry(q['id'] as String);
    }
    final n = await Efris.sendPending();
    await _loadLocal();
    if (!mounted) return;
    setState(() => _busy = false);
    _say(n > 0 ? 'Sent $n sale${n == 1 ? '' : 's'} to URA.' : 'Nothing was accepted yet. See the reason on each sale.', bad: n == 0);
  }

  Widget _field(String key, String label, {String? hint, TextInputType? type}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(controller: _c[key], keyboardType: type, decoration: deco(label, hint: hint)),
      );

  String _stateText(Map<String, Object?> q) {
    switch (q['efris_state']) {
      case 'pending':
        return 'Waiting for URA';
      case 'failed':
        return 'URA refused';
      case 'credit_todo':
        return 'Voided: credit note needed';
      case 'credit_wait':
        return 'Credit note awaiting URA';
      case 'credit_failed':
        return 'URA rejected the credit note';
    }
    return '${q['efris_state']}';
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return Scaffold(appBar: AppBar(title: const Text('URA EFRIS')), body: const Center(child: CircularProgressIndicator()));
    final failed = _queue.where((q) => q['efris_state'] == 'failed').length;
    final waiting = _queue.where((q) => q['efris_state'] == 'pending').length;
    return Scaffold(
      appBar: AppBar(title: const Text('URA EFRIS')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(color: panel(context), borderRadius: BorderRadius.circular(14)),
          child: Row(children: [
            Icon(_enabled ? Icons.verified : Icons.block, color: _enabled ? kGreen : Theme.of(context).hintColor),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                _enabled
                    ? 'EFRIS is ON ($_mode). Every sale is sent to URA and the receipt shows the FDN. $_done sale${_done == 1 ? '' : 's'} fiscalised.'
                    : 'EFRIS is OFF. Fill in the details below, upload the certificate, test, then switch it on.',
              ),
            ),
          ]),
        ),
        if (_msg.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(_msg, style: TextStyle(color: _msgBad ? kDebt : kGreen, fontWeight: FontWeight.w600)),
          ),
        const SizedBox(height: 20),
        const Text('Server', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        SegmentedButton<String>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: 'test', label: Text('Test (sandbox)')),
            ButtonSegment(value: 'live', label: Text('Live')),
          ],
          selected: {_mode},
          onSelectionChanged: (s) => setState(() => _mode = s.first),
        ),
        if (_mode == 'live')
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Live sales are real tax documents at URA and cannot be undone here.',
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
        const SizedBox(height: 20),
        const Text('Taxpayer (as registered with URA)', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        _field('tin', 'TIN', type: TextInputType.number),
        _field('device_no', 'Device number', hint: 'from the EFRIS portal'),
        _field('legal_name', 'Legal name'),
        _field('business_name', 'Business name (on receipts)'),
        _field('address', 'Address'),
        _field('phone', 'Phone', type: TextInputType.phone),
        _field('email', 'Email', type: TextInputType.emailAddress),
        _field('branch_id', 'Branch ID (optional)'),
        const SizedBox(height: 8),
        const Text('Defaults for products', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        _field('default_category', 'URA commodity category', hint: 'used when a product has none'),
        _field('default_unit', 'URA measure-unit code', hint: 'e.g. the code for "piece"'),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('Advanced (leave as is unless URA told you otherwise)'),
          children: [
            const SizedBox(height: 8),
            _field('industry_code', 'Invoice industry code'),
            _field('data_source', 'Data source code'),
            Align(alignment: Alignment.centerLeft, child: Text('Document kind', style: Theme.of(context).textTheme.bodySmall)),
            const SizedBox(height: 4),
            SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: '1', label: Text('Invoice')),
                ButtonSegment(value: '2', label: Text('Receipt')),
              ],
              selected: {_invoiceKind},
              onSelectionChanged: (s) => setState(() => _invoiceKind = s.first),
            ),
            const SizedBox(height: 12),
          ],
        ),
        const SizedBox(height: 12),
        const Text('Certificate', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(
          _hasKey
              ? 'Saved on the server${_keyHint.isEmpty ? '' : ' ($_keyHint)'}. Choose a file only to replace it.'
              : 'Not saved yet. Choose the .pfx / .p12 file you downloaded from the EFRIS portal.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _busy ? null : _pick,
          icon: const Icon(Icons.attach_file),
          label: Text(_fileName ?? 'Choose certificate file'),
        ),
        if (_fileBytes != null) ...[
          const SizedBox(height: 12),
          TextField(controller: _p12Password, obscureText: true, decoration: deco('Certificate password')),
        ],
        const SizedBox(height: 20),
        Row(children: [
          Expanded(
            child: FilledButton(
              onPressed: _busy ? null : () => _save(),
              child: const Padding(padding: EdgeInsets.all(10), child: Text('Save')),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: OutlinedButton(
              onPressed: (_busy || !_hasKey) ? null : _test,
              child: const Padding(padding: EdgeInsets.all(10), child: Text('Test connection')),
            ),
          ),
        ]),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Send every sale to URA'),
          subtitle: const Text('Saved settings and a certificate are needed first.'),
          value: _enabled,
          onChanged: (_busy || !_hasKey) ? null : (v) => _save(enable: v),
        ),
        if (_busy) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
        const Divider(height: 32),
        const Text('Products', style: TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(
          _unregistered == 0
              ? 'All products are known to URA.'
              : '$_unregistered product${_unregistered == 1 ? '' : 's'} not yet registered with URA. They are also registered automatically with their first sale.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: (_busy || !_enabled || _unregistered == 0) ? null : _register,
          icon: const Icon(Icons.cloud_upload),
          label: const Text('Register products with URA'),
        ),
        const Divider(height: 32),
        Row(children: [
          const Expanded(child: Text('Sales not finished', style: TextStyle(fontWeight: FontWeight.w700))),
          if (waiting + failed > 0)
            TextButton(onPressed: _busy ? null : _retryAll, child: const Text('Send all now')),
        ]),
        if (_queue.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text('Nothing waiting. Every sale is with URA.', style: Theme.of(context).textTheme.bodySmall),
          ),
        for (final q in _queue)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('${fmtMoney(q['total'] as int)} · ${fmtDateTime(q['created_at'] as int)}'),
            subtitle: Text(
              '${_stateText(q)}${(q['efris_err'] as String?)?.isNotEmpty == true ? '\n${q['efris_err']}' : ''}',
              style: TextStyle(color: q['efris_state'] == 'failed' ? kDebt : null),
            ),
            isThreeLine: (q['efris_err'] as String?)?.isNotEmpty == true,
            trailing: (q['efris_state'] == 'pending' || q['efris_state'] == 'failed')
                ? IconButton(
                    tooltip: 'Send now',
                    icon: const Icon(Icons.refresh),
                    onPressed: _busy ? null : () => _retry(q['id'] as String),
                  )
                : null,
          ),
        const SizedBox(height: 24),
      ]),
    );
  }
}
