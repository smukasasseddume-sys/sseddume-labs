import 'dart:async';
import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../data/efris_repo.dart';
import '../data/models.dart';
import 'cloud_auth.dart';
import 'cloud_config.dart';

/// Result of one call to the "efris" Edge Function.
class EfrisReply {
  /// null = success. Otherwise: offline, unreachable, efris_rejected, duplicate, efris_off, not_deployed,
  /// not_allowed, license_blocked, bad_input, master_key_missing, bad_certificate, failed ...
  final String? error;
  final String message;
  final Map<String, dynamic> data;
  const EfrisReply(this.error, this.message, this.data);
  bool get ok => error == null;

  /// "Try again later" problems: the sale stays pending. Everything else means URA (or the setup) said no.
  bool get temporary => error == 'offline' || error == 'unreachable' || error == 'not_deployed' || error == 'failed';

  String get text {
    switch (error) {
      case null:
        return 'OK';
      case 'offline':
        return 'No internet.';
      case 'unreachable':
        return message.isEmpty ? 'Could not reach URA.' : message;
      case 'not_deployed':
        return 'The "efris" function is not set up on the server yet (see SETUP.md).';
      case 'efris_off':
        return 'EFRIS is not switched on for this shop.';
      case 'license_blocked':
        return 'The licence of this shop is blocked.';
      case 'not_allowed':
        return 'Not allowed. Sign in again, or ask the owner.';
      case 'master_key_missing':
        return 'The server secret EFRIS_MASTER_KEY is missing (see SETUP.md).';
      default:
        return message.isEmpty ? 'Something went wrong ($error).' : message;
    }
  }
}

/// Fiscal receipts with Uganda Revenue Authority's EFRIS.
/// The phone never holds URA's key: it sends the sale to the "efris" function and gets back the FDN.
class Efris {
  static SupabaseClient get _sb => Supabase.instance.client;
  static bool _busy = false;
  static final Set<String> _inflight = {};

  static Future<EfrisReply> _call(Map<String, Object?> body) async {
    if (!CloudConfig.ready) return const EfrisReply('failed', 'This build has no cloud settings.', {});
    try {
      final res = await _sb.functions.invoke('efris', body: body).timeout(const Duration(seconds: 45));
      final d = res.data;
      if (d is Map) {
        final m = Map<String, dynamic>.from(d);
        final e = m['error'];
        if (e != null) return EfrisReply('$e', '${m['message'] ?? ''}', m);
        return EfrisReply(null, '', m);
      }
      return const EfrisReply('failed', 'Unreadable answer from the server.', {});
    } catch (e) {
      final s = '$e';
      if (CloudAuth.looksOffline(s)) return const EfrisReply('offline', '', {});
      if (s.contains('404')) return const EfrisReply('not_deployed', '', {});
      if (s.contains('401') || s.contains('403')) return const EfrisReply('not_allowed', '', {});
      return EfrisReply('failed', s.length > 160 ? s.substring(0, 160) : s, {});
    }
  }

  // ---------------- setup (owner) ----------------
  static Future<EfrisReply> status() => _call({'action': 'status'});

  static Future<EfrisReply> save(Map<String, Object?> config, {List<int>? p12, String? p12Password}) => _call({
        'action': 'save',
        ...config,
        if (p12 != null) 'p12_b64': base64Encode(p12),
        if (p12 != null) 'p12_password': p12Password ?? '',
      });

  static Future<EfrisReply> test() => _call({'action': 'test'});

  /// Uploads products to URA (T130). Returns codes done and the reason for each that failed.
  static Future<({int done, Map<String, String> problems, String? error})> registerProducts(
      List<Map<String, Object?>> products) async {
    var done = 0;
    final problems = <String, String>{};
    for (var i = 0; i < products.length; i += 20) {
      final chunk = products.sublist(i, i + 20 > products.length ? products.length : i + 20);
      final r = await _call({
        'action': 'register',
        'goods': [
          for (final p in chunk)
            {
              'code': p['code'],
              'name': p['name'],
              'cat': p['cat'] ?? '',
              'unit': p['unit'] ?? '',
              'service': p['kind'] == 'service',
              'price': ((p['price'] as int) / ((p['price_qty'] as int) <= 0 ? 1 : (p['price_qty'] as int))),
            }
        ],
      });
      if (!r.ok) return (done: done, problems: problems, error: r.text);
      final ok = (r.data['done'] as List? ?? const []).map((e) => '$e').toList();
      done += ok.length;
      await EfrisRepo.markRegistered(ok);
      final pr = r.data['problems'];
      if (pr is Map) pr.forEach((k, v) => problems['$k'] = '$v');
    }
    return (done: done, problems: problems, error: null);
  }

  // ---------------- selling ----------------
  /// Sends one sale to URA and saves the answer. Returns what the receipt needs.
  /// A sale that cannot be sent now (no internet, URA down) stays "pending" and is retried automatically.
  static Future<FiscalInfo> submit(String saleId) async {
    // One sending at a time per sale: a second send of the same sale would only be refused as a duplicate.
    if (!_inflight.add(saleId)) return const FiscalInfo(state: 'pending', error: 'Sending...');
    try {
      return await _submit(saleId);
    } finally {
      _inflight.remove(saleId);
    }
  }

  static Future<FiscalInfo> _submit(String saleId) async {
    final payload = await EfrisRepo.payloadFor(saleId);
    if (payload == null) return const FiscalInfo(state: 'failed', error: 'Sale not found.');
    final r = await _call({'action': 'submit', 'sale': payload});
    if (r.ok) {
      final fdn = '${r.data['fdn'] ?? ''}';
      await EfrisRepo.saveDone(
        saleId,
        fdn: fdn,
        code: '${r.data['code'] ?? ''}',
        qr: '${r.data['qr'] ?? ''}',
        invoiceId: '${r.data['invoice_id'] ?? ''}',
      );
      await EfrisRepo.markRegistered((r.data['registered'] as List? ?? const []).map((e) => '$e'));
      return FiscalInfo(
        state: 'done',
        fdn: fdn,
        code: '${r.data['code'] ?? ''}',
        qr: '${r.data['qr'] ?? ''}',
      );
    }
    if (r.error == 'efris_off') {
      // The owner switched EFRIS off while this sale was waiting: it no longer needs to be sent.
      return const FiscalInfo(state: 'pending', error: 'EFRIS is off.');
    }
    final permanent = !r.temporary;
    await EfrisRepo.saveProblem(saleId, r.text, permanent: permanent);
    return FiscalInfo(state: permanent ? 'failed' : 'pending', error: r.text);
  }

  static DateTime? _creditAt;

  /// Applies for URA credit notes for voided sales and follows them until URA decides.
  static Future<void> sendCredits() async {
    final now = DateTime.now();
    if (_creditAt != null && now.difference(_creditAt!).inMinutes < 5) return;
    _creditAt = now;
    for (final s in await EfrisRepo.creditQueue()) {
      final id = '${s['id']}';
      final r = await _call({'action': 'credit', 'ref': id, 'fdn': s['fdn'], 'reason': s['reason'] ?? ''});
      if (r.error == 'not_allowed' || r.error == 'efris_off') return; // the owner's or manager's phone will send it
      if (!r.ok) {
        await EfrisRepo.saveCredit(id, null, r.text);
        if (r.temporary) return;
        continue;
      }
      final ref = '${r.data['reference']}';
      switch (r.data['state']) {
        case 'approved':
          await EfrisRepo.saveCredit(id, 'credit_done', 'Credit note ${r.data['credit_fdn']}');
        case 'rejected':
          await EfrisRepo.saveCredit(id, 'credit_failed', 'URA rejected ref $ref. Check the EFRIS portal.');
        default:
          await EfrisRepo.saveCredit(id, 'credit_wait', 'Sent to URA, awaiting approval (ref $ref)');
      }
    }
  }

  /// Sends every sale this phone still owes URA. Called by a timer, after a sale, and by the Retry buttons.
  static Future<int> sendPending() async {
    if (_busy || !CloudConfig.ready) return 0;
    _busy = true;
    var sent = 0;
    try {
      await sendCredits();
      for (final id in await EfrisRepo.pendingHere()) {
        final f = await submit(id);
        if (f.done) {
          sent++;
        } else if (f.state == 'pending') {
          break; // still offline or URA is down: do not hammer it, try again at the next tick
        }
      }
    } finally {
      _busy = false;
    }
    return sent;
  }
}
