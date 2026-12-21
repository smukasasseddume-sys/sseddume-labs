import 'dart:async';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../cloud/pay_client.dart';
import '../core/util.dart';
import '../data/models.dart';
import 'common.dart';

/// Pay for a licence with MTN MoMo, Airtel Money or card.
/// The payment itself happens on the provider's hosted page; this screen only opens it and waits
/// for the server to say "paid". The licence is switched on by the server, not by this screen.
///
/// A signed-in owner passes no key. On the "Create a shop" screen the client passes the licence key
/// they were given, so a "pay first" licence can be paid before the shop exists.
/// The Done button pops with `true` once a payment has gone through.
class PayScreen extends StatefulWidget {
  final String? licenseKey;
  const PayScreen({super.key, this.licenseKey});

  @override
  State<PayScreen> createState() => _PayScreenState();
}

class _PayScreenState extends State<PayScreen> with WidgetsBindingObserver {
  final _phone = TextEditingController();
  PayQuote? _q;
  String? _error; // translated message when the licence could not be read
  bool _loading = true;
  bool _starting = false;
  String? _momo; // what to tell the client when paying to the number
  final _tid = TextEditingController();
  int? _months;
  String? _ref; // the payment we are waiting for
  Timer? _timer;
  DateTime? _stopAt;
  bool _gaveUp = false;
  bool _review = false;
  String? _paidUntil;
  bool _paid = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _phone.dispose();
    super.dispose();
  }

  // Back from the browser: look right away instead of waiting for the next tick.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _ref != null && !_paid) _check();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final q = await PayClient.quote(licenseKey: widget.licenseKey);
      if (!mounted) return;
      setState(() {
        _q = q;
        _months = q.options.isEmpty ? null : q.options.first.months;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = errMsg(context, e);
        _loading = false;
      });
    }
  }

  PayOption? get _option {
    final q = _q;
    if (q == null || _months == null) return null;
    for (final o in q.options) {
      if (o.months == _months) return o;
    }
    return null;
  }

  Future<void> _pay() async {
    final o = _option;
    if (o == null || _starting) return;
    setState(() {
      _starting = true;
      _review = false;
      _gaveUp = false;
    });
    try {
      final r = await PayClient.start(licenseKey: widget.licenseKey, months: o.months, phone: _phone.text);
      final ok = await launchUrl(Uri.parse(r.link), mode: LaunchMode.externalApplication);
      if (!mounted) return;
      if (!ok) toast(context, context.tr('pay_open_failed'));
      setState(() {
        _ref = r.txRef;
        _starting = false;
      });
      _startPolling();
    } catch (e) {
      if (!mounted) return;
      setState(() => _starting = false);
      toast(context, errMsg(context, e));
    }
  }

  // Ask every 5 seconds for up to 15 minutes. The server also hears from the provider by itself,
  // so this is only the screen catching up.
  static String _period(Object? m) => m == 0 ? '1 week' : m == 1 ? '1 month' : m == 12 ? '1 year' : '$m months';
  static String _day(Object? iso, [int n = 16]) => '$iso'.length < n ? '$iso' : '$iso'.substring(0, n).replaceFirst('T', ' ');

  Future<void> _history() async {
    try {
      final rows = await PayClient.history();
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (ctx) => SafeArea(
          child: rows.isEmpty
              ? const Padding(padding: EdgeInsets.all(24), child: Text('No payments yet.'))
              : ListView(shrinkWrap: true, children: [
                  for (final x in rows)
                    ListTile(
                      leading: Icon(x['status'] == 'PAID' ? Icons.check_circle : Icons.schedule,
                          color: x['status'] == 'PAID' ? Colors.green : Colors.orange),
                      title: Text('${_period(x['months'])}  ·  UGX ${x['amount_ugx']}'),
                      subtitle: Text(
                          '${_day(x['paid_at'] ?? x['created_at'])}  ·  ${x['status'] == 'PAID' ? 'Paid' : 'Not paid'}'
                          '${x['status'] == 'PAID' && x['new_expires_at'] != null ? '  ·  until ${_day(x['new_expires_at'], 10)}' : ''}'),
                    ),
                ]),
        ),
      );
    } catch (e) {
      if (mounted) toast(context, errMsg(context, e));
    }
  }

  Future<void> _payMomo() async {
    final o = _option;
    if (o == null || _starting) return;
    setState(() => _starting = true);
    try {
      final r = await PayClient.startMomo(licenseKey: widget.licenseKey, months: o.months);
      if (!mounted) return;
      setState(() {
        _ref = r.txRef;
        _momo = r.text;
        _starting = false;
      });
      _startPolling();
    } catch (e) {
      if (!mounted) return;
      setState(() => _starting = false);
      toast(context, errMsg(context, e));
    }
  }

  Future<void> _claim() async {
    final ref = _ref;
    if (ref == null || _tid.text.trim().length < 6) return;
    try {
      await PayClient.claim(ref, _tid.text);
      await _check(manual: true);
    } catch (e) {
      if (mounted) toast(context, errMsg(context, e));
    }
  }

  void _startPolling() {
    _timer?.cancel();
    _stopAt = DateTime.now().add(const Duration(minutes: 15));
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (_stopAt != null && DateTime.now().isAfter(_stopAt!)) {
        _timer?.cancel();
        if (mounted) setState(() => _gaveUp = true);
        return;
      }
      _check();
    });
  }

  bool _checking = false;
  Future<void> _check({bool manual = false}) async {
    final ref = _ref;
    if (ref == null || _checking || _paid) return;
    _checking = true;
    try {
      final r = await PayClient.status(ref);
      if (!mounted) return;
      if (r.state == PayState.paid) {
        _timer?.cancel();
        setState(() {
          _paid = true;
          _paidUntil = r.expiresAt;
        });
        _load();
      } else if (r.state == PayState.review) {
        _timer?.cancel();
        setState(() => _review = true);
      } else if (manual) {
        toast(context, context.tr('pay_not_yet'));
      }
    } catch (e) {
      if (manual && mounted) toast(context, errMsg(context, e));
    } finally {
      _checking = false;
    }
  }

  String _date(String? iso) => (iso == null || iso.length < 10) ? '' : iso.substring(0, 10);

  Widget _statusCard(PayQuote q) {
    final t = context.t;
    final hint = Theme.of(context).hintColor;
    final String line;
    final Color color;
    if (q.awaiting) {
      line = t('pay_status_awaiting');
      color = Colors.orange;
    } else if (q.expiresAt == null) {
      line = t('pay_status_forever');
      color = kGreen;
    } else if (q.blocked) {
      line = t('pay_status_expired', {'d': _date(q.expiresAt)});
      color = Colors.red;
    } else {
      line = t('pay_status_active', {'d': _date(q.expiresAt)});
      color = kGreen;
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(Icons.verified_user, color: color),
            const SizedBox(width: 8),
            Expanded(child: Text(line, style: TextStyle(fontWeight: FontWeight.w700, color: color))),
          ]),
          if (q.workers != null && q.devices != null) ...[
            const SizedBox(height: 6),
            Text(t('pay_limits', {'w': '${q.workers}', 'p': '${q.devices}'}), style: TextStyle(color: hint)),
          ],
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final hint = Theme.of(context).hintColor;
    final q = _q;
    return Scaffold(
        appBar: AppBar(title: Text(t('pay_title'))),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Text(_error!, textAlign: TextAlign.center),
                        const SizedBox(height: 12),
                        OutlinedButton(onPressed: _load, child: Text(t('retry'))),
                      ]),
                    ),
                  )
                : ListView(padding: const EdgeInsets.all(16), children: [
                    if (q != null) _statusCard(q),
                    const SizedBox(height: 12),
                    if (_paid) ...[
                      Card(
                        color: const Color(0x1F2E8B57),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Row(children: [
                            const Icon(Icons.check_circle, color: kGreen, size: 32),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                _paidUntil == null
                                    ? t('pay_done_plain')
                                    : t('pay_done', {'d': _date(_paidUntil)}),
                                style: const TextStyle(fontWeight: FontWeight.w700),
                              ),
                            ),
                          ]),
                        ),
                      ),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: () => Navigator.of(context).pop(true),
                        child: Padding(padding: const EdgeInsets.all(10), child: Text(t('done'))),
                      ),
                    ] else if (q != null && q.problem != null) ...[
                      Text(t(q.problem == 'pay_lifetime' ? 'pay_lifetime' : 'cloud_license_suspended')),
                    ] else if (q != null && q.options.isEmpty) ...[
                      Text(t('pay_no_price')),
                    ] else if (q != null) ...[
                      Text(t('pay_choose'), style: const TextStyle(fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        for (final o in q.options)
                          ChoiceChip(
                            label: Text('${t(o.months == 0 ? 'pay_week' : o.months == 1 ? 'pay_month_1' : 'pay_months_n', {'n': '${o.months}'})} · ${fmtMoney(o.amount)}'),
                            selected: _months == o.months,
                            onSelected: _ref != null && !_gaveUp && !_review ? null : (_) => setState(() => _months = o.months),
                          ),
                      ]),
                      const SizedBox(height: 16),
                      TextField(
                        controller: _phone,
                        keyboardType: TextInputType.phone,
                        decoration: deco(t('pay_phone'), icon: Icons.phone_android, hint: '07xx xxx xxx'),
                      ),
                      const SizedBox(height: 16),
                      if (PayClient.cardEnabled) FilledButton.icon(
                        onPressed: (_starting || _option == null) ? null : _pay,
                        icon: _starting
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.payments),
                        label: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Text(_option == null ? t('pay_title') : t('pay_button', {'a': fmtMoney(_option!.amount)})),
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (PayClient.cardEnabled) Text(t('pay_secure'), style: TextStyle(fontSize: 12, color: hint)),
                      if (_ref == null && _option != null) ...[
                        const SizedBox(height: 8),
                        FilledButton.icon(
                          onPressed: _starting ? null : _payMomo,
                          icon: const Icon(Icons.sms),
                          label: const Padding(padding: EdgeInsets.all(10), child: Text('Pay to our MTN / Airtel number')),
                        ),
                      ],
                      if (_momo != null) ...[
                        const SizedBox(height: 16),
                        Text(_momo!),
                        const SizedBox(height: 8),
                        TextField(controller: _tid, decoration: deco('TID number from the SMS', icon: Icons.tag)),
                        const SizedBox(height: 8),
                        FilledButton(
                          onPressed: _claim,
                          child: const Padding(padding: EdgeInsets.all(10), child: Text('Confirm payment')),
                        ),
                      ],
                      if (widget.licenseKey == null)
                        TextButton.icon(
                          onPressed: _history,
                          icon: const Icon(Icons.receipt_long),
                          label: const Text('Payment history'),
                        ),
                      if (_ref != null) ...[
                        const SizedBox(height: 16),
                        if (_review)
                          Text(t('pay_review'), style: const TextStyle(color: Colors.red))
                        else ...[
                          Row(children: [
                            if (!_gaveUp) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                            if (!_gaveUp) const SizedBox(width: 10),
                            Expanded(child: Text(_gaveUp ? t('pay_stopped') : t('pay_waiting'))),
                          ]),
                          const SizedBox(height: 8),
                          OutlinedButton(
                            onPressed: () => _check(manual: true),
                            child: Text(t('pay_check_now')),
                          ),
                        ],
                      ],
                    ],
                  ]),
    );
  }
}

/// Opens the payment screen. Returns true when a payment went through.
Future<bool> openPayScreen(BuildContext context, {String? licenseKey}) async {
  final r = await Navigator.of(context).push<bool>(
    MaterialPageRoute(builder: (_) => PayScreen(licenseKey: licenseKey)),
  );
  return r == true;
}

/// For a login that is refused because the licence ended: ask for the licence key, then open the payment screen.
Future<void> askKeyAndPay(BuildContext context) async {
  final c = TextEditingController();
  final key = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(ctx.tr('pay_for_license')),
      content: TextField(
        controller: c,
        autofocus: true,
        autocorrect: false,
        textCapitalization: TextCapitalization.characters,
        decoration: deco(ctx.tr('license_key'), icon: Icons.vpn_key),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(ctx.tr('cancel'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: Text(ctx.tr('done'))),
      ],
    ),
  );
  c.dispose();
  if (key == null || key.isEmpty || !context.mounted) return;
  await openPayScreen(context, licenseKey: key);
}
