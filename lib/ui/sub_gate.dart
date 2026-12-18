import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../cloud/cloud_config.dart';
import '../data/repo.dart';
import 'common.dart';
import 'pay_screen.dart';

/// DStv-style subscription gate. When the trial or paid time ends, only the Sell page shows,
/// frozen, and the only thing that opens is the payment page.
class SubGate extends StatefulWidget {
  final bool isOwner;
  final Widget sellPage;
  final Widget child;
  const SubGate({super.key, required this.isOwner, required this.sellPage, required this.child});

  @override
  State<SubGate> createState() => _SubGateState();
}

class _SubGateState extends State<SubGate> with WidgetsBindingObserver {
  Timer? _timer;
  int _tick = 0;
  int? _warnedDay;
  bool _locked = false;
  int? _daysLeft;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check().then((_) => _check(ask: true)); // saved state first, so a slow network cannot delay the lock
    // Look every minute; ask the server every 10th time, or every time while locked.
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _check(ask: ++_tick % 10 == 0 || _locked));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _check(ask: true);
  }

  Future<void> _check({bool ask = false}) async {
    if (!CloudConfig.ready || await Repo.getSetting('cloud_shop') == null) return;
    DateTime? serverNow;
    if (ask) {
      try {
        final d = (await Supabase.instance.client.functions.invoke('pay', body: {'action': 'sub'}).timeout(const Duration(seconds: 10))).data;
        if (d is Map && d['ok'] == true) {
          await Repo.setSetting('sub_expires', d['expires_at'] as String?);
          await Repo.setSetting('sub_blocked', d['blocked'] == true ? '1' : '0');
          serverNow = DateTime.tryParse('${d['now']}');
        }
      } catch (_) {
        // Offline: the saved end date still counts.
      }
    }
    // Offline, turning the phone's clock back must not buy more days.
    if (serverNow != null) await Repo.setSetting('sub_skew', '${serverNow.difference(DateTime.now()).inSeconds}');
    final skew = int.tryParse(await Repo.getSetting('sub_skew') ?? '') ?? 0;
    var now = serverNow ?? DateTime.now().add(Duration(seconds: skew));
    final seen = DateTime.tryParse(await Repo.getSetting('sub_seen') ?? '');
    if (serverNow == null && seen != null && seen.isAfter(now)) now = seen;
    await Repo.setSetting('sub_seen', now.toIso8601String());
    final end = DateTime.tryParse(await Repo.getSetting('sub_expires') ?? '');
    final blocked = await Repo.getSetting('sub_blocked') == '1';
    if (!mounted) return;
    final locked = blocked || (end != null && !end.isAfter(now));
    final days = end == null ? null : (end.difference(now).inMinutes / 1440).ceil();
    // Close whatever page is open at the moment the time runs out.
    if (locked && !_locked) Navigator.of(context).popUntil((r) => r.isFirst);
    setState(() {
      _locked = locked;
      _daysLeft = days;
    });
    if (!locked && days != null && days <= 3 && _warnedDay != now.day) {
      _warnedDay = now.day;
      final pay = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Subscription ending soon'),
          content: Text('$days day(s) left. ${widget.isOwner ? 'Pay now so the app does not lock.' : 'Please remind the owner to pay.'}'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Later')),
            if (widget.isOwner) FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Pay now')),
          ],
        ),
      );
      if (pay == true && mounted) await _pay();
    }
  }

  Future<void> _pay() async {
    if (!widget.isOwner) {
      toast(context, 'Ask the owner to pay the subscription.');
      return;
    }
    await openPayScreen(context);
    await _check(ask: true);
  }

  Widget _bar(Color color, String text) => Material(
        color: color,
        child: SafeArea(
          bottom: false,
          child: ListTile(
            title: Text(text, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
            trailing: widget.isOwner ? FilledButton(onPressed: _pay, child: const Text('Pay')) : null,
          ),
        ),
      );

  Widget _under(Widget w, bool hasBar) => MediaQuery.removePadding(context: context, removeTop: hasBar, child: w);

  @override
  Widget build(BuildContext context) {
    if (_locked) {
      return Scaffold(
        body: Column(children: [
          _bar(Colors.red.shade700, widget.isOwner ? 'Subscription ended. Pay to continue.' : 'Subscription ended. Ask the owner to pay.'),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _pay,
              child: AbsorbPointer(child: ExcludeFocus(child: Opacity(opacity: 0.45, child: _under(widget.sellPage, true)))),
            ),
          ),
        ]),
      );
    }
    final warn = _daysLeft != null && _daysLeft! <= 3;
    return Column(children: [
      warn ? _bar(Colors.orange.shade800, 'Subscription ends in $_daysLeft day(s)') : const SizedBox.shrink(),
      Expanded(child: _under(widget.child, warn)),
    ]);
  }
}
