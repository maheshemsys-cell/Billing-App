
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

// ====================================================
// DATABASE DIRECTORY
// ====================================================

Future<Directory> getDatabaseDirectory() async {
  final directory = await getApplicationSupportDirectory();

  final databaseDirectory = Directory(
    p.join(directory.path, 'database'),
  );

  if (!await databaseDirectory.exists()) {
    await databaseDirectory.create(recursive: true);
  }

  return databaseDirectory;
}

// ====================================================
// LOCATION DATABASE FILE
// ====================================================

Future<File> getLocationDatabaseFile(int locationId) async {
  if (locationId <= 0) {
    throw ArgumentError('Invalid LocationId');
  }

  final directory = await getDatabaseDirectory();

  return File(
    p.join(
      directory.path,
      'samarth_location_$locationId.sqlite',
    ),
  );
}

// ====================================================
// LOCATION DATABASE CONNECTION
// ====================================================

// Hold a process-wide lock for the lifetime of this application. Prevent a
// second instance from recovering or replaying jobs owned by the first.
Future<RandomAccessFile>? _instanceLock;
Future<RandomAccessFile> _acquireInstanceLock() async {
  final directory = await getDatabaseDirectory();
  final handle = await File(p.join(directory.path, 'samarth_instance.lock')).open(mode: FileMode.append);
  try {
    await handle.lock(FileLock.exclusive);
    return handle;
  } catch (_) {
    await handle.close();
    throw StateError('Another Samarth Billing instance is using this data directory.');
  }
}

LazyDatabase openDatabaseConnection({
  int? locationId,
}) {
  return LazyDatabase(() async {
    try { await (_instanceLock ??= _acquireInstanceLock()); }
    catch (_) { _instanceLock = null; rethrow; }
    final File file;

    if (locationId == null) {
      final directory = await getDatabaseDirectory();

      file = File(
        p.join(
          directory.path,
          'samarth_billing.sqlite',
        ),
      );
    } else {
      file = await getLocationDatabaseFile(locationId);
    }

    return NativeDatabase.createInBackground(file, setup: (database) {
      database.execute('PRAGMA busy_timeout = 5000');
      database.execute('PRAGMA journal_mode = WAL');
      database.execute('PRAGMA synchronous = FULL');
      final check = database.select('PRAGMA quick_check(1)');
      if (check.isEmpty || check.first.values.first.toString() != 'ok') {
        throw StateError('Local database integrity check failed. Restore a verified backup.');
      }
    });
  });
}

// ====================================================
// CHECK LOCATION DATABASE EXISTS
// ====================================================

Future<bool> locationDatabaseExists(int locationId) async {
  final file = await getLocationDatabaseFile(locationId);
  return file.exists();
}

// ====================================================
// LEGACY DATABASE
// ====================================================

Future<File> getLegacyDatabaseFile() async {
  final directory = await getDatabaseDirectory();

  return File(
    p.join(
      directory.path,
      'samarth_billing.sqlite',
    ),
  );
}
