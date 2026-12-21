import 'package:supabase_flutter/supabase_flutter.dart';
import '../data/models.dart';
import '../data/repo.dart';
import '../data/sync_repo.dart';
import 'cloud_config.dart';

/// Talking to the cloud about people: creating a shop, logging in, adding and changing workers.
class CloudAuth {
  static SupabaseClient get _sb => Supabase.instance.client;

  /// Workers type shop code + username + password. The cloud sees a made-up address for each person.
  static String email(String username, String shopCode) =>
      '${username.trim().toLowerCase()}@${shopCode.trim().toLowerCase()}.sseddume.app';

  static bool looksOffline(String raw) {
    final s = raw.toLowerCase();
    return s.contains('socket') ||
        s.contains('host lookup') ||
        s.contains('connection') ||
        s.contains('timeout') ||
        s.contains('timed out') ||
        s.contains('network') ||
        s.contains('retryable') ||
        s.contains('clientexception');
  }

  static String _errKey(String code) {
    switch (code) {
      case 'bad_installer_password':
        return 'cloud_bad_installer';
      case 'invalid_license':
        return 'cloud_invalid_license';
      case 'license_suspended':
        return 'cloud_license_suspended';
      case 'license_expired':
        return 'cloud_license_expired';
      case 'license_used':
        return 'cloud_license_used';
      case 'not_claimed':
        return 'cloud_not_claimed';
      case 'plan_unclear':
        return 'cloud_plan_unclear';
      case 'plan_one_owner':
        return 'cloud_plan_one_owner';
      case 'plan_too_big':
        return 'cloud_plan_too_big';
      case 'license_blocked':
        return 'cloud_license_blocked';
      case 'device_limit':
        return 'cloud_device_limit';
      case 'worker_limit':
        return 'cloud_worker_limit';
      case 'username_taken':
        return 'cloud_username_taken';
      case 'too_many_attempts':
        return 'cloud_too_many';
      case 'server_error':
        return 'cloud_server_error';
      case 'create_failed':
        return 'cloud_create_failed';
      case 'bad_input':
        return 'cloud_bad_input';
      case 'not_allowed':
        return 'cloud_not_allowed';
      default:
        return 'cloud_failed';
    }
  }

  static Future<Map<String, dynamic>> _call(Map<String, Object?> body) async {
    try {
      final res = await _sb.functions.invoke('team-admin', body: body);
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
      if (looksOffline(s)) throw const AppError('cloud_offline');
      // Say what really happened instead of one vague message.
      final m = RegExp(r'status:\s*(\d{3})').firstMatch(s);
      final st = m == null ? 0 : int.parse(m.group(1)!);
      if (st == 401 || st == 403) throw const AppError('cloud_http_auth');
      if (st == 404) throw const AppError('cloud_http_missing');
      if (st >= 500) throw const AppError('cloud_server_error');
      throw const AppError('cloud_failed');
    }
  }

  /// Creates the shop and its owner account in the cloud. Needs the licence key you made for the shop
  /// AND your installer password. One licence = one shop.
  static Future<({String id, String code})> createShop({
    required String licenseKey,
    required String installer,
    required String shopName,
    required String displayName,
    required String username,
    required String password,
    required String localId,
  }) async {
    final r = await _call({
      'action': 'create_shop',
      'license_key': licenseKey.trim(),
      'installer_password': installer,
      'shop_name': shopName,
      'display_name': displayName,
      'username': username.trim().toLowerCase(),
      'password': password,
      'local_id': localId,
    });
    return (id: '${r['shop_id']}', code: '${r['shop_code']}');
  }

  /// Keys for the 2nd, 3rd... shop when the plan named more than one.
  static List<String> extraKeys = [];

  /// Makes a licence key from words like "1 owner 2 workers". Needs the installer password.
  static Future<({String key, int workers, int devices, String? expires})> issueLicense({
    required String installer,
    required String planText,
  }) async {
    final r = await _call({'action': 'issue_license', 'installer_password': installer, 'plan_text': planText});
    extraKeys = [for (final k in (r['extra_keys'] as List? ?? const [])) '$k'];
    return (
      key: '${r['license_key']}',
      workers: (r['workers'] as num).toInt(),
      devices: (r['devices'] as num).toInt(),
      expires: r['expires_at'] as String?,
    );
  }

  /// Installer console: every licence with its business, usage and status.
  static Future<List<Map<String, dynamic>>> installerList(String installer) async {
    final r = await _call({'action': 'installer_list', 'installer_password': installer});
    return (r['items'] as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  /// Installer console action: suspend, activate, extend, plan, free_phones, reset_owner, delete_unused.
  static Future<void> installerAct({
    required String installer,
    required String licenseKey,
    required String op,
    String text = '',
  }) async {
    await _call({
      'action': 'installer_act',
      'installer_password': installer,
      'license_key': licenseKey,
      'op': op,
      'text': text,
    });
  }

  /// Installer recovery: new owner password for a shop, using licence key + installer password.
  static Future<({String username, String code})> recoverOwner({
    required String licenseKey,
    required String installer,
    required String newPassword,
  }) async {
    final r = await _call({
      'action': 'recover_owner',
      'license_key': licenseKey.trim(),
      'installer_password': installer,
      'new_password': newPassword,
    });
    return (username: '${r['username']}', code: '${r['shop_code']}');
  }

  /// Tells the server which phone this is. Refused when the licence is blocked or the plan's phones are used up.
  static Future<void> registerDevice() async {
    await _call({'action': 'register_device', 'device_id': await SyncRepo.deviceId()});
  }

  /// Same, but never throws: used to keep the phone's seat fresh.
  static Future<void> registerDeviceQuiet() async {
    try {
      await registerDevice();
    } catch (_) {}
  }

  static Future<User> signIn(String shopCode, String username, String password) async {
    try {
      final res = await _sb.auth.signInWithPassword(email: email(username, shopCode), password: password);
      final u = res.user;
      if (u == null) throw const AppError('bad_login');
      return u;
    } on AppError {
      rethrow;
    } catch (e) {
      final s = '$e'.toLowerCase();
      if (s.contains('invalid login') || s.contains('invalid_credentials') || s.contains('invalid credentials')) {
        throw const AppError('bad_login');
      }
      throw AppError(looksOffline(s) ? 'cloud_offline' : 'cloud_failed');
    }
  }

  /// Log in with shop code + username + password. On a phone that is new to the shop this also
  /// connects the phone to the shop. Returns the person's local id.
  static Future<String> joinLogin(String shopCode, String username, String password) async {
    final u = await signIn(shopCode, username, password);
    try {
      final m = await _sb.from('members').select().eq('user_id', u.id).maybeSingle();
      if (m == null || m['active'] != true) {
        await _sb.auth.signOut();
        throw const AppError('cloud_disabled');
      }
      try {
        await registerDevice();
      } on AppError catch (e) {
        // Only a real "no" stops the login. Offline or an older server does not.
        if (e.key == 'cloud_device_limit' || e.key == 'cloud_license_blocked') {
          await _sb.auth.signOut();
          rethrow;
        }
      }
      await Repo.setSetting('cloud_shop', '${m['shop_id']}');
      await Repo.setSetting('cloud_shop_code', shopCode.trim().toUpperCase());
      await refreshMembers();
      return '${m['local_id']}';
    } on AppError {
      rethrow;
    } catch (e) {
      throw AppError(looksOffline('$e') ? 'cloud_offline' : 'cloud_failed');
    }
  }

  /// Fetches the shop's people and updates this phone's list. True if something changed.
  static Future<bool> refreshMembers() async {
    if (!CloudConfig.ready) return false;
    final shop = await Repo.getSetting('cloud_shop');
    if (shop == null) return false;
    final rows = await _sb.from('members').select().eq('shop_id', shop);
    return SyncRepo.applyMembers(List<Map<String, dynamic>>.from(rows));
  }

  /// Owner only. Add a worker, or change one: pass only what changes.
  /// [perms] is sent when [setPerms] is true (null = back to the role's defaults).
  static Future<void> upsertMember({
    required String localId,
    String? username,
    String? displayName,
    String? role,
    String? password,
    bool? active,
    bool setPerms = false,
    Set<Perm>? perms,
  }) async {
    await _call({
      'action': 'upsert_member',
      'local_id': localId,
      if (username != null) 'username': username.trim().toLowerCase(),
      if (displayName != null) 'display_name': displayName,
      if (role != null) 'role': role,
      if (password != null) 'password': password,
      if (active != null) 'active': active,
      if (setPerms) 'perms': perms?.map((p) => p.name).toList(),
    });
    if (await refreshMembers()) DataBus.i.bump(); // so the Team list shows the new state at once
  }

  static Future<void> signOut() async {
    if (!CloudConfig.ready) return;
    try {
      await _sb.auth.signOut();
    } catch (_) {}
  }

  static bool get hasSession => CloudConfig.ready && _sb.auth.currentSession != null;
}
