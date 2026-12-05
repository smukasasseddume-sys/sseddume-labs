import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const String _dbName = 'sseddume_labs.db';
const int _keepBackups = 14;
const int _maxLogBytes = 512 * 1024;

Directory? _logDir;

Future<void> initPlatform() async {
  if (!Platform.isWindows) return;
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  final dir = await getApplicationSupportDirectory();
  final dbDir = Directory(p.join(dir.path, 'databases'));
  await dbDir.create(recursive: true);
  await databaseFactoryFfi.setDatabasesPath(dbDir.path);

  _logDir = Directory(p.join(dir.path, 'logs'));
  _installErrorLogging();
  await _dailyBackup(dbDir, Directory(p.join(dir.path, 'backups')));
}

void _installErrorLogging() {
  final previous = FlutterError.onError;
  FlutterError.onError = (FlutterErrorDetails d) {
    _log('FlutterError', d.exceptionAsString(), d.stack);
    if (previous != null) {
      previous(d);
    } else {
      FlutterError.presentError(d);
    }
  };
  PlatformDispatcher.instance.onError = (Object error, StackTrace stack) {
    _log('Uncaught', error.toString(), stack);
    return true;
  };
}

void _log(String kind, String msg, StackTrace? st) {
  try {
    final d = _logDir;
    if (d == null) return;
    d.createSync(recursive: true);
    final f = File(p.join(d.path, 'app.log'));
    if (f.existsSync() && f.lengthSync() > _maxLogBytes) {
      final old = File(p.join(d.path, 'app.old.log'));
      if (old.existsSync()) old.deleteSync();
      f.renameSync(old.path);
    }
    final trace = st == null
        ? ''
        : '\n${st.toString().split('\n').take(12).join('\n')}';
    f.writeAsStringSync(
      '${DateTime.now().toIso8601String()} [$kind] $msg$trace\n\n',
      mode: FileMode.append,
      flush: true,
    );
  } catch (_) {}
}

Future<void> _dailyBackup(Directory dbDir, Directory outDir) async {
  try {
    final src = File(p.join(dbDir.path, _dbName));
    if (!await src.exists() || await src.length() == 0) return;
    await outDir.create(recursive: true);

    final d = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final stamp = '${d.year}-${two(d.month)}-${two(d.day)}';
    final dest = File(p.join(outDir.path, 'sseddume_labs-$stamp.db'));

    if (!await dest.exists()) {
      final tmp = File('${dest.path}.part');
      await src.copy(tmp.path);
      await tmp.rename(dest.path);
    }

    final pattern = RegExp(r'sseddume_labs-\d{4}-\d{2}-\d{2}\.db$');
    final files = (await outDir.list().toList())
        .whereType<File>()
        .where((f) => pattern.hasMatch(p.basename(f.path)))
        .toList()
      ..sort((a, b) => p.basename(b.path).compareTo(p.basename(a.path)));
    for (final f in files.skip(_keepBackups)) {
      try {
        await f.delete();
      } catch (_) {}
    }
  } catch (e, st) {
    _log('Backup', e.toString(), st);
  }
}
