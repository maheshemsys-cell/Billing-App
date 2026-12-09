import 'package:drift/drift.dart';

// ======================================================
// PRODUCT MASTER
// ======================================================


class Products extends Table {
  // LOCAL SQLITE ID

  IntColumn get id =>
      integer().autoIncrement()();

  // UNIQUE LOCAL IDENTIFIER

  TextColumn get uuid =>
      text().unique()();

  // SERVER ITEM ID

  IntColumn get serverId =>
      integer().nullable()();

  // ACTUAL ITEM CODE FROM LIVE API

  TextColumn get itemNo =>
      text().nullable()();

  // ITEM NAME

  TextColumn get name =>
      text()();

  // ITEM MRP

  RealColumn get price =>
      real()();

  // DISPLAY ORDER

  IntColumn get sortOrder =>
      integer().withDefault(
        const Constant(0),
      )();

  // SOFT DELETE FLAG

  BoolColumn get isDeleted =>
      boolean().withDefault(
        const Constant(false),
      )();

  // CREATED DATE

  DateTimeColumn get createdAt =>
      dateTime().withDefault(
        currentDateAndTime,
      )();

  // UPDATED DATE

  DateTimeColumn get updatedAt =>
      dateTime().withDefault(
        currentDateAndTime,
      )();
}


// ======================================================
// RESTAURANT TABLES - LOCAL ONLY
// ======================================================

class RestaurantTables extends Table {
  IntColumn get id => integer().autoIncrement()();

  TextColumn get name => text().unique()();

  IntColumn get sortOrder =>
      integer().withDefault(const Constant(0))();

  DateTimeColumn get createdAt =>
      dateTime().withDefault(currentDateAndTime)();
}

// ======================================================
// KOT ORDERS - LOCAL ONLY
// ======================================================

class KotOrders extends Table {
  IntColumn get id => integer().autoIncrement()();

  TextColumn get uuid => text().unique()();

  IntColumn get kotNumber => integer()();

  IntColumn get tableId => integer()
      .unique()
      .references(RestaurantTables, #id)();

  TextColumn get customer =>
      text().withDefault(const Constant('Guest'))();

  TextColumn get payment =>
      text().withDefault(const Constant('Cash'))();

  RealColumn get discountPercent =>
      real().withDefault(const Constant(0.0))();

  RealColumn get taxRate =>
      real().withDefault(const Constant(0.0))();

  DateTimeColumn get createdAt =>
      dateTime().withDefault(currentDateAndTime)();

  DateTimeColumn get updatedAt =>
      dateTime().withDefault(currentDateAndTime)();
}

// ======================================================
// KOT ITEMS - LOCAL ONLY
// ======================================================

class KotItems extends Table {
  IntColumn get id => integer().autoIncrement()();

  IntColumn get kotId => integer().references(
    KotOrders,
    #id,
    onDelete: KeyAction.cascade,
  )();

  IntColumn get productId => integer()();

  TextColumn get productName => text()();

  RealColumn get price => real()();

  IntColumn get quantity => integer()();
}

// ======================================================
// GENERATED BILLS
// ======================================================

class Bills extends Table {
  IntColumn get id => integer().autoIncrement()();

  TextColumn get uuid => text().unique()();

  IntColumn get serverId => integer().nullable()();

  IntColumn get number => integer()();

  TextColumn get billTableName =>
      text().named('table_name')();

  TextColumn get customer =>
      text().withDefault(const Constant('Guest'))();

  TextColumn get payment =>
      text().withDefault(const Constant('Cash'))();

  TextColumn get paymentStatus =>
      text().withDefault(const Constant('paid'))();

  // Nullable to preserve all bills created before schema v3.
  RealColumn get cashAmount => real().nullable()();
  RealColumn get onlineAmount => real().nullable()();
  DateTimeColumn get inTime => dateTime().nullable()();
  DateTimeColumn get outTime => dateTime().nullable()();

  DateTimeColumn get billDate => dateTime()();

  RealColumn get subtotal => real()();

  RealColumn get tax =>
      real().withDefault(const Constant(0.0))();

  RealColumn get discount =>
      real().withDefault(const Constant(0.0))();

  RealColumn get total => real()();

  RealColumn get taxRate =>
      real().withDefault(const Constant(0.0))();

  TextColumn get syncStatus =>
      text().withDefault(const Constant('pending'))();

  DateTimeColumn get createdAt =>
      dateTime().withDefault(currentDateAndTime)();
}

// ======================================================
// BILL ITEMS
// ======================================================

class BillItems extends Table {
  IntColumn get id => integer().autoIncrement()();

  IntColumn get billId => integer().references(
    Bills,
    #id,
    onDelete: KeyAction.cascade,
  )();

  IntColumn get productId => integer()();

  TextColumn get productName => text()();

  RealColumn get price => real()();

  IntColumn get quantity => integer()();

  RealColumn get total => real()();
}

// ======================================================
// LOCAL USER PROFILE
// ======================================================

class Users extends Table {
  IntColumn get id => integer().autoIncrement()();

  IntColumn get serverId => integer().nullable()();

  TextColumn get userName => text().unique()();

  TextColumn get fullName => text().nullable()();

  TextColumn get role =>
      text().withDefault(const Constant('user'))();

  BoolColumn get isActive =>
      boolean().withDefault(const Constant(true))();

  DateTimeColumn get lastLogin => dateTime().nullable()();
}

// ======================================================
// SHOP SETTINGS
// ======================================================

class ShopSettings extends Table {
  TextColumn get key => text()();

  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

// ======================================================
// APPLICATION SETTINGS
// ======================================================

class AppSettings extends Table {
  TextColumn get key => text()();

  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

// ======================================================
// OFFLINE SYNC QUEUE
// ======================================================

class SyncQueue extends Table {
  IntColumn get id => integer().autoIncrement()();

  TextColumn get operationId => text().unique()();

  TextColumn get entityType => text()();

  TextColumn get entityUuid => text()();

  TextColumn get operation => text()();

  TextColumn get payload => text()();

  TextColumn get status =>
      text().withDefault(const Constant('pending'))();

  IntColumn get retryCount =>
      integer().withDefault(const Constant(0))();

  TextColumn get lastError => text().nullable()();

  DateTimeColumn get createdAt =>
      dateTime().withDefault(currentDateAndTime)();

  DateTimeColumn get syncedAt => dateTime().nullable()();
}