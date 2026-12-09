import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/database/app_database.dart';
import '../core/services/app_mode_service.dart';
import '../core/services/auth_service.dart';
import '../core/services/print_queue_service.dart';
import '../core/sync/sync_service.dart';
import '../screens/products/product_repository.dart';
import '../screens/bills/bill_repository.dart';
import '../screens/orders/order_repository.dart';
import '../models/factory_order.dart';

class BackupService {
  BackupService._();

  static final instance = BackupService._();

  AppDatabase? _operationDatabase;

  AppDatabase get _db =>
      _operationDatabase ??
          AppDatabase.businessDatabase;

  final _mode = AppModeService.instance;

  bool _busy = false;

  bool get isBusy => _busy;

  // ====================================================
  // BACKUP TABLES
  // ====================================================

  static const _tables = [
    'products',
    'restaurant_tables',
    'kot_orders',
    'kot_items',
    'bills',
    'bill_items',
    'shop_settings',
    'app_settings',
    'sync_queue',
  ];

  // Enable backup only when a saved KOT or bill exists.
  // Product cache, default tables, settings and sync queue
  // alone do not qualify. All backup tables remain included.

  static const _businessTables = [
    'kot_orders',
    'bills',
  ];

  static const _settings = {
    'app_mode',
    'last_sync_at',
    'next_invoice_number',
    'next_kot_number',
    'default_gst',
    'default_discount',
    OrderRepository.counter,
    OrderRepository.catalog,
  };

  static const String emptyDatabaseMessage =
      'No saved KOT, bill or factory order available. '
      'Import and Export are disabled.';

  bool _allowedSetting(String key) =>
      _settings.contains(key) ||
          key.startsWith('kot_meta_') || key.startsWith(PrintQueueService.prefix) ||
          key.startsWith(OrderRepository.prefix);

  // ====================================================
  // LOCATION VALIDATION
  // ====================================================

  bool _isCurrentDatabase(AppDatabase database) {
    return AppDatabase.hasActiveLocation &&
        !AppDatabase.isSwitchingLocation &&
        identical(
          database,
          AppDatabase.businessDatabase,
        );
  }

  // ====================================================
  // OFFLINE VALIDATION
  // ====================================================

  void _requireOffline() {
    if (_operationDatabase != null &&
        !_isCurrentDatabase(_operationDatabase!)) {
      throw StateError(
        'Active location changed during backup operation.',
      );
    }

    if (!AppDatabase.hasActiveLocation ||
        AppDatabase.isSwitchingLocation ||
        AuthService.isLoggingOut ||
        !_mode.canBackupRestore) {
      throw StateError(
        'Switch to Offline mode first.',
      );
    }
  }

  // ====================================================
  // CHECK ACTUAL LOCAL BUSINESS RECORDS
  // ====================================================

  Future<bool> hasLocalRecords() async {
    if (!AppDatabase.hasActiveLocation ||
        AppDatabase.isSwitchingLocation ||
        AuthService.isLoggingOut) {
      return false;
    }

    final database = AppDatabase.businessDatabase;

    final hasRecords = await database.transaction(
          () => _containsBusinessRecords(database),
    );

    if (!_isCurrentDatabase(database)) {
      return false;
    }

    return hasRecords;
  }

  Future<bool> _containsBusinessRecords(
      AppDatabase database,
      ) async {
    for (final table in _businessTables) {
      final result = await database.customSelect(
        'SELECT 1 AS found FROM "$table" LIMIT 1',
      ).get();

      if (result.isNotEmpty) {
        return true;
      }
    }

    final orders = await database.customSelect(
      "SELECT 1 AS found FROM app_settings WHERE substr(key,1,17) = 'factory_order_v1_' LIMIT 1",
    ).get();
    return orders.isNotEmpty;
  }

  // ====================================================
  // IMPORT / EXPORT PERMISSIONS
  // ====================================================

  Future<bool> canExport() async {
    if (_busy ||
        !_mode.canBackupRestore ||
        AuthService.isLoggingOut ||
        !AppDatabase.hasActiveLocation ||
        AppDatabase.isSwitchingLocation) {
      return false;
    }

    return hasLocalRecords();
  }

  Future<bool> canImport() async {
    if (_busy ||
        !_mode.canBackupRestore ||
        AuthService.isLoggingOut ||
        !AppDatabase.hasActiveLocation ||
        AppDatabase.isSwitchingLocation) {
      return false;
    }

    return hasLocalRecords();
  }

  Future<void> _requireLocalRecords() async {
    _requireOffline();

    final database = _db;

    final hasRecords =
    await _containsBusinessRecords(database);

    _requireOffline();

    if (!hasRecords) {
      throw StateError(emptyDatabaseMessage);
    }
  }

  // ====================================================
  // LOCATION OWNER
  // ====================================================

  Future<int> _owner() async {
    _requireOffline();

    final id = AppDatabase.activeLocationId;

    if (id == null || id <= 0) {
      throw StateError(
        'Location login required.',
      );
    }

    return id;
  }

  // ====================================================
  // DATABASE TABLE COLUMNS
  // ====================================================

  Future<List<String>> _columns(
      String table,
      ) async {
    final rows = await _db.customSelect(
      'PRAGMA table_info("$table")',
    ).get();

    return rows
        .map((row) => row.data['name'] as String)
        .toList();
  }

  // ====================================================
  // WAIT FOR ACTIVE OPERATIONS
  // ====================================================

  Future<void> _waitUntilIdle() async {
    await SyncService.instance.waitUntilIdle();

    await ProductRepository.instance.waitUntilIdle();

    await BillRepository.instance.waitUntilIdle();

    _requireOffline();
  }

  // ====================================================
  // CREATE DATABASE SNAPSHOT
  // ====================================================

  Future<Map<String, dynamic>> _snapshot(
      int owner,
      ) async {
    return _db.transaction(() async {
      _requireOffline();

      final data = <String, dynamic>{};

      for (final table in _tables) {
        final rows = (
            await _db.customSelect(
              'SELECT * FROM "$table"',
            ).get()
        ).map(
              (row) => Map<String, dynamic>.from(
            row.data,
          ),
        ).toList();

        if (table == 'app_settings') {
          rows.removeWhere(
                (row) => !_allowedSetting(
              row['key'] as String,
            ),
          );
        }

        data[table] = rows;
      }

      _requireOffline();

      return {
        'format': 'samarth-backup',
        'version': 2,
        'schema': _db.schemaVersion,
        'location_id': owner,
        'created_at':
        DateTime.now().toUtc().toIso8601String(),
        'tables': data,
      };
    });
  }

  // ====================================================
  // EXPORT LOCAL DATABASE
  // ====================================================

  Future<void> exportTo(String path) async {
    if (_busy) {
      throw StateError(
        'Backup operation already running.',
      );
    }

    _busy = true;

    try {
      _requireOffline();

      _operationDatabase =
          AppDatabase.businessDatabase;

      await _waitUntilIdle();

      final owner = await _owner();

      // Empty database export is blocked.

      final snapshot = await _db.transaction(
            () async {
          await _requireLocalRecords();

          return _snapshot(owner);
        },
      );

      _requireOffline();

      await File(path).writeAsString(
        jsonEncode(snapshot),
        flush: true,
      );
    } finally {
      _operationDatabase = null;

      _busy = false;
    }
  }

  // ====================================================
  // IMPORT / RESTORE LOCAL DATABASE
  // ====================================================

  Future<String> restoreFrom(String path) async {
    if (_busy) {
      throw StateError(
        'Backup operation already running.',
      );
    }

    _busy = true;
    PrintQueueService.instance.pause();

    try {
      _requireOffline();

      _operationDatabase =
          AppDatabase.businessDatabase;

      await PrintQueueService.instance.waitUntilIdle();
      await _waitUntilIdle();

      // Empty database import is also blocked.

      await _requireLocalRecords();

      final owner = await _owner();

      final file = File(path);

      if (!await file.exists()) {
        throw StateError(
          'Backup file does not exist.',
        );
      }

      if (await file.length() >
          100 * 1024 * 1024) {
        throw const FormatException(
          'Backup exceeds 100 MB limit.',
        );
      }

      final root = jsonDecode(
        await file.readAsString(),
      );

      // ==================================================
      // VALIDATE BACKUP FORMAT AND LOCATION
      // ==================================================

      if (root is! Map ||
          root['format'] != 'samarth-backup' ||
          root['version'] != 2 ||
          root['location_id'] != owner) {
        throw const FormatException(
          'Invalid backup or different location.',
        );
      }

      final backupSchema = root['schema'];
      final currentSchema = _db.schemaVersion;

      final isLegacySchema = backupSchema is int &&
          backupSchema >= 1 && backupSchema < currentSchema &&
          currentSchema == 3;

      if (backupSchema != currentSchema &&
          !isLegacySchema) {
        throw const FormatException(
          'Unsupported backup database schema.',
        );
      }

      final data = root['tables'];

      if (data is! Map ||
          data.length != _tables.length) {
        throw const FormatException(
          'Invalid table list.',
        );
      }



      // ==================================================
      // VALIDATE BACKUP TABLES
      // ==================================================

      final columns = <String, List<String>>{};

      for (final table in _tables) {
        final cols = await _columns(table);

        columns[table] = cols;

        final rows = data[table];

        if (rows is! List || cols.isEmpty) {
          throw FormatException(
            'Missing table: $table',
          );
        }

        for (var i = 0; i < rows.length; i++) {
          final raw = rows[i];

          if (raw is! Map) {
            throw FormatException(
              'Invalid row in $table',
            );
          }

          final row = Map<String, dynamic>.from(raw);

          // Schema 1 to Schema 2 migration.
          if (backupSchema == 1 && table == 'products') {
            if (!row.containsKey('item_no') &&
                cols.contains('item_no')) {
              row['item_no'] = null;
            }
          }

          if (isLegacySchema && table == 'bills') {
            for (final column in ['cash_amount', 'online_amount', 'in_time', 'out_time']) {
              if (cols.contains(column)) row.putIfAbsent(column, () => null);
            }
          }

          if (row.length != cols.length ||
              !cols.every(row.containsKey) ||
              row.values.any(
                    (value) =>
                value != null &&
                    value is! String &&
                    value is! num,
              )) {
            throw FormatException(
              'Invalid row in $table',
            );
          }

          if (table == 'app_settings' &&
              (row['key'] is! String ||
                  !_allowedSetting(
                    row['key'] as String,
                  ))) {
            throw const FormatException(
              'Unsupported application setting.',
            );
          }

          rows[i] = row;
        }
      }

      // ==================================================
      // VALIDATE IMPORTED BUSINESS RECORDS
      // ==================================================

      final backupHasRecords =
      _businessTables.any((table) {
        final rows = data[table];

        return rows is List && rows.isNotEmpty;
      });

      final backupHasOrders = (data['app_settings'] as List).any((row) =>
          (row as Map)['key'].toString().startsWith(OrderRepository.prefix));
      if (!backupHasRecords && !backupHasOrders) {
        throw const FormatException(
          'Selected backup does not contain '
              'any saved KOT, bill or factory order.',
        );
      }

      // ==================================================
      // CREATE RECOVERY BACKUP
      // ==================================================

      final dir =
      await getApplicationSupportDirectory();

      await dir.create(recursive: true);

      final recovery = File(
        p.join(
          dir.path,
          'backup_location_${owner}_before_restore_'
              '${DateTime.now().millisecondsSinceEpoch}.json',
        ),
      );

      // ==================================================
      // RESTORE DATABASE ATOMICALLY
      // ==================================================

      await _db.transaction(() async {
        _requireOffline();

        await _requireLocalRecords();

        if (AppDatabase.activeLocationId != owner) {
          throw StateError(
            'Active location changed.',
          );
        }

        await recovery.writeAsString(
          jsonEncode(await _snapshot(owner)),
          flush: true,
        );

        // Keep numbering high-water marks even when restoring an older backup.
        final invoiceHigh = await BillRepository.instance.getNextInvoiceNumber();
        final kotHigh = int.tryParse(await _db.getSetting('next_kot_number') ?? '') ?? 1;
        final previouslyBilled = (await _db.customSelect('SELECT number FROM bills').get())
            .map((row) => row.data['number'] as int).toSet();
        final existingFactoryNumbers = <String, String>{};
        final currentFactoryRows = await _db.customSelect(
          "SELECT value FROM app_settings WHERE substr(key,1,17) = 'factory_order_v1_'",
        ).get();
        for (final row in currentFactoryRows) {
          final order = FactoryOrder.fromJson(Map<String, dynamic>.from(jsonDecode(row.data['value'] as String) as Map));
          existingFactoryNumbers[order.number] = order.uuid;
        }
        // Factory orders are merged, not replaced. Existing UUIDs may have been sent
        // since this backup was created; never overwrite their latest local state.
        for (final table in _tables.reversed) {
          if (table == 'app_settings') {
            await _db.customStatement(
              "DELETE FROM app_settings "
                  "WHERE key IN ("
                  "'app_mode',"
                  "'last_sync_at',"
                  "'next_invoice_number',"
                  "'next_kot_number',"
                  "'default_gst',"
                  "'default_discount'"
                  ") OR substr(key,1,9) = 'kot_meta_' OR substr(key,1,13) = 'print_job_v1_'",
            );
          } else {
            await _db.customStatement(
              'DELETE FROM "$table"',
            );
          }
        }

        // Insert imported records.

        for (final table in _tables) {
          final cols = columns[table]!;

          final names = cols
              .map((column) => '"$column"')
              .join(',');

          final placeholders =
          List.filled(cols.length, '?')
              .join(',');

          for (final raw in data[table] as List) {
            final row = Map<String, dynamic>.from(
              raw as Map,
            );

            // Always remain Offline after restore.

            if (table == 'app_settings' &&
                row['key'] == 'app_mode') {
              row['value'] = 'offline';
            }

            if (table == 'app_settings') {
              final key = row['key'] as String;
              if (key.startsWith(OrderRepository.prefix)) {
                final order = FactoryOrder.fromJson(Map<String, dynamic>.from(jsonDecode(row['value'] as String) as Map));
                if (order.locationId != owner || key != '${OrderRepository.prefix}${order.uuid}') {
                  throw const FormatException('Factory order belongs to a different location.');
                }
                if (await _db.getSetting(key) != null) continue;
                final other = existingFactoryNumbers[order.number];
                if (other != null && other != order.uuid) throw const FormatException('Factory order number conflict. Reconcile the two backups before restoring.');
                existingFactoryNumbers[order.number] = order.uuid;
                if (!['draft','cancelled','sent','qr_open','qr_cancelled','qr_unverified'].contains(order.state)) {
                  row['value'] = jsonEncode(order.transition('verify', error: 'Restored order. Verify server before sending.').toJson());
                }
              } else if (key == OrderRepository.counter) {
                final previous = int.tryParse(await _db.getSetting(key) ?? '') ?? 1;
                final imported = int.tryParse(row['value'] as String) ?? 1;
                await _db.saveSetting(key, '${previous > imported ? previous : imported}');
                continue;
              } else if (key == OrderRepository.catalog && await _db.getSetting(key) != null) {
                continue;
              }
            }
            // Imported jobs may have printed/synced AFTER the backup was taken.
            // Hold them rather than automatically replaying old external effects.
            if (table == 'app_settings' && (row['key'] as String).startsWith(PrintQueueService.prefix)) {
              final job = jsonDecode(row['value'] as String);
              if (job is! Map) throw const FormatException('Invalid print job in backup');
              if (!['confirmed', 'cancelled'].contains(job['state'])) {
                job['state'] = 'restored';
                job['error'] = 'Restored from backup. Verify previous printing before reprint.';
                row['value'] = jsonEncode(job);
              }
            }
            if (table == 'sync_queue' && row['entity_type'] == 'bill' && row['status'] != 'synced') {
              row['status'] = 'failed';
              row['last_error'] = 'VERIFY_REQUIRED: Restored backup; server commit unknown.';
            }

            // Recover interrupted sync records.

            if (table == 'sync_queue' &&
                row['status'] == 'in_progress') {
              row['status'] = 'pending';
            }

            if (table == 'bills' &&
                row['sync_status'] == 'in_progress') {
              row['sync_status'] = 'pending';
            }

            await _db.customStatement(
              'INSERT INTO "$table" '
                  '($names) VALUES ($placeholders)',
              cols.map(
                    (column) => row[column],
              ).toList(),
            );
          }
        }

        await _db.customStatement("UPDATE bills SET sync_status = 'failed' WHERE uuid IN (SELECT entity_uuid FROM sync_queue WHERE entity_type = 'bill' AND status = 'failed')");
        await _db.saveSetting(
          'app_mode',
          'offline',
        );

        final restoredKots = await _db.customSelect('SELECT uuid, kot_number FROM kot_orders').get();
        for (final kot in restoredKots) {
          final raw = await _db.getSetting('kot_meta_${kot.data['uuid']}');
          if (raw != null && (jsonDecode(raw) as Map)['invoiceReserved'] == true &&
              previouslyBilled.contains(kot.data['kot_number'])) {
            throw const FormatException('Backup would reopen an already billed reserved invoice. Restore stopped to prevent duplicate billing.');
          }
        }
        final restoredInvoice = await BillRepository.instance.getNextInvoiceNumber();
        await _db.saveSetting('next_invoice_number', '${invoiceHigh > restoredInvoice ? invoiceHigh : restoredInvoice}');
        final restoredKot = int.tryParse(await _db.getSetting('next_kot_number') ?? '') ?? 1;
        await _db.saveSetting('next_kot_number', '${kotHigh > restoredKot ? kotHigh : restoredKot}');

        // Validate database relationships.

        final violations = await _db.customSelect(
          'PRAGMA foreign_key_check',
        ).get();

        if (violations.isNotEmpty) {
          throw const FormatException(
            'Backup contains invalid relationships.',
          );
        }

        _requireOffline();
      });

      return recovery.path;
    } finally {
      PrintQueueService.instance.resume();
      _operationDatabase = null;

      _busy = false;
    }
  }
}
