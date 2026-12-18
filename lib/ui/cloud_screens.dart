import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../cloud/cloud_auth.dart';
import '../cloud/sync_engine.dart';
import '../core/util.dart';
import 'auth_screens.dart';
import 'common.dart';
import 'pay_screen.dart';
import 'installer_console.dart';

/// First screen of a phone that has no shop yet (cloud builds only).
class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return Scaffold(
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(24), children: [
          const Align(alignment: Alignment.centerRight, child: LangChips()),
          const SizedBox(height: 24),
          const Brand(),
          const SizedBox(height: 24),
          Text(t('welcome_title'), textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(t('welcome_hint'), textAlign: TextAlign.center),
          const SizedBox(height: 28),
          FilledButton.icon(
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CloudSetupScreen())),
            icon: const Icon(Icons.add_business),
            label: Padding(padding: const EdgeInsets.all(12), child: Text(t('create_shop_cloud'))),
          ),
          const SizedBox(height: 12),
          FilledButton.tonalIcon(
            onPressed: () =>
                Navigator.push(context, MaterialPageRoute(builder: (_) => const LoginScreen(join: true))),
            icon: const Icon(Icons.login),
            label: Padding(padding: const EdgeInsets.all(12), child: Text(t('join_shop'))),
          ),
          const SizedBox(height: 24),
          const SupportCard(compact: true),
          TextButton.icon(
            onPressed: () => openInstallerConsole(context),
            icon: const Icon(Icons.admin_panel_settings),
            label: Text(t('installer_console')),
          ),
        ]),
      ),
    );
  }
}

/// Create a new shop in the cloud (owner, once).
class CloudSetupScreen extends StatefulWidget {
  const CloudSetupScreen({super.key});
  @override
  State<CloudSetupScreen> createState() => _CloudSetupScreenState();
}

class _CloudSetupScreenState extends State<CloudSetupScreen> {
  final _lic = TextEditingController();
  final _plan = TextEditingController();
  String _made = '';
  final _act = TextEditingController();
  final _shop = TextEditingController();
  final _name = TextEditingController();
  final _user = TextEditingController();
  final _pass = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_lic, _plan, _act, _shop, _name, _user, _pass]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _go() async {
    if (_busy) return;
    if ([_act, _shop, _name, _user, _pass].any((c) => c.text.trim().isEmpty) ||
        (_lic.text.trim().isEmpty && _plan.text.trim().isEmpty)) {
      toast(context, context.tr('fill_all'));
      return;
    }
    setState(() => _busy = true);
    try {
      final lk = await context.app.completeCloudSetup(
        licenseKey: _lic.text,
        planText: _plan.text,
        installer: _act.text,
        shop: _shop.text.trim(),
        name: _name.text.trim(),
        username: _user.text.trim(),
        password: _pass.text,
      );
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(ctx.tr('shop_code')),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            SelectableText(ctx.app.shopCode, style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            Text(ctx.tr('shop_code_hint')),
            const SizedBox(height: 16),
            Text(ctx.tr('license_key')),
            SelectableText(lk, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(ctx.tr('license_write_down')),
          ]),
          actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.tr('done')))],
        ),
      );
      if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        toast(context, errMsg(context, e));
      }
    }
  }

  String _summary(({String key, int workers, int devices, String? expires}) r) {
    final base = context.tr('license_made', {'w': '${r.workers}', 'p': '${r.devices}'});
    if (r.expires == null) return base;
    return '$base · ${context.tr('license_until', {'d': r.expires!.substring(0, 10)})}';
  }

  /// Fills the licence key from the installer password + the plan in words.
  Future<void> _makeLicense() async {
    if (_busy) return;
    if (_act.text.trim().isEmpty || _plan.text.trim().isEmpty) {
      toast(context, context.tr('fill_all'));
      return;
    }
    setState(() => _busy = true);
    try {
      final r = await context.app.issueLicense(installer: _act.text, planText: _plan.text);
      if (!mounted) return;
      setState(() {
        _lic.text = r.key;
        _made = _summary(r);
        _busy = false;
      });
      if (CloudAuth.extraKeys.isNotEmpty) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Keys for the other shops'),
            content: SelectableText(CloudAuth.extraKeys.join('\n')),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        toast(context, errMsg(context, e));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    return Scaffold(
      appBar: AppBar(title: Text(t('create_shop_cloud'))),
      body: ListView(padding: const EdgeInsets.all(24), children: [
        TextField(controller: _act, obscureText: true, decoration: deco(t('installer_password'), icon: Icons.admin_panel_settings)),
        const SizedBox(height: 12),
        TextField(
          controller: _plan,
          decoration: deco(t('plan_words'), icon: Icons.groups, hint: t('plan_hint')),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _lic,
          autocorrect: false,
          textCapitalization: TextCapitalization.characters,
          decoration: deco(t('license_key'), icon: Icons.vpn_key),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
          child: Text(t('license_auto_hint'), style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor)),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () {
              final k = _lic.text.trim();
              if (k.isEmpty) {
                toast(context, t('pay_need_key'));
                return;
              }
              openPayScreen(context, licenseKey: k);
            },
            icon: const Icon(Icons.payments),
            label: Text(t('pay_for_license')),
          ),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.tonalIcon(
            onPressed: _busy ? null : _makeLicense,
            icon: const Icon(Icons.auto_fix_high),
            label: Text(t('make_license')),
          ),
        ),
        if (_made.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_made, style: const TextStyle(fontWeight: FontWeight.w700, color: kGreen)),
          ),
        const SizedBox(height: 12),
        TextField(controller: _shop, decoration: deco(t('shop_name'), icon: Icons.storefront)),
        const SizedBox(height: 12),
        TextField(controller: _name, decoration: deco(t('your_name'), icon: Icons.person)),
        const SizedBox(height: 12),
        TextField(controller: _user, autocorrect: false, decoration: deco(t('username'), icon: Icons.alternate_email)),
        const SizedBox(height: 12),
        TextField(
          controller: _pass,
          obscureText: true,
          decoration: deco(t('new_cloud_password'), icon: Icons.lock),
        ),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: _busy ? null : _go,
          child: Padding(padding: const EdgeInsets.all(12), child: Text(_busy ? '...' : t('create_account'))),
        ),
      ]),
    );
  }
}

/// Owner of an existing phone-only shop: connect it to the cloud. Nothing is lost.
Future<void> showConnectCloud(BuildContext context) async {
  final lic = TextEditingController();
  final plan = TextEditingController();
  final act = TextEditingController();
  final cur = TextEditingController();
  final nw = TextEditingController();
  var busy = false;
  final ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        title: Text(ctx.tr('cloud_connect')),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(ctx.tr('cloud_connect_hint')),
            const SizedBox(height: 12),
            TextField(controller: act, obscureText: true, decoration: deco(ctx.tr('installer_password'))),
            const SizedBox(height: 10),
            TextField(controller: plan, decoration: deco(ctx.tr('plan_words'), hint: ctx.tr('plan_hint'))),
            const SizedBox(height: 10),
            TextField(
              controller: lic,
              autocorrect: false,
              textCapitalization: TextCapitalization.characters,
              decoration: deco(ctx.tr('license_key'), hint: ctx.tr('license_auto_hint')),
            ),
            const SizedBox(height: 10),
            TextField(controller: cur, obscureText: true, decoration: deco(ctx.tr('current_password'))),
            const SizedBox(height: 10),
            TextField(controller: nw, obscureText: true, decoration: deco(ctx.tr('new_cloud_password'))),
          ]),
        ),
        actions: [
          TextButton(
            onPressed: busy ? null : () => Navigator.pop(ctx, false),
            child: Text(ctx.tr('cancel')),
          ),
          FilledButton(
            onPressed: busy
                ? null
                : () async {
                    setS(() => busy = true);
                    try {
                      await ctx.app.connectToCloud(
                        licenseKey: lic.text,
                        planText: plan.text,
                        installer: act.text,
                        currentPassword: cur.text,
                        newPassword: nw.text,
                      );
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    } catch (e) {
                      setS(() => busy = false);
                      if (ctx.mounted) toast(ctx, errMsg(ctx, e));
                    }
                  },
            child: Text(busy ? '...' : ctx.tr('save')),
          ),
        ],
      ),
    ),
  );
  if (ok == true && context.mounted) toast(context, context.tr('cloud_connected'));
}

/// Installer recovery: forgot the owner password, or setting the owner up on a new phone.
/// Needs the licence key and the installer password. Returns true when the owner is signed in.
Future<bool> showRecoverOwner(BuildContext context) async {
  final lic = TextEditingController();
  final inst = TextEditingController();
  final pw = TextEditingController();
  var busy = false;
  final ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        title: Text(ctx.tr('recover_owner')),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(ctx.tr('recover_hint')),
            const SizedBox(height: 12),
            TextField(
              controller: lic,
              autocorrect: false,
              textCapitalization: TextCapitalization.characters,
              decoration: deco(ctx.tr('license_key')),
            ),
            const SizedBox(height: 10),
            TextField(controller: inst, obscureText: true, decoration: deco(ctx.tr('installer_password'))),
            const SizedBox(height: 10),
            TextField(controller: pw, obscureText: true, decoration: deco(ctx.tr('new_cloud_password'))),
          ]),
        ),
        actions: [
          TextButton(
            onPressed: busy ? null : () => Navigator.pop(ctx, false),
            child: Text(ctx.tr('cancel')),
          ),
          FilledButton(
            onPressed: busy
                ? null
                : () async {
                    if ([lic, inst, pw].any((c) => c.text.trim().isEmpty)) {
                      toast(ctx, ctx.tr('fill_all'));
                      return;
                    }
                    setS(() => busy = true);
                    try {
                      await ctx.app.recoverOwner(licenseKey: lic.text, installer: inst.text, newPassword: pw.text);
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    } catch (e) {
                      setS(() => busy = false);
                      if (ctx.mounted) toast(ctx, errMsg(ctx, e));
                    }
                  },
            child: Text(busy ? '...' : ctx.tr('save')),
          ),
        ],
      ),
    ),
  );
  return ok == true;
}

String syncLabel(BuildContext context, SyncStatus st) {
  final tr = context.tr;
  switch (st.state) {
    case 'syncing':
      return tr('sync_syncing');
    case 'idle':
      return tr('sync_idle', {'t': st.lastOk == null ? '' : fmtDateTime(st.lastOk!)});
    case 'offline':
      return tr('sync_offline', {'n': '${st.pending}'});
    case 'auth':
      return tr('sync_auth');
    case 'error':
      return tr('sync_error');
    default:
      return '';
  }
}

IconData syncIcon(String state) {
  switch (state) {
    case 'idle':
      return Icons.cloud_done;
    case 'syncing':
      return Icons.cloud_sync;
    case 'error':
      return Icons.error_outline;
    default:
      return Icons.cloud_off;
  }
}

/// Small cloud icon for app bars: shows whether everything is saved to the cloud; tap to sync now.
class SyncBadge extends StatelessWidget {
  const SyncBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<SyncStatus>(
      valueListenable: Sync.i.status,
      builder: (ctx, st, _) {
        if (st.state == 'off') return const SizedBox.shrink();
        return IconButton(
          tooltip: syncLabel(ctx, st),
          icon: Badge(
            isLabelVisible: st.pending > 0,
            label: Text('${st.pending}'),
            child: Icon(syncIcon(st.state)),
          ),
          onPressed: () {
            Sync.i.syncNow();
            toast(ctx, syncLabel(ctx, st));
          },
        );
      },
    );
  }
}

/// Sync status line for the More screen, with the technical reason if something is wrong.
class SyncTile extends StatelessWidget {
  const SyncTile({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    if (!context.app.cloudLinked) return const SizedBox.shrink();
    return ValueListenableBuilder<SyncStatus>(
      valueListenable: Sync.i.status,
      builder: (ctx, st, _) => ListTile(
        leading: Icon(syncIcon(st.state), color: st.state == 'idle' ? kGreen : null),
        title: Text(syncLabel(ctx, st)),
        subtitle: st.message == null ? null : Text(st.message!, maxLines: 3, overflow: TextOverflow.ellipsis),
        trailing: TextButton(onPressed: () => Sync.i.syncNow(), child: Text(t('sync_now'))),
      ),
    );
  }
}

/// Shop code with a copy button (owner shares it with workers).
class ShopCodeTile extends StatelessWidget {
  const ShopCodeTile({super.key});

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final code = context.app.shopCode;
    if (code.isEmpty) return const SizedBox.shrink();
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.vpn_key),
      title: Text('${t('shop_code')}: $code', style: const TextStyle(fontWeight: FontWeight.w800)),
      subtitle: Text(t('shop_code_hint')),
      trailing: IconButton(
        icon: const Icon(Icons.copy),
        onPressed: () async {
          await Clipboard.setData(ClipboardData(text: code));
          if (context.mounted) toast(context, context.tr('saved'));
        },
      ),
    );
  }
}
