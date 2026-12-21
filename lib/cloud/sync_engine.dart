import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../data/models.dart';
import '../data/repo.dart';
import '../data/sync_repo.dart';
import 'cloud_auth.dart';
import 'cloud_config.dart';
import 'efris.dart';

class SyncStatus {
  /// off | idle | syncing | offline | auth | error
  final String state;
  final int pending;
  final int? lastOk;
  final String? message;
  const SyncStatus(this.state, this.pending, {this.lastOk, this.message});
}

/// Keeps this phone and the cloud the same.
///  * Changes made here are sent (a few seconds after they happen, and every 45 seconds).
///  * Changes made on other phones arrive at once (live), or at the next check.
///  * With no internet everything keeps working; it all catches up when the connection returns.
class Sync {
  static final Sync i = Sync._();
  Sync._();

  final ValueNotifier<SyncStatus> status = ValueNotifier(const SyncStatus('off', 0));

  /// Called after changes arrived from other phones (settings, people or data), so the app can refresh.
  Future<void> Function()? onRemote;

  /// This worker's login was switched off by the owner: sign out here too.
  Future<void> Function()? onSuspended;

  SupabaseClient get _sb => Supabase.instance.client;
  String? _shopId;
  String _device = '';
  bool _running = false;
  bool _again = false;
  bool _muted = false;
  Timer? _debounce;
  Timer? _timer;
  RealtimeChannel? _channel;
  int? _lastOk;

  void _set(String state, {String? message}) async {
    final n = await SyncRepo.outboxCount();
    if (state == 'idle') _lastOk = DateTime.now().millisecondsSinceEpoch;
    status.value = SyncStatus(state, n, lastOk: _lastOk, message: message);
  }

  Future<void> start() async {
    if (!CloudConfig.ready) return;
    final shop = await Repo.getSetting('cloud_shop');
    if (shop == null) {
      _set('off');
      return;
    }
    _shopId = shop;
    _device = await SyncRepo.deviceId();
    DataBus.i.removeListener(_onLocalChange);
    DataBus.i.addListener(_onLocalChange);
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 45), (_) {
      syncNow();
      Efris.sendPending(); // fiscal receipts that could not reach URA earlier
    });
    await _subscribe();
    await syncNow();
  }

  Future<void> stop() async {
    DataBus.i.removeListener(_onLocalChange);
    _timer?.cancel();
    _debounce?.cancel();
    final c = _channel;
    _channel = null;
    if (c != null) {
      try {
        await _sb.removeChannel(c);
      } catch (_) {}
    }
    _shopId = null;
    _set('off');
  }

  void _onLocalChange() {
    if (_muted) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 3), syncNow);
  }

  Future<void> _subscribe() async {
    final shop = _shopId;
    if (shop == null) return;
    final old = _channel;
    if (old != null) {
      try {
        await _sb.removeChannel(old);
      } catch (_) {}
    }
    try {
      _channel = _sb
          .channel('shop-$shop')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'sync_records',
            filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'shop_id', value: shop),
            callback: (_) {
              _debounce?.cancel();
              _debounce = Timer(const Duration(milliseconds: 700), syncNow);
            },
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'members',
            filter: PostgresChangeFilter(type: PostgresChangeFilterType.eq, column: 'shop_id', value: shop),
            callback: (_) {
              _debounce?.cancel();
              _debounce = Timer(const Duration(milliseconds: 500), syncNow);
            },
          )
          .subscribe();
    } catch (_) {
      // live updates are optional: the 45-second check still keeps everything in step
    }
  }

  Future<void> syncNow() async {
    if (!CloudConfig.ready || _shopId == null) return;
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    try {
      do {
        _again = false;
        if (_sb.auth.currentSession == null) {
          if (await _checkSuspended()) break;
          _set('auth');
          break;
        }
        _set('syncing');
        // People first: a suspension or a changed permission must reach this phone even when sending data fails.
        var changed = false;
        try {
          changed = await _pullMembers();
        } catch (_) {}
        try {
          await _push();
        } catch (e) {
          try {
            if (await _pullMembers()) await onRemote?.call(); // a switched-off account is refused here first
          } catch (_) {}
          rethrow;
        }
        if (await _pullRecords()) changed = true;
        if (changed) {
          _muted = true;
          DataBus.i.bump();
          _muted = false;
          await onRemote?.call();
        }
        _set('idle');
      } while (_again);
    } catch (e) {
      final msg = '$e';
      _set(CloudAuth.looksOffline(msg) ? 'offline' : 'error', message: msg);
    } finally {
      _running = false;
    }
  }

  Future<void> _push() async {
    while (true) {
      final batch = await SyncRepo.outboxBatch(200);
      if (batch.isEmpty) return;
      final rows = <Map<String, Object?>>[];
      for (final o in batch) {
        final tbl = '${o['tbl']}';
        final id = '${o['row_id']}';
        var deleted = o['op'] == 'd';
        Map<String, Object?>? data;
        if (!deleted) {
          data = await SyncRepo.row(tbl, id);
          if (data == null) deleted = true;
        }
        rows.add({
          'shop_id': _shopId,
          'tbl': tbl,
          'id': id,
          'data': data,
          'deleted': deleted,
          'client_ts': o['ts'],
          'device': _device,
        });
      }
      await _sb.from('sync_records').upsert(rows, onConflict: 'shop_id,tbl,id');
      await SyncRepo.outboxClear(batch);
    }
  }

  /// A suspended worker cannot renew the login, so the phone would otherwise stay signed in for ever.
  Future<bool> _checkSuspended() async {
    try {
      await _sb.auth.refreshSession();
    } on AuthException catch (e) {
      if ('${e.message}'.toLowerCase().contains('banned')) {
        await onSuspended?.call();
        return true;
      }
    } catch (_) {}
    return false;
  }

  /// Look for people changes right now (used before taking money). Gives up quickly when offline.
  Future<void> refreshPeople() async {
    if (!CloudConfig.ready || _shopId == null) return;
    try {
      if (await _pullMembers().timeout(const Duration(seconds: 3))) await onRemote?.call();
    } catch (_) {}
  }

  /// People of the shop. Returns true when this phone's list changed.
  Future<bool> _pullMembers() => CloudAuth.refreshMembers();

  Future<bool> _pullRecords() async {
    var changed = false;
    var cursor = int.tryParse(await Repo.getSetting('sync_cursor') ?? '') ?? 0;
    while (true) {
      final List<Map<String, dynamic>> rows = await _sb
          .from('sync_records')
          .select()
          .eq('shop_id', _shopId!)
          .gt('server_seq', cursor)
          .order('server_seq', ascending: true)
          .limit(500);
      if (rows.isEmpty) break;
      if (await SyncRepo.applyRemote(rows, device: _device)) changed = true;
      cursor = (rows.last['server_seq'] as num).toInt();
      await Repo.setSetting('sync_cursor', '$cursor');
      if (rows.length < 500) break;
    }
    return changed;
  }
}
