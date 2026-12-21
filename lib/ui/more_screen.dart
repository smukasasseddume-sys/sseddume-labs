import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../core/backup.dart';
import '../core/util.dart';
import '../data/models.dart';
import '../data/repo.dart';
import 'common.dart';
import 'installer_console.dart';
import '../cloud/cloud_auth.dart';
import 'cash_close_screen.dart';
import 'efris_screen.dart';
import 'pay_screen.dart';
import 'cloud_screens.dart';
import 'expenses_screen.dart';
import 'suppliers_screen.dart';

class MoreScreen extends StatelessWidget {
  const MoreScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final me = context.me;
    return Scaffold(
      appBar: AppBar(title: Text(t('more'))),
      body: ListView(children: [
        ListTile(
          leading: const CircleAvatar(backgroundColor: kBrand, child: Icon(Icons.person, color: Colors.white)),
          title: Text(me.displayName),
          subtitle: Text('@${me.username} · ${t('role_${me.role.name}')}'),
        ),
        const SyncTile(),
        const Divider(),
        if (me.has(Perm.closeCash))
          ListTile(
            leading: const Icon(Icons.lock_clock),
            title: Text(t('close_cash')),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CashCloseScreen())),
          ),
        if (me.has(Perm.settings) && context.app.cloudAvailable)
          ListTile(
            leading: const Icon(Icons.verified),
            title: Text(t('efris_title')),
            subtitle: Text(context.app.efrisOn ? t('efris_on_short') : t('efris_off_short')),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const EfrisScreen())),
          ),
        if (me.has(Perm.expenses))
          ListTile(
            leading: const Icon(Icons.receipt_long),
            title: Text(t('expenses')),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ExpensesScreen())),
          ),
        if (me.has(Perm.suppliers))
          ListTile(
            leading: const Icon(Icons.local_shipping),
            title: Text(t('suppliers')),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SuppliersScreen())),
          ),
        if (me.has(Perm.team))
          ListTile(
            leading: const Icon(Icons.groups),
            title: Text(t('team')),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const TeamScreen())),
          ),
        if (me.has(Perm.team))
          ListTile(
            leading: const Icon(Icons.history),
            title: Text(t('audit')),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AuditScreen())),
          ),
        if (me.has(Perm.settings)) ...[
          ListTile(
            leading: const Icon(Icons.cloud_upload),
            title: const Text('Save a backup copy'),
            subtitle: FutureBuilder<String?>(
              future: Repo.getSetting('last_backup'),
              builder: (c, s) {
                final ms = int.tryParse(s.data ?? '');
                final when = ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
                final old = when == null || DateTime.now().difference(when).inDays >= 7;
                return Text(
                  when == null
                      ? 'Not saved yet. Keep a copy on your own Google Drive or SD card.'
                      : 'Last saved ${when.toString().substring(0, 16)}${old ? ' (over a week ago)' : ''}',
                  style: TextStyle(color: old ? Colors.red.shade700 : null),
                );
              },
            ),
            onTap: () => _backup(context),
          ),
          ListTile(
            leading: const Icon(Icons.settings_backup_restore),
            title: const Text('Restore from a backup'),
            onTap: () => _restore(context),
          ),
        ],
        ListTile(
          leading: const Icon(Icons.key),
          title: Text(t('change_password')),
          onTap: () => _changePassword(context),
        ),
        ListTile(
          leading: const Icon(Icons.settings),
          title: Text(t('settings')),
          onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen())),
        ),
        ListTile(
          leading: const Icon(Icons.logout),
          title: Text(t('logout')),
          onTap: () async {
            if (await confirmDialog(context, t('logout'))) {
              await context.app.logout();
            }
          },
        ),
      ]),
    );
  }
}

Future<void> _backup(BuildContext context) async {
  try {
    final name = await Backup.save(shop: context.app.shopName);
    if (context.mounted && name != null) toast(context, 'Backup saved: $name');
  } catch (e) {
    if (context.mounted) toast(context, errMsg(context, e));
  }
}

Future<void> _restore(BuildContext context) async {
  final linked = context.app.cloudLinked;
  final ok = await confirmDialog(context, 'Restore from a backup?',
      body: linked
          ? 'Your shop also keeps its data online, so use this only if this phone lost its data. Everything on this phone is replaced by the backup, then the latest records come back from online.'
          : 'Everything on this phone is replaced by the backup file. Records made after that backup will be lost.');
  if (!ok || !context.mounted) return;
  try {
    if (!await Backup.restore() || !context.mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('Backup restored'),
        content: const Text('The app will close now. Open it again and sign in.'),
        actions: [
          FilledButton(
            onPressed: () => (Platform.isAndroid || Platform.isIOS) ? SystemNavigator.pop() : exit(0),
            child: const Text('Close app'),
          ),
        ],
      ),
    );
  } catch (e) {
    if (context.mounted) toast(context, errMsg(context, e));
  }
}

Future<void> _changePassword(BuildContext context) async {
  final oldPw = TextEditingController();
  final newPw = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(ctx.tr('change_password')),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: oldPw, obscureText: true, decoration: deco(ctx.tr('old_password'))),
        const SizedBox(height: 10),
        TextField(controller: newPw, obscureText: true, decoration: deco(ctx.tr('new_password'))),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.tr('cancel'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ctx.tr('save'))),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  if (newPw.text.length < 4) {
    toast(context, context.tr('pw_short'));
    return;
  }
  try {
    await Repo.changePassword(context.me, oldPw.text, newPw.text);
    if (context.mounted) toast(context, context.tr('saved'));
  } catch (e) {
    if (context.mounted) toast(context, errMsg(context, e));
  }
}

/// Owner-only: who did what and when (sales voids, price edits, stock counts, logins of the team...).
class AuditScreen extends StatefulWidget {
  const AuditScreen({super.key});
  @override
  State<AuditScreen> createState() => _AuditScreenState();
}

class _AuditScreenState extends State<AuditScreen> {
  List<Map<String, Object?>> _rows = [];

  @override
  void initState() {
    super.initState();
    Repo.auditLog().then((r) {
      if (mounted) setState(() => _rows = r);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return Scaffold(
      appBar: AppBar(title: Text(t('audit'))),
      body: _rows.isEmpty
          ? Center(child: Text(t('no_activity')))
          : ListView.builder(
              itemCount: _rows.length,
              itemBuilder: (_, i) {
                final r = _rows[i];
                final detail = r['detail'] as String?;
                return ListTile(
                  dense: true,
                  title: Text('${r['action']}${detail == null ? '' : ' · $detail'}'),
                  subtitle: Text('${fmtDateTime(r['created_at'] as int)} · ${r['who'] ?? ''}'),
                );
              },
            ),
    );
  }
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _shop;
  late final TextEditingController _phone, _addr, _foot;
  late final TextEditingController _float;

  @override
  void initState() {
    super.initState();
    _shop = TextEditingController(text: context.app.shopName);
    _phone = TextEditingController(text: context.app.shopPhone);
    _addr = TextEditingController(text: context.app.shopAddress);
    _foot = TextEditingController(text: context.app.receiptFooter);
    final f = context.app.openingFloat;
    _float = TextEditingController(text: f == 0 ? '' : '$f');
  }

  @override
  void dispose() {
    _shop.dispose();
    _float.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final app = context.app;
    final isOwner = app.user!.has(Perm.settings);
    return Scaffold(
      appBar: AppBar(title: Text(t('settings'))),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(t('language')),
        const SizedBox(height: 8),
        const LangChips(),
        const SizedBox(height: 24),
        Text(t('appearance')),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 4, children: [
          for (final m in ['system', 'light', 'dark', 'black', 'contrast'])
            ChoiceChip(
              label: Text(t('th_$m')),
              selected: app.themeMode == m,
              onSelected: (_) => app.setThemeMode(m),
            ),
        ]),
        const SizedBox(height: 12),
        Wrap(spacing: 12, runSpacing: 12, children: [
          for (final e in kPalettes.entries)
            Tooltip(
              message: t('col_${e.key}'),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () => app.setThemeColor(e.key),
                child: CircleAvatar(
                  radius: 20,
                  backgroundColor: e.value,
                  child: app.themeColor == e.key ? const Icon(Icons.check, color: Colors.white) : null,
                ),
              ),
            ),
        ]),
        if (isOwner && app.cloudAvailable) ...[
          const SizedBox(height: 24),
          Text(t('cloud_title')),
          const SizedBox(height: 8),
          if (app.cloudLinked) ...[
            const ShopCodeTile(),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.payments),
              title: Text(t('pay_more_title')),
              subtitle: Text(t('pay_more_short')),
              onTap: () => openPayScreen(context),
            ),
          ] else
            FilledButton.icon(
              onPressed: () => showConnectCloud(context),
              icon: const Icon(Icons.cloud_upload),
              label: Padding(padding: const EdgeInsets.all(10), child: Text(t('cloud_connect'))),
            ),
        ],
        if (isOwner) ...[
          const SizedBox(height: 24),
          TextField(controller: _shop, decoration: deco(t('shop_name'))),
          const SizedBox(height: 8),
          TextField(controller: _phone, keyboardType: TextInputType.phone, decoration: deco('Phone on receipts')),
          const SizedBox(height: 8),
          TextField(controller: _addr, decoration: deco('Address on receipts')),
          const SizedBox(height: 8),
          TextField(controller: _foot, decoration: deco('Message at the bottom, e.g. Thank you for shopping with us')),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(
              onPressed: () async {
                if (_shop.text.trim().isEmpty) return;
                await app.setShopName(_shop.text.trim());
                await app.setReceiptInfo(_phone.text.trim(), _addr.text.trim(), _foot.text.trim());
                await Repo.auditSetting(context.me, 'shop_name', _shop.text.trim());
                if (context.mounted) toast(context, context.tr('saved'));
              },
              child: Text(t('save')),
            ),
          ),
          const SizedBox(height: 16),
          Text(t('rounding')),
          Text(t('round_hint'), style: TextStyle(color: Theme.of(context).hintColor)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            for (final r in [1, 50, 100])
              ChoiceChip(
                label: Text(r == 1 ? t('no_rounding') : '$r'),
                selected: app.rounding == r,
                onSelected: (_) async {
                  await app.setRounding(r);
                  if (context.mounted) await Repo.auditSetting(context.me, 'rounding', '$r');
                  if (mounted) setState(() {});
                },
              ),
          ]),
          const SizedBox(height: 16),
          Text(t('pm_title')),
          Text(t('pm_hint'), style: TextStyle(color: Theme.of(context).hintColor)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            for (final m in const ['retail', 'wholesale', 'both'])
              ChoiceChip(
                label: Text(t('pm_$m')),
                selected: app.priceMode == m,
                onSelected: (_) async {
                  await app.setPriceMode(m);
                  if (context.mounted) await Repo.auditSetting(context.me, 'price_mode', m);
                  if (mounted) setState(() {});
                },
              ),
          ]),
          const SizedBox(height: 16),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(t('block_oversell')),
            subtitle: Text(t('block_oversell_hint')),
            value: app.blockOversell,
            onChanged: (v) async {
              await app.setBlockOversell(v);
              if (context.mounted) await Repo.auditSetting(context.me, 'block_oversell', '$v');
            },
          ),
          const SizedBox(height: 8),
          moneyField(_float, t('opening_float')),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () async {
                await app.setOpeningFloat(int.tryParse(_float.text) ?? 0);
                if (context.mounted) await Repo.auditSetting(context.me, 'opening_float', _float.text);
                if (context.mounted) toast(context, context.tr('saved'));
              },
              child: Text(t('save')),
            ),
          ),
        ],
        const SizedBox(height: 24),
        if (app.cloudAvailable)
          ListTile(
            leading: const Icon(Icons.admin_panel_settings),
            title: Text(t('installer_console')),
            subtitle: Text(t('installer_console_short')),
            onTap: () => openInstallerConsole(context),
          ),
        const SizedBox(height: 12),
        const SupportCard(),
        const SizedBox(height: 24),
        Text(t('about_text'), style: TextStyle(color: Theme.of(context).hintColor)),
      ]),
    );
  }
}

class TeamScreen extends StatefulWidget {
  const TeamScreen({super.key});
  @override
  State<TeamScreen> createState() => _TeamScreenState();
}

class _TeamScreenState extends State<TeamScreen> {
  List<AppUser> _users = [];

  @override
  void initState() {
    super.initState();
    DataBus.i.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    DataBus.i.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final r = await Repo.users();
    if (mounted) setState(() => _users = r);
  }

  Future<void> _add() async {
    final name = TextEditingController();
    final user = TextEditingController();
    final pass = TextEditingController();
    Role role = Role.cashier;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(ctx.tr('add_worker')),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: name, autofocus: true, decoration: deco(ctx.tr('your_name'))),
              const SizedBox(height: 10),
              TextField(controller: user, autocorrect: false, decoration: deco(ctx.tr('username'))),
              const SizedBox(height: 10),
              TextField(controller: pass, decoration: deco(ctx.tr('password'))),
              const SizedBox(height: 10),
              Wrap(spacing: 6, children: [
                for (final r in [Role.manager, Role.cashier, Role.stock])
                  ChoiceChip(
                    label: Text(ctx.tr('role_${r.name}')),
                    selected: role == r,
                    onSelected: (_) => setS(() => role = r),
                  ),
              ]),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(ctx.tr('cancel'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(ctx.tr('save'))),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;
    if (name.text.trim().isEmpty || user.text.trim().isEmpty || pass.text.length < 4) {
      toast(context, context.tr('fill_all'));
      return;
    }
    if (context.app.cloudLinked) {
      if (pass.text.length < 6) {
        toast(context, context.tr('pw_short_cloud'));
        return;
      }
      try {
        await CloudAuth.upsertMember(
          localId: newId(),
          username: user.text,
          displayName: name.text.trim(),
          role: role.name,
          password: pass.text,
        );
        if (mounted) toast(context, context.tr('saved'));
      } catch (e) {
        if (mounted) toast(context, errMsg(context, e));
      }
      return;
    }
    try {
      await Repo.addUser(
        name: name.text.trim(),
        username: user.text,
        password: pass.text,
        role: role,
        by: context.me,
      );
    } catch (e) {
      if (mounted) toast(context, errMsg(context, e));
    }
  }

  /// A worker made before the shop went to the cloud needs a cloud account (set a password once).
  Future<void> _enroll(AppUser u) async {
    final pw = await askText(context, context.tr('new_cloud_password'), label: context.tr('password'));
    if (pw == null || !mounted) return;
    if (pw.length < 6) {
      toast(context, context.tr('pw_short_cloud'));
      return;
    }
    try {
      await CloudAuth.upsertMember(
        localId: u.id,
        username: u.username,
        displayName: u.displayName,
        role: u.role.name,
        password: pw,
        active: u.active,
        setPerms: u.custom != null,
        perms: u.custom,
      );
      if (mounted) toast(context, context.tr('saved'));
    } catch (e) {
      if (mounted) toast(context, errMsg(context, e));
    }
  }

  Future<void> _options(AppUser u) async {
    if (context.app.cloudLinked && !u.cloud) {
      await _enroll(u);
      return;
    }
    final what = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.rule),
            title: Text(ctx.tr('perms')),
            onTap: () => Navigator.pop(ctx, 'perms'),
          ),
          ListTile(
            leading: const Icon(Icons.key),
            title: Text(ctx.tr('reset_password')),
            onTap: () => Navigator.pop(ctx, 'pw'),
          ),
        ]),
      ),
    );
    if (!mounted) return;
    if (what == 'perms') await _permissions(u);
    if (what == 'pw') await _reset(u);
  }

  /// Tick exactly what this worker may do. "Role default" goes back to the role's standard permissions.
  Future<void> _permissions(AppUser u) async {
    final start = u.custom ?? Perm.values.where((p) => can(u.role, p)).toSet();
    final sel = <Perm>{...start.where(kEditablePerms.contains)};
    final res = await showDialog<Object>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text('${ctx.tr('perms')}: ${u.displayName}'),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView(shrinkWrap: true, children: [
              for (final p in kEditablePerms)
                CheckboxListTile(
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: sel.contains(p),
                  title: Text(ctx.tr('perm_${p.name}')),
                  onChanged: (v) => setS(() {
                    if (v == true) {
                      sel.add(p);
                    } else {
                      sel.remove(p);
                    }
                  }),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.tr('cancel'))),
            TextButton(onPressed: () => Navigator.pop(ctx, 'reset'), child: Text(ctx.tr('reset_role'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, sel), child: Text(ctx.tr('save'))),
          ],
        ),
      ),
    );
    if (res == null || !mounted) return;
    try {
      if (context.app.cloudLinked) {
        await CloudAuth.upsertMember(localId: u.id, setPerms: true, perms: res is Set<Perm> ? res : null);
      } else {
        await Repo.setUserPerms(u, res is Set<Perm> ? res : null, context.me);
      }
      if (mounted) toast(context, context.tr('saved'));
    } catch (e) {
      if (mounted) toast(context, errMsg(context, e));
    }
  }

  Future<void> _reset(AppUser u) async {
    final pw = await askText(context, context.tr('new_password'), label: context.tr('password'));
    if (pw == null || pw.length < 4 || !mounted) return;
    if (context.app.cloudLinked) {
      if (pw.length < 6) {
        toast(context, context.tr('pw_short_cloud'));
        return;
      }
      try {
        await CloudAuth.upsertMember(localId: u.id, password: pw);
        if (mounted) toast(context, context.tr('saved'));
      } catch (e) {
        if (mounted) toast(context, errMsg(context, e));
      }
      return;
    }
    await Repo.resetPassword(u, pw, context.me);
    if (mounted) toast(context, context.tr('saved'));
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final me = context.me;
    return Scaffold(
      appBar: AppBar(title: Text(t('team'))),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _add,
        icon: const Icon(Icons.person_add),
        label: Text(t('add_worker')),
      ),
      body: ListView(children: [
        for (final u in _users)
          ListTile(
            leading: CircleAvatar(child: Text(u.displayName.isEmpty ? '?' : u.displayName[0].toUpperCase())),
            title: Text(u.displayName),
            subtitle: Text('@${u.username} · ${t('role_${u.role.name}')}${u.custom != null ? ' · ${t('custom_perms')}' : ''}${context.app.cloudLinked && !u.cloud ? ' · ${t('cloud_no_account')}' : ''}'),
            onTap: u.id == me.id ? null : () => _options(u),
            trailing: (u.role == Role.owner || (context.app.cloudLinked && !u.cloud))
                ? null
                : Switch(
                    value: u.active,
                    onChanged: (v) async {
                      try {
                        if (context.app.cloudLinked) {
                          await CloudAuth.upsertMember(localId: u.id, active: v);
                        } else {
                          await Repo.setUserActive(u, v, me);
                        }
                      } catch (e) {
                        if (context.mounted) toast(context, errMsg(context, e));
                      }
                    },
                  ),
          ),
        const SizedBox(height: 80),
      ]),
    );
  }
}
