
import 'dart:async';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import '../../core/network/api_config.dart';
import '../../core/database/app_database.dart';
import '../../core/network/api_client.dart';
import '../../core/network/api_endpoints.dart';
import '../../core/network/api_exception.dart';
import '../../core/services/app_mode_service.dart';
import '../../core/services/auth_service.dart';
import '../../core/sync/sync_service.dart';
import '../../core/sync/sync_status.dart';
import '../../models/pos_product.dart';

class ProductRepository extends ChangeNotifier {
 ProductRepository._();

 static final ProductRepository instance =
 ProductRepository._();

 AppDatabase get _db => AppDatabase.businessDatabase;

 AppDatabase? _boundDatabase;

 final ApiClient _api = ApiClient.instance;
 final AppModeService _mode = AppModeService.instance;
 final SyncService _sync = SyncService.instance;
 final Uuid _uuid = const Uuid();

 final List<POSProduct> _items = [];

 StreamSubscription<List<Product>>? _subscription;

 Future<void>? _initializationFuture;
 Future<void>? _refreshFuture;

 bool _initialized = false;
 bool _isLoading = false;
 bool _isRefreshing = false;
 bool _resetting = false;

 int _activeWrites = 0;

 Completer<void>? _writeIdle;

 String? _lastError;

 // ====================================================
 // GETTERS
 // ====================================================

 bool get isInitialized =>
     _initialized &&
         AppDatabase.hasActiveLocation &&
         !AppDatabase.isSwitchingLocation &&
         identical(_boundDatabase, _db);

 List<POSProduct> get all => isInitialized
     ? List.unmodifiable(_items)
     : const <POSProduct>[];

 bool get isLoading => _isLoading;

 bool get isRefreshing => _isRefreshing;

 bool get isSaving => _activeWrites > 0;

 bool get hasLocalProducts => all.isNotEmpty;

 String? get lastError => _lastError;

 int get count => all.length;

 bool get canManageProducts =>
     isInitialized &&
         _mode.isOnline &&
         !_mode.isSwitching &&
         !_resetting &&
         !AuthService.isLoggingOut &&
         !_sync.isDrainingForLogout &&
         _api.isNetworkEnabled &&
         !isSaving &&
         !isRefreshing;

 int get nextId {
  final products = all;

  if (products.isEmpty) return 1;

  return products
      .map((product) => product.id)
      .reduce((a, b) => a > b ? a : b) +
      1;
 }

 // ====================================================
 // INITIALIZATION
 // ====================================================

 Future<void> initialize() {
  if (_resetting) {
   return Future.error(
    StateError('Location session is closing.'),
   );
  }

  if (!AppDatabase.hasActiveLocation ||
      AppDatabase.isSwitchingLocation) {
   return Future<void>.value();
  }

  if (isInitialized) {
   return Future<void>.value();
  }

  return _initializationFuture ??=
  Future<void>.microtask(_initializeInternal);
 }

 Future<void> _initializeInternal() async {
  _isLoading = true;
  _initialized = false;

  notifyListeners();

  try {
   final database = _db;

   await _subscription?.cancel();

   _subscription = null;

   _items.clear();

   _boundDatabase = database;

   await database.initialize();

   final products =
   await _productQuery(database).get();

   _ensureLocation(database);

   _initialized = true;
   _lastError = null;

   _applyProducts(products);

   _subscription = _productQuery(database)
       .watch()
       .listen(
        (products) {
     if (_isCurrentDatabase(database)) {
      _applyProducts(products);
     }
    },
    onError: (Object error) {
     if (_isCurrentDatabase(database)) {
      _lastError = 'Unable to load products.';
      notifyListeners();
     }
    },
   );
  } catch (error) {
   _initialized = false;
   _items.clear();

   _lastError = 'Product initialization failed.';

   rethrow;
  } finally {
   _isLoading = false;
   _initializationFuture = null;

   notifyListeners();
  }
 }

 // ====================================================
 // LOCATION VALIDATION
 // ====================================================

 bool _isCurrentDatabase(AppDatabase database) {
  return AppDatabase.hasActiveLocation &&
      !AppDatabase.isSwitchingLocation &&
      identical(database, _db);
 }

 void _ensureLocation(AppDatabase database) {
  if (!_isCurrentDatabase(database)) {
   throw StateError('Active location has changed.');
  }
 }

 // ====================================================
 // ONLINE VALIDATION
 // ====================================================

 void _requireOnline() {
  if (!_mode.isOnline ||
      !_api.isNetworkEnabled) {
   throw StateError(
    'Product management is available '
        'only in Online Mode.',
   );
  }

  if (_resetting ||
      AuthService.isLoggingOut ||
      _sync.isDrainingForLogout ||
      _mode.isSwitching ||
      AppDatabase.isSwitchingLocation ||
      !AppDatabase.hasActiveLocation) {
   throw StateError(
    'Product operation is currently unavailable.',
   );
  }
 }

 // ====================================================
 // LOCAL PRODUCT QUERY
 // ====================================================

 SimpleSelectStatement<$ProductsTable, Product>
 _productQuery(AppDatabase database) {
  return database.select(database.products)
   ..where(
        (table) => table.isDeleted.equals(false),
   )
   ..orderBy([
        (table) => OrderingTerm.asc(table.sortOrder),
        (table) => OrderingTerm.asc(table.id),
   ]);
 }

 void _applyProducts(List<Product> products) {
  _items
   ..clear()
   ..addAll(
    products.map(POSProduct.fromDatabase),
   );

  notifyListeners();
 }

 // ====================================================
 // CHECK LOCAL PRODUCT RECORDS
 // ====================================================

 Future<bool> hasLocalRecords() async {
  if (!AppDatabase.hasActiveLocation ||
      AppDatabase.isSwitchingLocation) {
   return false;
  }

  final database = _db;

  final records = await (
      _productQuery(database)..limit(1)
  ).get();

  _ensureLocation(database);

  return records.isNotEmpty;
 }

 // ====================================================
 // RELOAD LOCAL PRODUCTS
 // ====================================================

 Future<void> reloadLocal() async {
  if (!AppDatabase.hasActiveLocation ||
      AppDatabase.isSwitchingLocation) {
   return;
  }

  await initialize();

  if (!isInitialized) return;

  final database = _db;

  final products =
  await _productQuery(database).get();

  if (_isCurrentDatabase(database)) {
   _applyProducts(products);
  }
 }

 POSProduct? getById(int id) {
  for (final product in all) {
   if (product.id == id) {
    return product;
   }
  }

  return null;
 }

 Future<Product?> _findLocalProduct(
     AppDatabase database,
     int id,
     ) {
  return (
      database.select(database.products)
       ..where(
            (table) => table.id.equals(id),
       )
  ).getSingleOrNull();
 }

 Future<Product?> _findByServerId(
     AppDatabase database,
     int serverId,
     ) {
  return (
      database.select(database.products)
       ..where(
            (table) => table.serverId.equals(serverId),
       )
  ).getSingleOrNull();
 }

 // ====================================================
 // EXISTING PENDING PRODUCT RECORDS
 // ====================================================

 Future<void> _requireNoPendingChanges(
     AppDatabase database,
     String productUuid,
     ) async {
  final pending = await (
      database.select(database.syncQueue)
       ..where(
            (table) =>
        table.entityType.equals(
         SyncEntity.product,
        ) &
        table.entityUuid.equals(
         productUuid,
        ) &
        table.status
            .equals(SyncStatus.synced.value)
            .not(),
       )
       ..limit(1)
  ).get();

  if (pending.isNotEmpty) {
   throw StateError(
    'This product has previous pending changes. '
        'Please complete synchronization first.',
   );
  }
 }

 // ====================================================
 // WRITE OPERATION GUARD
 // ====================================================

 Future<T> _write<T>(
     Future<T> Function(AppDatabase database) action,
     ) async {
  _requireOnline();

  await initialize();

  _requireOnline();

  if (!isInitialized ||
      isSaving ||
      isRefreshing) {
   throw StateError(
    'Another product operation is in progress.',
   );
  }

  final database = _db;

  _activeWrites++;

  _writeIdle ??= Completer<void>();

  _lastError = null;

  notifyListeners();

  try {
   return await action(database);
  } catch (error) {
   _lastError = _formatError(
    error,
    'Unable to save product.',
   );

   rethrow;
  } finally {
   _activeWrites--;

   if (_activeWrites == 0) {
    _writeIdle?.complete();
    _writeIdle = null;
   }

   notifyListeners();
  }
 }

 // ====================================================
 // ADD PRODUCT - API FIRST
 // ====================================================

 Future<POSProduct> addProduct({
  required String itemNo,
  required String name,
  required double price,
 }) {
  return _write((database) async {
   final code = itemNo.trim();

   _validateProduct(name, price);

   if (code.isEmpty) {
    throw ArgumentError('Item No is required.');
   }

   final locationId =
   await AuthService.getLocationId();

   if (locationId == null || locationId <= 0 || locationId != database.locationId) {
    throw StateError('Invalid or changed LocationId.');
   }
   final userById = await AuthService.getEmployeeId();

   if (userById == null || userById <= 0) {
    throw StateError(
     'Employee ID is missing. Please log out and log in again '
         'before editing items.',
    );
   }
   _ensureLocation(database);
   _requireOnline();

   // Check latest server list before adding.

   final beforeResponse = await _api.get(
    ApiEndpoints.getItem,
    queryParameters: ApiConfig.itemLocationQuery(database.locationId),
    headers: ApiConfig.itemHeaders,
    requiresAuth: false,
   );

   _validateServerResponse(beforeResponse);

   final beforeItems =
   _extractProductList(beforeResponse)
       .map((json) => POSProduct.fromJson(json))
       .toList();

   final duplicate = beforeItems.any(
        (product) =>
    product.itemNo.toLowerCase() ==
        code.toLowerCase(),
   );

   if (duplicate) {
    throw StateError('Item No already exists.');
   }

   _ensureLocation(database);
   _requireOnline();

   // ADD ITEM ON LIVE SERVER

   final response = await _api.post(
    ApiEndpoints.addItem,
    headers: ApiConfig.itemHeaders,
    requiresAuth: false,
    body: {
     'itemNo': code,
     'name': name.trim(),
     'mrp': price,
     'locationId': locationId,
     'userById': userById,
    },
    isBackground: false,
   );

   _validateServerResponse(response);

   // FETCH ACTUAL SERVER ITEM ID

   try {
    _ensureLocation(database);

    final listResponse = await _api.get(
     ApiEndpoints.getItem,
     queryParameters: ApiConfig.itemLocationQuery(database.locationId),
     headers: ApiConfig.itemHeaders,
     requiresAuth: false,
     isBackground: false,
    );

    _validateServerResponse(listResponse);

    final serverProducts =
    _extractProductList(listResponse)
        .map((json) => POSProduct.fromJson(json))
        .toList();

    final matches = serverProducts.where(
         (product) =>
     product.itemNo.toLowerCase() ==
         code.toLowerCase() &&
         product.isSynced,
    ).toList();

    if (matches.length != 1) {
     throw StateError(
      'Unable to identify the newly added item.',
     );
    }

    final serverProduct = matches.single;

    _validateProduct(
     serverProduct.name,
     serverProduct.price,
    );

    _ensureLocation(database);

    await database.transaction(() async {
     _ensureLocation(database);

     await _mergeServerProduct(
      database,
      serverProduct,
     );
    });

    await reloadLocal();

    final saved = await _findByServerId(
     database,
     serverProduct.serverId!,
    );

    if (saved == null) {
     throw StateError(
      'Unable to load the saved item.',
     );
    }

    return POSProduct.fromDatabase(saved);
   } catch (_) {
    throw StateError(
     'Item added successfully on server, '
         'but local download failed. '
         'Please refresh the item list. '
         'Do not add the same item again.',
    );
   }
  });
 }

 // ====================================================
 // UPDATE PRODUCT - API FIRST
 // ====================================================

 Future<POSProduct> updateProduct(
     POSProduct product,
     ) {
  return _write((database) async {
   _validateProduct(
    product.name,
    product.price,
   );

   final itemNo = product.itemNo.trim();

   if (itemNo.isEmpty) {
    throw ArgumentError('Item No is required.');
   }

   final existing = await _findLocalProduct(
    database,
    product.id,
   );

   if (existing == null || existing.isDeleted) {
    throw StateError('Item not found.');
   }

   if (product.uuid.isNotEmpty &&
       product.uuid != existing.uuid) {
    throw StateError('Invalid product record.');
   }

   final serverId = existing.serverId;

   if (serverId == null || serverId <= 0) {
    throw StateError(
     'Server ItemId is missing. '
         'Please refresh the item list.',
    );
   }

   final userById = await AuthService.getEmployeeId();

   if (userById == null || userById <= 0) {
    throw StateError(
     'Employee ID is missing. Please log out and log in again '
         'before editing items.',
    );
   }

   await _requireNoPendingChanges(
    database,
    existing.uuid,
   );

   _ensureLocation(database);
   _requireOnline();

   // CHECK DUPLICATE ITEM CODE

   final duplicate = all.any(
        (item) =>
    item.id != product.id &&
        item.itemNo.toLowerCase() ==
            itemNo.toLowerCase(),
   );

   if (duplicate) {
    throw StateError('Item No already exists.');
   }

   // UPDATE ITEM ON LIVE SERVER

   final response = await _api.put(
    ApiEndpoints.editItem,
    headers: ApiConfig.itemHeaders,
    requiresAuth: false,
    body: {
     'itemId': serverId,
     'itemNo': itemNo,
     'name': product.name.trim(),
     'mrp': product.price,
     'userById': userById,
    },
    isBackground: false,
   );

   _validateServerResponse(response);

   try {
    final data = response['Data'];

    if (data is! Map) {
     throw const FormatException(
      'Invalid updated item response.',
     );
    }

    final updated = POSProduct.fromJson(
     Map<String, dynamic>.from(data),
    );

    if (updated.serverId != serverId ||
        updated.itemNo.isEmpty) {
     throw const FormatException(
      'Invalid updated item details.',
     );
    }

    _validateProduct(
     updated.name,
     updated.price,
    );

    _ensureLocation(database);

    // UPDATE LOCAL DATABASE AFTER API SUCCESS

    await database.transaction(() async {
     _ensureLocation(database);

     await (
         database.update(database.products)
          ..where(
               (table) =>
               table.id.equals(existing.id),
          )
     ).write(
      ProductsCompanion(
       itemNo: Value(updated.itemNo),
       name: Value(updated.name),
       price: Value(updated.price),
       updatedAt: Value(DateTime.now()),
      ),
     );
    });

    await reloadLocal();

    final saved = await _findLocalProduct(
     database,
     existing.id,
    );

    if (saved == null) {
     throw StateError(
      'Unable to load updated item.',
     );
    }

    return POSProduct.fromDatabase(saved);
   } catch (_) {
    throw StateError(
     'Item updated successfully on server, '
         'but local update failed. '
         'Please refresh the item list.',
    );
   }
  });
 }

 // ====================================================
 // EXISTING SAVE METHOD
 // ====================================================

 Future<void> save(POSProduct product) async {
  _requireOnline();

  await initialize();

  _requireOnline();

  if (!isInitialized) {
   throw StateError('No active location.');
  }

  final database = _db;

  final existing = product.id > 0
      ? await _findLocalProduct(
   database,
   product.id,
  )
      : null;

  _ensureLocation(database);

  if (existing == null) {
   await addProduct(
    itemNo: product.itemNo,
    name: product.name,
    price: product.price,
   );
  } else {
   await updateProduct(product);
  }
 }
 POSProduct? getByItemNo(String itemNo) {
  final code = itemNo.trim().toLowerCase();

  if (code.isEmpty) return null;

  final matches = all.where(
       (product) =>
   product.itemNo.toLowerCase() == code,
  ).toList();

  return matches.length == 1
      ? matches.single
      : null;
 }
 // ====================================================
 // DELETE PRODUCT - PERMANENTLY DISABLED
 // ====================================================

 Future<void> delete(int id) async {
  throw StateError(
   'Product deletion is not allowed.',
  );
 }

 // ====================================================
 // REFRESH SERVER PRODUCTS
 // ====================================================

 Future<void> refreshFromServer() {
  if (_resetting ||
      AuthService.isLoggingOut ||
      _sync.isDrainingForLogout ||
      !_mode.isOnline ||
      !_api.isNetworkEnabled ||
      !AppDatabase.hasActiveLocation ||
      AppDatabase.isSwitchingLocation) {
   return Future.error(
    StateError(
     'Product download requires an active '
         'Online session.',
    ),
   );
  }

  if (isSaving) {
   return Future.error(
    StateError(
     'Please wait for the product save to finish.',
    ),
   );
  }

  return _refreshFuture ??=
  Future<void>.microtask(_refreshInternal);
 }

 Future<void> _refreshInternal() async {
  _isRefreshing = true;
  _lastError = null;

  notifyListeners();

  try {
   await initialize();

   if (!isInitialized ||
       !_mode.isOnline ||
       !_api.isNetworkEnabled ||
       _resetting ||
       AuthService.isLoggingOut) {
    throw StateError(
     'Item download is currently unavailable.',
    );
   }

   final database = _db;

   // LIVE GET ITEM API

   final response = await _api.get(
    ApiEndpoints.getItem,
    queryParameters: ApiConfig.itemLocationQuery(database.locationId),
    headers: ApiConfig.itemHeaders,
    requiresAuth: false,
    isBackground: true,
   );

   _ensureLocation(database);

   _validateServerResponse(response);

   final records = _extractProductList(response);

   final serverIds = <int>{};

   await database.transaction(() async {
    _ensureLocation(database);

    for (int i = 0; i < records.length; i++) {
     final product = POSProduct.fromJson(
      records[i],
     ).copyWith(
      sortOrder: i + 1,
     );

     if (!product.isSynced) {
      throw const FormatException(
       'Invalid server ItemId.',
      );
     }

     if (product.itemNo.trim().isEmpty) {
      throw const FormatException(
       'Server ItemNo is missing.',
      );
     }

     if (!serverIds.add(product.serverId!)) {
      throw const FormatException(
       'Duplicate ItemId in server response.',
      );
     }

     _validateProduct(
      product.name,
      product.price,
     );

     await _mergeServerProduct(
      database,
      product,
     );
    }

    // GetItem is the complete catalog for this location. Previous versions
    // downloaded an unscoped catalog. Keep historical rows/IDs for existing
    // KOTs, bills and queues, but hide products missing from the scoped list.
    _ensureLocation(database);
    final activeRows = await _productQuery(database).get();
    for (final row in activeRows) {
     if (!serverIds.contains(row.serverId)) {
      await (database.update(database.products)
        ..where((t) => t.id.equals(row.id))).write(
       ProductsCompanion(isDeleted: const Value(true)),
      );
     }
    }
    _ensureLocation(database);
   });

   await reloadLocal();

   _lastError = null;
  } catch (error) {
   _lastError = _formatError(
    error,
    'Unable to download items. '
        'Please check your connection.',
   );

   rethrow;
  } finally {
   _isRefreshing = false;
   _refreshFuture = null;

   notifyListeners();
  }
 }

 // ====================================================
 // MERGE SERVER PRODUCTS WITHOUT DUPLICATES
 // ====================================================

 Future<void> _mergeServerProduct(
     AppDatabase database,
     POSProduct product,
     ) async {
  if (!product.isSynced) {
   throw StateError('Invalid server ItemId.');
  }

  final existing = await _findByServerId(
   database,
   product.serverId!,
  );

  if (existing != null) {
   // PRESERVE EXISTING PENDING OPERATIONS

   final pending = await (
       database.select(database.syncQueue)
        ..where(
             (table) =>
         table.entityType.equals(
          SyncEntity.product,
         ) &
         table.entityUuid.equals(
          existing.uuid,
         ) &
         table.status
             .equals(SyncStatus.synced.value)
             .not(),
        )
        ..limit(1)
   ).get();

   if (pending.isNotEmpty) {
    return;
   }

   // UPDATE EXISTING PRODUCT

   await (
       database.update(database.products)
        ..where(
             (table) => table.id.equals(existing.id),
        )
   ).write(
    ProductsCompanion(
     serverId: Value(product.serverId),
     itemNo: Value(product.itemNo),
     name: Value(product.name),
     price: Value(product.price),
     sortOrder: Value(
      product.sortOrder > 0
          ? product.sortOrder
          : existing.sortOrder,
     ),
     isDeleted: const Value(false),
     updatedAt: Value(DateTime.now()),
    ),
   );

   return;
  }

  // INSERT NEW PRODUCT

  final now = DateTime.now();

  await database.into(database.products).insert(
   ProductsCompanion.insert(
    uuid: _uuid.v4(),
    serverId: Value(product.serverId),
    itemNo: Value(product.itemNo),
    name: product.name,
    price: product.price,
    sortOrder: Value(product.sortOrder),
    isDeleted: const Value(false),
    createdAt: Value(
     product.createdAt ?? now,
    ),
    updatedAt: Value(now),
   ),
  );
 }

 // ====================================================
 // VALIDATE API RESPONSE
 // ====================================================

 void _validateServerResponse(dynamic response) {
  if (response is! Map) {
   throw const FormatException(
    'Invalid server response.',
   );
  }

  if (response['APIStatus']?.toString() != '0') {
   throw FormatException(
    response['Message']?.toString() ??
        'Item operation failed.',
   );
  }
 }

 // ====================================================
 // EXTRACT SERVER PRODUCT ID
 // ====================================================

 int? _extractServerId(dynamic response) {
  if (response is! Map) return null;

  dynamic data =
      response['Data'] ??
          response['data'] ??
          response;

  if (data is List && data.length == 1) {
   data = data.first;
  }

  if (data is Map && data['product'] is Map) {
   data = data['product'];
  }

  if (data is! Map) return null;

  final value =
      data['Id'] ??
          data['id'] ??
          data['server_id'] ??
          data['ProductId'] ??
          data['product_id'];

  final id = int.tryParse(
   value?.toString() ?? '',
  );

  return id != null && id > 0 ? id : null;
 }

 // ====================================================
 // EXTRACT PRODUCT LIST
 // ====================================================

 List<Map<String, dynamic>> _extractProductList(
     dynamic response,
     ) {
  dynamic data = response;

  if (response is Map) {
   _validateServerResponse(response);

   data = response['Data'] ??
       response['data'] ??
       response['products'];
  }

  if (data is Map) {
   data = data['products'] ?? data['items'];
  }

  if (data is! List) {
   throw const FormatException(
    'Invalid product response.',
   );
  }

  return data.map((item) {
   if (item is! Map) {
    throw const FormatException(
     'Invalid product record.',
    );
   }

   return Map<String, dynamic>.from(item);
  }).toList();
 }

 // ====================================================
 // WAIT FOR ACTIVE OPERATIONS
 // ====================================================

 Future<void> waitUntilIdle() async {
  while (true) {
   final initialization = _initializationFuture;
   final refresh = _refreshFuture;
   final writes = _writeIdle?.future;

   if (initialization == null &&
       refresh == null &&
       writes == null) {
    return;
   }

   if (initialization != null) {
    try {
     await initialization;
    } catch (_) {}
   }

   if (refresh != null) {
    try {
     await refresh;
    } catch (_) {}
   }

   if (writes != null) {
    await writes;
   }
  }
 }

 // ====================================================
 // LOCATION SESSION RESET
 // ====================================================

 Future<void> resetLocationSession() async {
  _resetting = true;

  try {
   await waitUntilIdle();

   await _subscription?.cancel();

   _subscription = null;
   _boundDatabase = null;

   _items.clear();

   _initialized = false;
   _isLoading = false;
   _isRefreshing = false;
   _lastError = null;
  } finally {
   _resetting = false;

   notifyListeners();
  }
 }

 // ====================================================
 // PRODUCT VALIDATION
 // ====================================================

 void _validateProduct(
     String name,
     double price,
     ) {
  if (name.trim().isEmpty) {
   throw ArgumentError(
    'Product name is required.',
   );
  }

  if (!price.isFinite || price <= 0) {
   throw ArgumentError(
    'Product price must be greater than zero.',
   );
  }
 }

 // ====================================================
 // ERROR HANDLING
 // ====================================================

 String _formatError(
     Object error,
     String fallback,
     ) {
  if (error is ApiException) {
   return error.message;
  }

  if (error is FormatException) {
   return error.message;
  }

  if (error is StateError) {
   return error.message.toString();
  }

  if (error is ArgumentError) {
   return error.message?.toString() ?? fallback;
  }

  return fallback;
 }

 void clearError() {
  _lastError = null;

  notifyListeners();
 }

 // ====================================================
 // DISPOSE
 // ====================================================

 @override
 void dispose() {
  _subscription?.cancel();

  super.dispose();
 }
}
