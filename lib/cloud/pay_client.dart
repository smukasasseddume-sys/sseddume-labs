import 'package:supabase_flutter/supabase_flutter.dart';
import '../data/models.dart';
import 'cloud_auth.dart';

/// One thing the client can buy: this many months for this many UGX.
class PayOption {
  final int months;
  final int amount;
  const PayOption(this.months, this.amount);
}

/// What the server says about a licence: its plan, state, end date and what it costs to extend.
class PayQuote {
  final String plan;
  final String status;
  final bool awaiting;
  final bool blocked;
  final String? expiresAt;
  final int? workers;
  final int? devices;
  final String? problem; // pay_lifetime / license_suspended / null
  final List<PayOption> options;
  const PayQuote({
    required this.plan,
    required this.status,
    required this.awaiting,
    required this.blocked,
    required this.expiresAt,
    required this.workers,
    required this.devices,
    required this.problem,
    required this.options,
  });
}

/// The result of asking "did the payment go through?".
enum PayState { paid, pending, review }

/// Payments for licences. The phone never touches a payment secret: it asks the `pay` Edge Function
/// for a hosted checkout link, opens it in the browser, then asks the function whether it worked.
class PayClient {
  static SupabaseClient get _sb => Supabase.instance.client;

  static String _errKey(String code) {
    switch (code) {
      case 'invalid_license':
        return 'cloud_invalid_license';
      case 'license_suspended':
        return 'cloud_license_suspended';
      case 'pay_lifetime':
        return 'pay_lifetime';
      case 'pay_no_price':
        return 'pay_no_price';
      case 'pay_not_set_up':
        return 'pay_not_set_up';
      case 'pay_provider_failed':
        return 'pay_provider_failed';
      case 'too_many_attempts':
        return 'cloud_too_many';
      case 'server_error':
        return 'cloud_server_error';
      case 'not_allowed':
        return 'pay_need_key';
      default:
        return 'cloud_failed';
    }
  }

  static Future<Map<String, dynamic>> _call(Map<String, Object?> body) async {
    try {
      final res = await _sb.functions.invoke('pay', body: body);
      final data = res.data;
      if (data is Map) {
        if (data['error'] != null) throw AppError(_errKey('${data['error']}'));
        return Map<String, dynamic>.from(data);
      }
      throw const AppError('cloud_failed');
    } on AppError {
      rethrow;
    } catch (e) {
      final s = '$e';
      if (CloudAuth.looksOffline(s)) throw const AppError('cloud_offline');
      final m = RegExp(r'status:\s*(\d{3})').firstMatch(s);
      final st = m == null ? 0 : int.parse(m.group(1)!);
      if (st == 404) throw const AppError('pay_function_missing');
      if (st >= 500) throw const AppError('cloud_server_error');
      throw const AppError('cloud_failed');
    }
  }

  /// Plan, state and prices. A signed-in owner needs no key; anyone else passes the licence key.
  static Future<PayQuote> quote({String? licenseKey}) async {
    final r = await _call({'action': 'quote', if (licenseKey != null) 'license_key': licenseKey.trim()});
    final opts = <PayOption>[
      for (final o in (r['options'] as List? ?? const []))
        PayOption((o['months'] as num).toInt(), (o['amount'] as num).toInt()),
    ];
    return PayQuote(
      plan: '${r['plan']}',
      status: '${r['status']}',
      awaiting: r['awaiting'] == true,
      blocked: r['blocked'] == true,
      expiresAt: r['expires_at'] as String?,
      workers: r['workers'] is num ? (r['workers'] as num).toInt() : null,
      devices: r['devices'] is num ? (r['devices'] as num).toInt() : null,
      problem: r['problem'] as String?,
      options: opts,
    );
  }

  /// Makes a payment and returns the hosted checkout link (MTN MoMo / Airtel Money / card).
  static Future<({String txRef, String link})> start({
    String? licenseKey,
    required int months,
    String phone = '',
  }) async {
    final r = await _call({
      'action': 'start',
      if (licenseKey != null) 'license_key': licenseKey.trim(),
      'months': months,
      'phone': phone,
    });
    return (txRef: '${r['tx_ref']}', link: '${r['link']}');
  }

  /// Set to true once Flutterwave is switched on; until then clients pay to your number and type the ID.
  static const bool cardEnabled = false;

  /// Pay by sending money to your MTN / Airtel number. Returns the payment reference and what to tell the client.
  static Future<({String txRef, String text})> startMomo({String? licenseKey, required int months}) async {
    final r = await _call({
      'action': 'start',
      'method': 'momo',
      if (licenseKey != null) 'license_key': licenseKey.trim(),
      'months': months,
    });
    final m = Map<String, dynamic>.from(r['momo'] as Map);
    final nums = [
      if ('${m['mtn']}'.isNotEmpty) 'MTN ${m['mtn']}',
      if ('${m['airtel']}'.isNotEmpty) 'Airtel ${m['airtel']}',
    ].join(' or ');
    final amount = '${r['amount']}'.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
    return (
      txRef: '${r['tx_ref']}',
      text: 'Send exactly UGX $amount to $nums (${m['name']}). Airtel or MTN adds a small charge on top. Then type the TID (transaction ID) from the PAID SMS you receive and tap Confirm.',
    );
  }

  /// The client's transaction ID. When our phone has seen the same ID, the licence is switched on at once.
  static Future<void> claim(String txRef, String tid) => _call({'action': 'claim', 'tx_ref': txRef, 'tid': tid});

  /// This shop's recent payments, newest first.
  static Future<List<Map<String, dynamic>>> history() async {
    final r = await _call({'action': 'history'});
    return [for (final x in (r['payments'] as List? ?? const [])) Map<String, dynamic>.from(x as Map)];
  }

  /// Asks whether the payment arrived. When it has, the licence is already switched on.
  static Future<({PayState state, String? expiresAt})> status(String txRef) async {
    final r = await _call({'action': 'status', 'tx_ref': txRef});
    final s = '${r['status']}';
    final state = s == 'PAID' ? PayState.paid : (s == 'REVIEW' ? PayState.review : PayState.pending);
    return (state: state, expiresAt: r['expires_at'] as String?);
  }
}
