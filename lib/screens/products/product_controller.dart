
import 'package:flutter/foundation.dart';

import '../../models/pos_product.dart';
import 'product_repository.dart';
import '../../core/database/app_database.dart';
import '../../core/services/app_mode_service.dart';
import '../../core/services/auth_service.dart';
import '../../core/network/api_exception.dart';
import '../../core/sync/sync_service.dart';

class ProductController extends ChangeNotifier {
 ProductController() {
  _repository.addListener(_forward);
  _mode.addListener(_forward);
  _sync.addListener(_forward);
 }

 final ProductRepository _repository =
     ProductRepository.instance;

 final AppModeService _mode =
     AppModeService.instance;

 final SyncService _sync =
     SyncService.instance;

 bool _disposed = false;
 bool _isSaving = false;
 bool _isInitializing = false;
 bool _isRefreshing = false;

 String? _error;
 String? _refreshWarning;

 // ====================================================
 // PRODUCT GETTERS
 // ====================================================

 List<POSProduct> get products => _repository.all;

 List<POSProduct> get all => products;

 int get count => products.length;

 int get nextId => _repository.nextId;

 bool get isEmpty => products.isEmpty;

 bool get hasLocalProducts => products.isNotEmpty;

 bool get isInitialized => _repository.isInitialized;

 // ====================================================
 // LOADING STATES
 // ====================================================

 bool get isLoading =>
     _isInitializing || _repository.isLoading;

 bool get isSaving =>
     _isSaving || _repository.isSaving;

 bool get isRefreshing =>
     _isRefreshing || _repository.isRefreshing;

 bool get isBusy =>
     isLoading || isSaving || isRefreshing;

 // ====================================================
 // APPLICATION MODE
 // ====================================================

 bool get isOnline => _mode.isOnline;

 bool get isOffline => _mode.isOffline;

 bool get isSessionLocked =>
     _disposed ||
         !AppDatabase.hasActiveLocation ||
         AppDatabase.isSwitchingLocation ||
         AuthService.isLoggingOut ||
         _mode.isSwitching ||
         _sync.isDrainingForLogout;

 // ====================================================
 // ACTION PERMISSIONS
 // ====================================================

 bool get canManageProducts =>
     isOnline &&
         !isSessionLocked &&
         !isBusy &&
         _repository.canManageProducts;

 bool get canAddProduct => canManageProducts;

 bool get canEditProduct => canManageProducts;

 bool get canRefreshProducts =>
     isOnline &&
         !isSessionLocked &&
         !isBusy;

 bool get canDeleteProduct => false;

 // ====================================================
 // ERROR AND REFRESH WARNING
 // ====================================================

 String? get error =>
     _error ?? _repository.lastError;

 String? get refreshWarning => _refreshWarning;

 bool get hasError => error != null;

 String get emptyMessage {
  if (isSessionLocked) {
   return 'Location session is currently unavailable.';
  }

  if (isOffline) {
   return 'No products available for this location.\n'
       'Please switch to Online Mode and download '
       'the product list before starting billing.';
  }

  if (hasError) {
   return '${error!}\n'
       'Please refresh the product list or '
       'contact your administrator.';
  }

  return 'No products available.\n'
      'Please refresh the product list or '
      'contact your administrator.';
 }

 // ====================================================
 // SESSION VALIDATION
 // ====================================================

 bool _checkSession() {
  if (!isSessionLocked) return true;

  _error = 'Location session is currently unavailable.';

  _notify();

  return false;
 }

 bool _checkOnline() {
  if (!_checkSession()) return false;

  if (!isOnline) {
   _error = 'Product management is available '
       'only in Online Mode.';

   _notify();

   return false;
  }

  return true;
 }

 // ====================================================
 // INITIALIZE
 // ====================================================

 Future<void> initialize({
  bool refreshOnline = false,
 }) async {
  if (_isInitializing || isSessionLocked) return;

  _isInitializing = true;
  _error = null;

  _notify();

  try {
   await _repository.initialize();

   if (refreshOnline &&
       isOnline &&
       !isSessionLocked) {
    await _repository.refreshFromServer();
   }
  } catch (error) {
   _error = _formatError(
    error,
    'Unable to load products.',
   );
  } finally {
   _isInitializing = false;

   _notify();
  }
 }

 // ====================================================
 // PRODUCT LOOKUP
 // ====================================================

 POSProduct? getById(int id) {
  return _repository.getById(id);
 }

 POSProduct? getByItemNo(String itemNo) {
  return _repository.getByItemNo(itemNo);
 }

 POSProduct? getByServerId(int itemId) {
  for (final product in products) {
   if (product.serverId == itemId) {
    return product;
   }
  }

  return null;
 }

 POSProduct? getBySerial(int serial) {
  final items = products;

  if (serial <= 0 || serial > items.length) {
   return null;
  }

  return items[serial - 1];
 }

 // ====================================================
 // SEARCH ITEM NO OR NAME
 // ====================================================

 List<POSProduct> search(String query) {
  final value = query.trim().toLowerCase();

  if (value.isEmpty) {
   return products;
  }

  return products.where((product) {
   final name = product.name.toLowerCase();

   final itemNo = product.itemNo.toLowerCase();

   return name.contains(value) ||
       itemNo.contains(value);
  }).toList();
 }

 // ====================================================
 // AUTO REFRESH AFTER SUCCESSFUL ADD / EDIT
 // ====================================================

 Future<void> _refreshAfterSave(
     AppDatabase database,
     ) async {
  // Do not refresh another location's database.

  if (isSessionLocked ||
      !isOnline ||
      !identical(
       database,
       AppDatabase.businessDatabase,
      )) {
   _refreshWarning =
   'Item saved successfully. '
       'Refresh the product list in Online Mode.';

   return;
  }

  _isRefreshing = true;
  _refreshWarning = null;

  _notify();

  try {
   // Fetch latest complete item list from server.
   // Repository merges server data into SQLite.

   await _repository.refreshFromServer();
  } catch (error) {
   // The Add / Edit already succeeded.
   // Never report the successful write as failed
   // just because the subsequent refresh failed.

   _refreshWarning =
   'Item saved successfully, but automatic '
       'refresh failed. Please refresh manually.';

   debugPrint(
    '[PRODUCT AUTO REFRESH] $error',
   );
  } finally {
   _isRefreshing = false;

   _notify();
  }
 }

 // ====================================================
 // ADD PRODUCT - ONLINE ONLY
 // ====================================================

 Future<POSProduct?> addProduct({
  required String itemNo,
  required String name,
  required double price,
 }) async {
  if (isBusy || !_checkOnline()) return null;

  if (!_validateProduct(itemNo, name, price)) {
   return null;
  }

  final database = AppDatabase.businessDatabase;

  _isSaving = true;
  _error = null;
  _refreshWarning = null;

  _notify();

  try {
   final saved = await _repository.addProduct(
    itemNo: itemNo.trim(),
    name: name.trim(),
    price: price,
   );

   // Automatically refresh the list.

   await _refreshAfterSave(database);

   return saved;
  } catch (error) {
   _error = _formatError(
    error,
    'Unable to add item.',
   );

   return null;
  } finally {
   _isSaving = false;

   _notify();
  }
 }

 // ====================================================
 // UPDATE PRODUCT - ONLINE ONLY
 // ====================================================

 Future<POSProduct?> updateProduct(
     POSProduct product,
     ) async {
  if (isBusy || !_checkOnline()) return null;

  if (!_validateProduct(
   product.itemNo,
   product.name,
   product.price,
  )) {
   return null;
  }

  if (!product.isSynced) {
   _error = 'Server ItemId is missing. '
       'Please refresh the item list.';

   _notify();

   return null;
  }

  final database = AppDatabase.businessDatabase;

  _isSaving = true;
  _error = null;
  _refreshWarning = null;

  _notify();

  try {
   final saved = await _repository.updateProduct(
    product.copyWith(
     itemNo: product.itemNo.trim(),
     name: product.name.trim(),
    ),
   );

   // Automatically refresh after EditItem success.

   await _refreshAfterSave(database);

   return saved;
  } catch (error) {
   _error = _formatError(
    error,
    'Unable to update item.',
   );

   return null;
  } finally {
   _isSaving = false;

   _notify();
  }
 }

 // ====================================================
 // SAVE PRODUCT
 // ====================================================

 Future<bool> save(POSProduct product) async {
  if (isBusy || !_checkOnline()) return false;

  if (!_validateProduct(
   product.itemNo,
   product.name,
   product.price,
  )) {
   return false;
  }

  final database = AppDatabase.businessDatabase;

  _isSaving = true;
  _error = null;
  _refreshWarning = null;

  _notify();

  try {
   await _repository.save(
    product.copyWith(
     itemNo: product.itemNo.trim(),
     name: product.name.trim(),
    ),
   );

   await _refreshAfterSave(database);

   return true;
  } catch (error) {
   _error = _formatError(
    error,
    'Unable to save item.',
   );

   return false;
  } finally {
   _isSaving = false;

   _notify();
  }
 }

 // ====================================================
 // DELETE DISABLED
 // ====================================================

 bool get isDeleting => false;

 int? get deletingProductId => null;

 bool isDeletingProduct(int id) => false;

 Future<bool> delete(int id) async {
  _error = 'Product deletion is not allowed.';

  _notify();

  return false;
 }

 // ====================================================
 // MANUAL REFRESH
 // ====================================================

 Future<bool> refresh() async {
  if (isBusy || !_checkOnline()) {
   return false;
  }

  _isRefreshing = true;
  _error = null;
  _refreshWarning = null;

  _notify();

  try {
   await _repository.initialize();

   if (!_checkOnline()) return false;

   await _repository.refreshFromServer();

   return true;
  } catch (error) {
   _error = _formatError(
    error,
    'Unable to refresh items.',
   );

   return false;
  } finally {
   _isRefreshing = false;

   _notify();
  }
 }

 // ====================================================
 // RELOAD LOCAL PRODUCTS
 // ====================================================

 Future<void> reloadLocal() async {
  if (!_checkSession()) return;

  try {
   await _repository.initialize();

   await _repository.reloadLocal();
  } catch (error) {
   _error = _formatError(
    error,
    'Unable to load local products.',
   );

   _notify();
  }
 }

 // ====================================================
 // PRODUCT VALIDATION
 // ====================================================

 bool _validateProduct(
     String itemNo,
     String name,
     double price,
     ) {
  if (itemNo.trim().isEmpty) {
   _error = 'Item No is required.';

   _notify();

   return false;
  }

  if (name.trim().isEmpty) {
   _error = 'Item name is required.';

   _notify();

   return false;
  }

  if (!price.isFinite || price <= 0) {
   _error = 'MRP must be greater than zero.';

   _notify();

   return false;
  }

  return true;
 }

 // ====================================================
 // CLEAR ERRORS
 // ====================================================

 void clearError() {
  _error = null;
  _refreshWarning = null;

  _repository.clearError();

  _notify();
 }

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

 // ====================================================
 // NOTIFY LISTENERS
 // ====================================================

 void _forward() {
  _notify();
 }

 void _notify() {
  if (!_disposed) {
   notifyListeners();
  }
 }

 @override
 void dispose() {
  _disposed = true;

  _repository.removeListener(_forward);
  _mode.removeListener(_forward);
  _sync.removeListener(_forward);

  super.dispose();
 }
}
