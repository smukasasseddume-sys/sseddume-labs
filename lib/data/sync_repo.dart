import 'package:sqflite/sqflite.dart';
import '../cloud/sync_tables.dart';
import '../core/util.dart';
import 'db.dart';
import 'repo.dart';

/// Local side of cloud sync: what is waiting to be sent, and how changes from other phones are applied.
class SyncRepo {
  static final Map<String, Set<String>> _cols = {};

  static Future<String> deviceId() async {
    var d = await Repo.getSetting('device_id');
    if (d == null) {
      d = newId();
      await Repo.setSetting('device_id', d);
    }
    return d;
  }

  // ---------- outbox: changes made on this phone that the cloud has not received yet ----------
  static Future<int> outboxCount() async {
    final db = await AppDb.get();
    return Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM sync_outbox')) ?? 0;
  }

  static Future<List<Map<String, Object?>>> outboxBatch(int limit) async {
    final db = await AppDb.get();
    return db.query('sync_outbox', orderBy: 'ts', limit: limit);
  }

  /// Forget what was sent. A change made again after it was read stays in the outbox.
  static Future<void> outboxClear(List<Map<String, Object?>> sent) async {
    final db = await AppDb.get();
    final b = db.batch();
    for (final o in sent) {
      b.delete('sync_outbox', where: 'tbl=? AND row_id=? AND ts<=?', whereArgs: [o['tbl'], o['row_id'], o['ts']]);
    }
    await b.commit(noResult: true);
  }

  /// The current content of one shared record (null if it no longer exists).
  static Future<Map<String, Object?>?> row(String tbl, String id) async {
    final db = await AppDb.get();
    if (tbl == 'settings') {
      final r = await db.query('settings', where: 'k=?', whereArgs: [id]);
      return r.isEmpty ? null : Map<String, Object?>.from(r.first);
    }
    final key = kSyncTables[tbl];
    if (key == null) return null;
    final r = await db.query(tbl, where: '$key=?', whereArgs: [id]);
    return r.isEmpty ? null : Map<String, Object?>.from(r.first);
  }

  /// Two phones may change one sale. A void and URA's FDN must survive whichever copy arrives last.
  /// Returns null when the incoming copy is missing neither.
  static Map<String, Object?>? _keepSale(Map<String, Object?> mine, Map data) {
    final myVoid = mine['status'] == 'void';
    final losesVoid = myVoid && data['status'] != 'void';
    final losesFdn = mine['efris_fdn'] != null && data['efris_fdn'] == null;
    if (!losesVoid && !losesFdn) return null;
    final voided = myVoid || data['status'] == 'void';
    final from = mine['efris_fdn'] != null ? mine : data;
    final credit = [mine['efris_state'], data['efris_state']].where((x) => '$x'.startsWith('credit_'));
    return {
      if (voided) 'status': 'void',
      for (final k in const ['efris_fdn', 'efris_code', 'efris_qr', 'efris_id']) k: from[k],
      'efris_state': from['efris_fdn'] == null ? null : !voided ? 'done' : credit.isEmpty ? 'credit_todo' : credit.first,
    };
  }

  /// Put everything this phone already has into the outbox (used once, when a shop is connected to the cloud).
  static Future<void> enqueueAll() async {
    final db = await AppDb.get();
    final ms = nowMs();
    await db.transaction((txn) async {
      for (final e in kSyncTables.entries) {
        await txn.rawInsert(
            "INSERT OR REPLACE INTO sync_outbox(tbl,row_id,op,ts) SELECT '${e.key}', ${e.value}, 'u', ? FROM ${e.key}",
            [ms]);
      }
      for (final k in kSyncedSettings) {
        await txn.rawInsert(
            "INSERT OR REPLACE INTO sync_outbox(tbl,row_id,op,ts) SELECT 'settings', k, 'u', ? FROM settings WHERE k=?",
            [ms, k]);
      }
    });
  }

  static Future<Set<String>> _columns(DatabaseExecutor ex, String tbl) async {
    final cached = _cols[tbl];
    if (cached != null) return cached;
    final r = await ex.rawQuery('PRAGMA table_info($tbl)');
    final names = r.map((e) => e['name'] as String).toSet();
    _cols[tbl] = names;
    return names;
  }

  /// Apply changes received from the cloud. Returns true if anything on this phone changed.
  /// A change that this phone made more recently stays; it will win when it is sent.
  static Future<bool> applyRemote(List<Map<String, dynamic>> rows, {required String device}) async {
    final db = await AppDb.get();
    var changed = false;
    await db.transaction((txn) async {
      // While this flag exists the database triggers do not copy changes into the outbox.
      await txn.insert('settings', {'k': 'sync_applying', 'v': '1'}, conflictAlgorithm: ConflictAlgorithm.replace);
      for (final r in rows) {
        final tbl = '${r['tbl']}';
        final id = '${r['id']}';
        final isSetting = tbl == 'settings';
        if (isSetting ? !kSyncedSettings.contains(id) : !kSyncTables.containsKey(tbl)) continue;
        if (r['device'] == device) continue; // this phone's own change coming back
        if (tbl == 'sales' && r['deleted'] != true && r['data'] is Map) {
          final old = await txn.query('sales', where: 'id=?', whereArgs: [id]);
          final keep = old.isEmpty ? null : _keepSale(old.first, r['data'] as Map);
          if (keep != null) {
            await txn.update('sales', keep, where: 'id=?', whereArgs: [id]);
            await txn.rawInsert(
                "INSERT OR REPLACE INTO sync_outbox(tbl,row_id,op,ts) VALUES('sales',?,'u',?)", [id, nowMs()]);
            changed = true;
            continue;
          }
        }
        final ts = (r['client_ts'] as num).toInt();
        final pend = await txn.query('sync_outbox', where: 'tbl=? AND row_id=?', whereArgs: [tbl, id]);
        if (pend.isNotEmpty) {
          if ((pend.first['ts'] as int) > ts) continue;
          await txn.delete('sync_outbox', where: 'tbl=? AND row_id=?', whereArgs: [tbl, id]);
        }
        final deleted = r['deleted'] == true;
        final data = r['data'];
        if (isSetting) {
          if (deleted) {
            await txn.delete('settings', where: 'k=?', whereArgs: [id]);
          } else if (data is Map) {
            await txn.insert('settings', {'k': id, 'v': data['v']}, conflictAlgorithm: ConflictAlgorithm.replace);
          } else {
            continue;
          }
        } else if (deleted) {
          await txn.delete(tbl, where: '${kSyncTables[tbl]}=?', whereArgs: [id]);
        } else if (data is Map) {
          final cols = await _columns(txn, tbl);
          final vals = <String, Object?>{
            for (final e in data.entries)
              if (cols.contains('${e.key}')) '${e.key}': e.value,
          };
          await txn.insert(tbl, vals, conflictAlgorithm: ConflictAlgorithm.replace);
        } else {
          continue;
        }
        changed = true;
      }
      await txn.delete('settings', where: 'k=?', whereArgs: ['sync_applying']);
    });
    return changed;
  }

  // ---------- people ----------
  /// The shop's people from the cloud become this phone's list of users.
  /// Passwords never come down; a person gets a local password hash only after logging in here.
  /// Returns true if anyone was added or changed.
  static Future<bool> applyMembers(List<Map<String, dynamic>> rows) async {
    final db = await AppDb.get();
    final now = nowMs();
    var changed = false;
    for (final m in rows) {
      try {
        final id = '${m['local_id']}';
        final vals = <String, Object?>{
          'username': '${m['username']}',
          'display_name': '${m['display_name']}',
          'role': '${m['role']}',
          'active': m['active'] == true ? 1 : 0,
          'perms': m['perms'],
          'cloud': 1,
          'updated_at': now,
        };
        final existing = await db.query('users', where: 'id=?', whereArgs: [id]);
        if (existing.isEmpty) {
          await db.insert('users', {...vals, 'id': id, 'salt': '', 'pass_hash': '', 'created_at': now});
          changed = true;
        } else {
          final cur = existing.first;
          final differs = cur['username'] != vals['username'] ||
              cur['display_name'] != vals['display_name'] ||
              cur['role'] != vals['role'] ||
              cur['active'] != vals['active'] ||
              cur['perms'] != vals['perms'] ||
              cur['cloud'] != 1;
          if (differs) {
            await db.update('users', vals, where: 'id=?', whereArgs: [id]);
            changed = true;
          }
        }
      } catch (_) {
        // a clash with a leftover local account of the same username: keep the local one
      }
    }
    return changed;
  }

  static Future<void> rememberPassword(String localId, String password) async {
    final db = await AppDb.get();
    final salt = newSalt();
    await db.update('users', {'salt': salt, 'pass_hash': hashPassword(password, salt)},
        where: 'id=?', whereArgs: [localId]);
  }

  static Future<bool> verifyPassword(String localId, String password) async {
    final db = await AppDb.get();
    final r = await db.query('users', where: 'id=?', whereArgs: [localId]);
    if (r.isEmpty) return false;
    final salt = r.first['salt'] as String;
    if (salt.isEmpty) return false;
    return hashPassword(password, salt) == r.first['pass_hash'];
  }

  static Future<void> markCloud(String localId) async {
    final db = await AppDb.get();
    await db.update('users', {'cloud': 1}, where: 'id=?', whereArgs: [localId]);
  }
}
