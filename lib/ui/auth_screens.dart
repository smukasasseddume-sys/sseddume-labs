import 'package:flutter/material.dart';
import 'common.dart';
import 'cloud_screens.dart';
import 'installer_console.dart';
import 'pay_screen.dart';

class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key});
  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final _shop = TextEditingController();
  final _name = TextEditingController();
  final _user = TextEditingController();
  final _pass = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _shop.dispose();
    _name.dispose();
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    final fields = [_shop, _name, _user, _pass];
    if (fields.any((c) => c.text.trim().isEmpty)) {
      toast(context, context.tr('fill_all'));
      return;
    }
    if (_pass.text.length < 4) {
      toast(context, context.tr('pw_short'));
      return;
    }
    setState(() => _busy = true);
    try {
      await context.app.completeSetup(
        shop: _shop.text.trim(),
        name: _name.text.trim(),
        username: _user.text.trim(),
        password: _pass.text,
      );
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
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(24), children: [
          const Align(alignment: Alignment.centerRight, child: LangChips()),
          const SizedBox(height: 16),
          const Brand(),
          const SizedBox(height: 24),
          Text(t('setup_title'), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text(t('setup_hint')),
          const SizedBox(height: 16),
          TextField(controller: _shop, decoration: deco(t('shop_name'), icon: Icons.storefront)),
          const SizedBox(height: 12),
          TextField(controller: _name, decoration: deco(t('your_name'), icon: Icons.person)),
          const SizedBox(height: 12),
          TextField(
            controller: _user,
            autocorrect: false,
            decoration: deco(t('username'), icon: Icons.alternate_email),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _pass,
            obscureText: true,
            decoration: deco(t('password'), icon: Icons.lock),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _busy ? null : _go,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(t('create_account')),
            ),
          ),
        ]),
      ),
    );
  }
}

class LoginScreen extends StatefulWidget {
  /// true when a phone joins an existing shop: also asks for the shop code.
  final bool join;
  const LoginScreen({super.key, this.join = false});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _code = TextEditingController();
  final _user = TextEditingController();
  final _pass = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _code.dispose();
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    if (_busy) return;
    if (widget.join && _code.text.trim().isEmpty) {
      toast(context, context.tr('fill_all'));
      return;
    }
    setState(() => _busy = true);
    try {
      final ok = await context.app.login(_user.text, _pass.text, shopCodeInput: widget.join ? _code.text : null);
      if (!mounted) return;
      if (!ok) {
        setState(() => _busy = false);
        toast(context, context.tr('bad_login'));
        return;
      }
      if (widget.join) Navigator.of(context).popUntil((r) => r.isFirst);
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
    final app = context.app;
    return Scaffold(
      appBar: widget.join ? AppBar() : null,
      body: SafeArea(
        child: ListView(padding: const EdgeInsets.all(24), children: [
          const Align(alignment: Alignment.centerRight, child: LangChips()),
          SizedBox(height: widget.join ? 8 : 40),
          const Brand(),
          const SizedBox(height: 8),
          Center(child: Text(app.shopName)),
          if (!widget.join && app.cloudLinked && app.shopCode.isNotEmpty)
            Center(child: Text('${t('shop_code')}: ${app.shopCode}', style: TextStyle(color: Theme.of(context).hintColor))),
          const SizedBox(height: 28),
          if (widget.join) ...[
            TextField(
              controller: _code,
              autocorrect: false,
              textCapitalization: TextCapitalization.characters,
              decoration: deco(t('shop_code'), icon: Icons.storefront),
            ),
            const SizedBox(height: 12),
          ],
          TextField(
            controller: _user,
            autocorrect: false,
            decoration: deco(t('username'), icon: Icons.person),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _pass,
            obscureText: true,
            onSubmitted: (_) => _go(),
            decoration: deco(t('password'), icon: Icons.lock),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _busy ? null : _go,
            child: Padding(padding: const EdgeInsets.all(12), child: Text(_busy ? '...' : t('login'))),
          ),
          if (app.cloudAvailable)
            TextButton(
              onPressed: () async {
                final done = await showRecoverOwner(context);
                if (done && context.mounted && widget.join) Navigator.of(context).popUntil((r) => r.isFirst);
              },
              child: Text(t('recover_owner')),
            ),
          if (app.cloudAvailable)
            TextButton.icon(
              onPressed: () => askKeyAndPay(context),
              icon: const Icon(Icons.payments),
              label: Text(t('pay_expired_link')),
            ),
          if (app.cloudAvailable) ...[
            const SizedBox(height: 16),
            const SupportCard(compact: true),
            TextButton.icon(
              onPressed: () => openInstallerConsole(context),
              icon: const Icon(Icons.admin_panel_settings),
              label: Text(t('installer_console')),
            ),
          ],
        ]),
      ),
    );
  }
}
