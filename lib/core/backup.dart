import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import '../data/db.dart';
import '../data/models.dart';
import '../data/repo.dart';
import 'util.dart';

/// A backup copy the owner keeps on their own drive (Google Drive, SD card, Downloads), and restoring from it.
class Backup {
  static bool get _desktop => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  /// Makes one compressed copy of the whole shop and asks where to save it. Returns the file name, or null if cancelled.
  static Future<String?> save({String shop = ''}) async {
    final db = await AppDb.get();
    try {
      await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
    } catch (_) {}
    late Uint8List raw;
    // inside a transaction, so no sale can be written while the file is being read
    await db.transaction((_) async => raw = await File(await AppDb.path()).readAsBytes());
    final data = Uint8List.fromList(gzip.encode(raw));
    final d = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final slug = shop.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
    final name = 'sseddume-backup${slug.isEmpty ? '' : '-$slug'}-${d.year}${two(d.month)}${two(d.day)}-${two(d.hour)}${two(d.minute)}.sdb';
    final out = await FilePicker.platform.saveFile(
      dialogTitle: 'Save your backup (choose Google Drive, your SD card or Downloads)',
      fileName: name,
      bytes: _desktop ? null : data,
      type: FileType.any,
    );
    if (out == null) return null;
    if (_desktop) await File(out).writeAsBytes(data);
    await Repo.setSetting('last_backup', '${nowMs()}');
    return name;
  }

  /// Lets the owner pick a backup file and puts it in place. False if cancelled. The app must be reopened afterwards.
  static Future<bool> restore() async {
    final r = await FilePicker.platform.pickFiles(type: FileType.any, withData: true);
    if (r == null || r.files.isEmpty) return false;
    final f = r.files.first;
    var bytes = f.bytes ?? await File(f.path!).readAsBytes();
    if (bytes.length > 2 && bytes[0] == 0x1f && bytes[1] == 0x8b) bytes = Uint8List.fromList(gzip.decode(bytes));
    const magic = 'SQLite format 3';
    if (bytes.length < 4096 || String.fromCharCodes(bytes.sublist(0, magic.length)) != magic) {
      throw const AppError('backup_bad_file');
    }
    // make sure it is one of ours before anything is replaced
    final tmp = p.join(Directory.systemTemp.path, 'sseddume-restore-check.db');
    await File(tmp).writeAsBytes(bytes, flush: true);
    final chk = await openDatabase(tmp, readOnly: true);
    try {
      final ver = await chk.getVersion();
      final names = (await chk.rawQuery("SELECT name FROM sqlite_master WHERE type='table'")).map((e) => e['name']).toSet();
      if (ver > AppDb.latestVersion || !names.containsAll(['users', 'products', 'sales', 'stock_moves'])) {
        throw const AppError('backup_bad_file');
      }
    } finally {
      await chk.close();
      try {
        await File(tmp).delete();
      } catch (_) {}
    }
    final path = await AppDb.path();
    await AppDb.closeForRestore();
    for (final s in ['', '-wal', '-shm']) {
      final x = File('$path$s');
      if (await x.exists()) await x.delete();
    }
    await File(path).writeAsBytes(bytes, flush: true);
    await AppDb.get(); // opens it (and upgrades an older backup)
    await Repo.setSetting('sync_cursor', '0'); // online shops pull the latest records again
    await Repo.setSetting('session_user', null);
    return true;
  }
}
