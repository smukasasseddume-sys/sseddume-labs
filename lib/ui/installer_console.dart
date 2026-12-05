import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../cloud/cloud_auth.dart';
import 'common.dart';

typedef _Item = Map<String, dynamic>;

/// Asks for the installer password. If it is right, opens the console that manages every business.
Future<void> openInstallerConsole(BuildContext context) async {
  final pw = TextEditingController();
  var busy = false;
  final r = await showDialog<({String pw, List<_Item> items})>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        title: Text(ctx.tr('installer_console')),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(ctx.tr('installer_console_hint')),
            const SizedBox(height: 12),
            TextField(
              controller: pw,
              obscureText: true,
              autofocus: true,
              decoration: deco(ctx.tr('installer_password'), icon: Icons.admin_panel_settings),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: busy ? null : () => Navigator.pop(ctx), child: Text(ctx.tr('cancel'))),
          FilledButton(
            onPressed: busy
                ? null
                : () async {
                    if (pw.text.isEmpty) return;
                    setS(() => busy = true);
                    try {
                      final items = await CloudAuth.installerList(pw.text);
                      if (ctx.mounted) Navigator.pop(ctx, (pw: pw.text, items: items));
                    } catch (e) {
                      setS(() => busy = false);
                      if (ctx.mounted) toast(ctx, errMsg(ctx, e));
                    }
                  },
            child: Text(busy ? '...' : ctx.tr('done')),
          ),
        ],
      ),
    ),
  );
  pw.dispose();
  if (r != null && context.mounted) {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => InstallerConsoleScreen(password: r.pw, items: r.items)));
  }
}

class InstallerConsoleScreen extends StatefulWidget {
  final String password;
  final List<_Item> items;
  const InstallerConsoleScreen({super.key, required this.password, required this.items});
  @override
  State<InstallerConsoleScreen> createState() => _InstallerConsoleScreenState();
}

class _InstallerConsoleScreenState extends State<InstallerConsoleScreen> {
  late List<_Item> _items = widget.items;
  bool _busy = false;

  Future<void> _reload() async {
    try {
      final items = await CloudAuth.installerList(widget.password);
      if (mounted) setState(() => _items = items);
    } catch (e) {
      if (mounted) toast(context, errMsg(context, e));
    }
  }

  Future<String?> _ask(String title, {String? hint, bool obscure = false}) async {
    final c = TextEditingController();
    final r = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(controller: c, obscureText: obscure, autofocus: true, decoration: deco(title, hint: hint)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: Text(ctx.tr('done'))),
        ],
      ),
    );
    c.dispose();
    return (r == null || r.isEmpty) ? null : r;
  }

  Future<bool> _confirm(String title) async {
    final r = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(ctx.tr('installer_confirm')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ctx.tr('done'))),
        ],
      ),
    );
    return r == true;
  }

  Future<void> _act(_Item it, String op, {String text = ''}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await CloudAuth.installerAct(
          installer: widget.password, licenseKey: '${it['license_key']}', op: op, text: text);
      if (mounted) toast(context, context.tr('installer_saved'));
      await _reload();
    } catch (e) {
      if (mounted) toast(context, errMsg(context, e));
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _newLicense() async {
    final words = await _ask(context.tr('plan_words'), hint: context.tr('plan_hint'));
    if (words == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final r = await CloudAuth.issueLicense(installer: widget.password, planText: words);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(ctx.tr('license_key')),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            SelectableText(r.key, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            Text(ctx.tr('license_made', {'w': '${r.workers}', 'p': '${r.devices}'})),
          ]),
          actions: [
            TextButton(
              onPressed: () => Clipboard.setData(ClipboardData(text: r.key)),
              child: Text(ctx.tr('installer_copy')),
            ),
            FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.tr('done'))),
          ],
        ),
      );
      await _reload();
    } catch (e) {
      if (mounted) toast(context, errMsg(context, e));
    }
    if (mounted) setState(() => _busy = false);
  }

  Widget _card(_Item it) {
    final t = context.tr;
    final hint = Theme.of(context).hintColor;
    final hasShop = it['has_shop'] == true;
    final suspended = it['status'] != 'ACTIVE';
    final blocked = it['blocked'] == true;
    final statusText = suspended ? t('st_suspended') : (blocked ? t('st_expired') : t('st_active'));
    final statusColor = blocked ? Colors.red : kGreen;
    final expires = it['expires_at'] as String?;
    final shopCode = it['shop_code'] as String?;
    final note = it['note'] as String?;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text(
                hasShop ? '${it['shop_name'] ?? ''}' : t('installer_unused'),
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
              ),
            ),
            Chip(
              label: Text(statusText, style: TextStyle(color: statusColor, fontWeight: FontWeight.w700)),
              visualDensity: VisualDensity.compact,
            ),
          ]),
          Row(children: [
            Expanded(child: SelectableText('${it['license_key']}', style: const TextStyle(fontWeight: FontWeight.w600))),
            IconButton(
              icon: const Icon(Icons.copy, size: 18),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: '${it['license_key']}'));
                toast(context, t('installer_copied'));
              },
            ),
          ]),
          if (shopCode != null) Text('${t('shop_code')}: $shopCode', style: TextStyle(color: hint)),
          Text(
            t('installer_usage', {
              'w': '${it['workers_used']}',
              'mw': '${it['max_workers']}',
              'd': '${it['devices_used']}',
              'md': '${it['max_devices']}',
            }),
            style: TextStyle(color: hint),
          ),
          if (expires != null) Text(t('license_until', {'d': expires.substring(0, 10)}), style: TextStyle(color: hint)),
          if (note != null && note.isNotEmpty) Text(note, style: TextStyle(color: hint, fontSize: 12)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 4, children: [
            OutlinedButton(
              onPressed: _busy
                  ? null
                  : () async {
                      if (suspended) {
                        await _act(it, 'activate');
                      } else if (await _confirm(t('act_suspend'))) {
                        await _act(it, 'suspend');
                      }
                    },
              child: Text(suspended ? t('act_activate') : t('act_suspend')),
            ),
            OutlinedButton(
              onPressed: _busy
                  ? null
                  : () async {
                      final w = await _ask(t('act_extend'), hint: t('ask_extend_hint'));
                      if (w != null) await _act(it, 'extend', text: w);
                    },
              child: Text(t('act_extend')),
            ),
            OutlinedButton(
              onPressed: _busy
                  ? null
                  : () async {
                      final w = await _ask(t('act_plan'), hint: t('plan_hint'));
                      if (w != null) await _act(it, 'plan', text: w);
                    },
              child: Text(t('act_plan')),
            ),
            if (hasShop)
              OutlinedButton(
                onPressed: _busy ? null : () => _act(it, 'free_phones'),
                child: Text(t('act_free')),
              ),
            if (hasShop)
              OutlinedButton(
                onPressed: _busy
                    ? null
                    : () async {
                        final p = await _ask(t('act_reset'), obscure: true);
                        if (p != null) await _act(it, 'reset_owner', text: p);
                      },
                child: Text(t('act_reset')),
              ),
            if (!hasShop)
              OutlinedButton(
                onPressed: _busy
                    ? null
                    : () async {
                        if (await _confirm(t('act_delete'))) await _act(it, 'delete_unused');
                      },
                child: Text(t('act_delete')),
              ),
          ]),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.tr;
    return Scaffold(
      appBar: AppBar(
        title: Text(t('installer_console')),
        actions: [IconButton(icon: const Icon(Icons.refresh), onPressed: _busy ? null : _reload)],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _busy ? null : _newLicense,
        icon: const Icon(Icons.add),
        label: Text(t('installer_new')),
      ),
      body: RefreshIndicator(
        onRefresh: _reload,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
          children: [
            const Center(child: SseddumeMark(size: 56)),
            const SizedBox(height: 12),
            if (_items.isEmpty) Center(child: Text(t('installer_empty'))) else ..._items.map(_card),
          ],
        ),
      ),
    );
  }
}
