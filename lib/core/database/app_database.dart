
import 'package:drift/drift.dart';

import 'database_connection.dart';
import 'database_tables.dart';

part 'app_database.g.dart';

@DriftDatabase(
  tables: [
    Products,
    RestaurantTables,
    KotOrders,
    KotItems,
    Bills,
    BillItems,
    Users,
    ShopSettings,
    AppSettings,
    SyncQueue,
  ],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase._({this.locationId})
      : super(
    openDatabaseConnection(
      locationId: locationId,
    ),
  );

  // ====================================================
  // DATABASE INSTANCES
  // ====================================================

  final int? locationId;

  static final AppDatabase _globalDatabase =
  AppDatabase._();

  static AppDatabase? _locationDatabase;

  static int? _activeLocationId;

  static bool _switchingLocation = false;

  static AppDatabase get globalDatabase =>
      _globalDatabase;

  static AppDatabase get instance {
    return _locationDatabase ?? _globalDatabase;
  }

  static AppDatabase get businessDatabase {
    final database = _locationDatabase;

    if (database == null || _switchingLocation) {
      throw StateError(
        'Location database is not initialized.',
      );
    }

    return database;
  }

  static int? get activeLocationId =>
      _activeLocationId;

  static bool get hasActiveLocation =>
      _locationDatabase != null &&
          _activeLocationId != null &&
          !_switchingLocation;

  static bool get isSwitchingLocation =>
      _switchingLocation;

  bool get isLocationDatabase =>
      locationId != null;

  // ====================================================
  // ACTIVATE LOCATION DATABASE
  // ====================================================

  static Future<void> activateLocation(
      int locationId,
      ) async {
    if (locationId <= 0) {
      throw ArgumentError(
        'Invalid LocationId: $locationId',
      );
    }

    if (_switchingLocation) {
      throw StateError(
        'Location switching is already in progress.',
      );
    }

    if (_activeLocationId == locationId &&
        _locationDatabase != null) {
      return;
    }

    _switchingLocation = true;

    AppDatabase? newDatabase;

    try {
      // Initialize the new database first.

      newDatabase = AppDatabase._(
        locationId: locationId,
      );

      await newDatabase.initialize();

      final previousDatabase = _locationDatabase;

      // Close the previous location database.

      if (previousDatabase != null) {
        _locationDatabase = null;
        _activeLocationId = null;

        await previousDatabase.close();
      }

      // Activate the authenticated location.

      _locationDatabase = newDatabase;
      _activeLocationId = locationId;

      newDatabase = null;
    } finally {
      try {
        if (newDatabase != null) {
          await newDatabase.close();
        }
      } finally {
        _switchingLocation = false;
      }
    }
  }

  // ====================================================
  // DEACTIVATE LOCATION DATABASE
  // ====================================================

  static Future<void> deactivateLocation() async {
    if (_switchingLocation) {
      throw StateError(
        'Location switching is already in progress.',
      );
    }

    _switchingLocation = true;

    try {
      final database = _locationDatabase;

      _locationDatabase = null;
      _activeLocationId = null;

      if (database != null) {
        await database.close();
      }
    } finally {
      _switchingLocation = false;
    }
  }



// ====================================================
// DATABASE SCHEMA
// ====================================================

  @override
  int get schemaVersion => 3;

  @override
  MigrationStrategy get migration =>
      MigrationStrategy(
        // NEW DATABASE

        onCreate: (Migrator m) async {
          await m.createAll();

          await _seedDefaultTables();

          await _seedDefaultSettings();
        },

        // EXISTING DATABASE MIGRATION

        onUpgrade: (
            Migrator m,
            int from,
            int to,
            ) async {
          // VERSION 1 TO VERSION 2

          if (from < 2) {
            await m.addColumn(
              products,
              products.itemNo,
            );
          }
          if (from < 3) {
            await m.addColumn(bills, bills.cashAmount);
            await m.addColumn(bills, bills.onlineAmount);
            await m.addColumn(bills, bills.inTime);
            await m.addColumn(bills, bills.outTime);
            await customStatement("UPDATE app_settings SET value = '5' WHERE key = 'default_gst'");
          }
        },

        // ENABLE FOREIGN KEY VALIDATION

        beforeOpen: (details) async {
          await customStatement(
            'PRAGMA foreign_keys = ON',
          );
        },
      );


  // ====================================================
  // INITIALIZE DATABASE
  // ====================================================

  Future<void> initialize() async {
    await customSelect('SELECT 1').get();
  }

  // ====================================================
  // DEFAULT RESTAURANT TABLES
  // ====================================================

  Future<void> _seedDefaultTables() async {
    final tableNames = <String>[
      '0',

      ...List.generate(
        20,
            (index) =>
            (index + 1).toString().padLeft(2, '0'),
      ),

      'PR',
      'PR1',
      'PR2',

      ...List.generate(
        20,
            (index) =>
        'T${(index + 1).toString().padLeft(2, '0')}',
      ),
    ];

    await batch((batch) {
      batch.insertAll(
        restaurantTables,
        List.generate(
          tableNames.length,
              (index) =>
              RestaurantTablesCompanion.insert(
                name: tableNames[index],
                sortOrder: Value(index),
              ),
        ),
      );
    });
  }

  // ====================================================
  // DEFAULT APPLICATION SETTINGS
  // ====================================================

  Future<void> _seedDefaultSettings() async {
    final settings = <String, String>{
      'app_mode': 'offline',
      'theme_mode': 'light',
      'next_invoice_number': '1042',
      'next_kot_number': '1',
      'default_gst': '5',
    };

    await batch((batch) {
      batch.insertAll(
        appSettings,
        settings.entries.map((entry) {
          return AppSettingsCompanion.insert(
            key: entry.key,
            value: entry.value,
          );
        }).toList(),
      );
    });
  }

  // ====================================================
  // GET APPLICATION SETTING
  // ====================================================

  Future<String?> getSetting(String key) async {
    final result = await (
        select(appSettings)
          ..where(
                (table) => table.key.equals(key),
          )
    ).getSingleOrNull();

    return result?.value;
  }

  // ====================================================
  // SAVE APPLICATION SETTING
  // ====================================================

  Future<void> saveSetting(
      String key,
      String value,
      ) async {
    await into(appSettings).insertOnConflictUpdate(
      AppSettingsCompanion.insert(
        key: key,
        value: value,
      ),
    );
  }

  // ====================================================
  // WATCH APPLICATION SETTING
  // ====================================================

  Stream<String?> watchSetting(String key) {
    return (
        select(appSettings)
          ..where(
                (table) => table.key.equals(key),
          )
    ).watchSingleOrNull().map(
          (result) => result?.value,
    );
  }
}
