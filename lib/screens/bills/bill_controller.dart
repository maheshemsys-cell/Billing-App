import 'dart:async';
import 'bill_api_contract.dart';
import 'bill_master_repository.dart';
import 'package:flutter/foundation.dart';

import '../../models/pos_bill.dart';
import 'bill_repository.dart';
import '../../core/database/app_database.dart';
import '../../core/network/api_exception.dart';
import '../../core/services/app_mode_service.dart';
import '../../core/sync/sync_service.dart';

class BillController extends ChangeNotifier {
 BillController() {
  _repository.addListener(_forward);
  _mode.addListener(_modeChanged);
  BillMasterRepository.instance.addListener(_forward);
  _lastSeenSync=_sync.lastSyncAt;
  _sync.addListener(_syncChanged);
 }

 final BillRepository _repository =
     BillRepository.instance;

 final AppModeService _mode =
     AppModeService.instance;

 final SyncService _sync =
     SyncService.instance;

 bool _disposed = false;

 bool _isInitializing = false;
 bool _isSaving = false;
 bool _isRefreshing = false;

 String? _error;

 DateTime? _fromDate = BillApiContract.today();
 DateTime? _toDate = BillApiContract.today();
 int paymentModeId=0;
 List<POSBill>? _serverBills;
 int _requestVersion=0;
 bool? _lastOnline;
 DateTime? _lastSeenSync;
 bool _syncRefreshPending = false;
 void _flushSyncRefresh() {
  if (!_syncRefreshPending || _disposed || _isRefreshing || _isInitializing ||
      !isOnline || isSessionLocked) return;
  _syncRefreshPending = false;
  unawaited(refresh(refreshMaster: false));
 }
 void _syncChanged() {
  if (_disposed) return;
  if (!_sync.isRunning && _lastSeenSync!=_sync.lastSyncAt && isOnline && !isSessionLocked) {
   _lastSeenSync=_sync.lastSyncAt;
   _syncRefreshPending = true;
   _flushSyncRefresh();
  }
  _forward();
 }
 bool get showingServerBills => isOnline && _serverBills != null && _error == null;
 void _modeChanged() {
  if (_disposed) return;
  if (_mode.isSwitching) { _forward(); return; }
  if (_lastOnline != isOnline) {
   _lastOnline=isOnline; _serverBills=null;
   unawaited(refresh());
  }
  _forward();
 }
 Future<void> setApiFilters({required int payment}) async {
  paymentModeId=payment;
  await refresh();
 }

 // BILL GETTERS

 List<POSBill> get bills => _repository.all;

 int get count => bills.length;

 bool get isEmpty => bills.isEmpty;

 bool get isInitialized =>
     _repository.isInitialized;

 // SALES GETTERS

 double get sales => _repository.sales;

 double get paidSales => _repository.paidSales;

 double get unsettledSales =>
     _repository.unsettledSales;

 int get totalQuantity => bills.fold<int>(
  0,
      (sum, bill) => sum + bill.totalQty,
 );

 // LOADING STATES

 bool get isLoading =>
     _isInitializing || _repository.isLoading;

 bool get isSaving =>
     _isSaving || _repository.isSaving;

 bool get isRefreshing =>
     _isRefreshing || _repository.isRefreshing;

 bool get isBusy => isLoading || isSaving;

 // LOCATION SESSION

 bool get isSessionLocked =>
     _disposed ||
         !AppDatabase.hasActiveLocation ||
         AppDatabase.isSwitchingLocation ||
         _mode.isSwitching ||
         _sync.isDrainingForLogout;

 bool _checkSession() {
  if (!isSessionLocked) return true;

  _error = 'Location session is currently unavailable.';

  _notify();

  return false;
 }

 // APPLICATION MODE

 bool get isOnline => _mode.isOnline;

 bool get isOffline => _mode.isOffline;

 // ERROR STATE

 String? get error =>
     _error ?? _repository.lastError;

 bool get hasError => error != null;

 // DATE FILTER GETTERS

 DateTime? get fromDate => _fromDate;

 DateTime? get toDate => _toDate;

 bool get hasDateFilter =>
     _fromDate != null && _toDate != null;

 List<POSBill> get filteredBills {
  if (isSessionLocked) return const <POSBill>[];

  final localBills = hasDateFilter
      ? _repository.getByDateRange(from: _fromDate!, to: _toDate!)
      : bills;
  final master = BillMasterRepository.instance;
  bool matchesPayment(POSBill bill) => paymentModeId == 0 ||
      (bill.paymentModeId ?? master.paymentId(bill.payment)) == paymentModeId;

  final result = <POSBill>[];
  final seenServerIds = <int>{};
  final seenUuids = <String>{};
  void addUnique(POSBill bill) {
   if (!matchesPayment(bill)) return;
   final serverId = bill.serverId;
   final uuid = bill.uuid;
   if ((serverId != null && serverId > 0 && seenServerIds.contains(serverId)) ||
       (uuid.isNotEmpty && seenUuids.contains(uuid))) return;
   if (serverId != null && serverId > 0) seenServerIds.add(serverId);
   if (uuid.isNotEmpty) seenUuids.add(uuid);
   result.add(bill);
  }

  if (showingServerBills) {
   // Keep server records authoritative; match only stable identities.
   for (final bill in _serverBills!) {
    addUnique(bill);
   }
   // Show unsynced local bills even when the API returns an empty list.
   // Also keep bills created on this device visible after acknowledgement
   // until the next GetBill refresh contains their server ID.
   for (final bill in localBills) {
    final createdLocally = bill.uuid.isNotEmpty &&
        !bill.uuid.startsWith('remote-bill-');
    if (!bill.isSynced || !bill.hasServerBillId || createdLocally) {
     addUnique(bill);
    }
   }
  } else {
   // Offline, initial loading or API error: show the local/cache list.
   for (final bill in localBills) {
    addUnique(bill);
   }
  }

  result.sort((a, b) {
   final byDate = b.displayOutTime.compareTo(a.displayOutTime);
   if (byDate != 0) return byDate;
   final byNumber = b.number.compareTo(a.number);
   if (byNumber != 0) return byNumber;
   return a.uuid.compareTo(b.uuid);
  });
  return result;
 }

 int get filteredCount =>
     filteredBills.length;

 double get filteredSales =>
     filteredBills.fold<double>(
      0,
          (sum, bill) => sum + bill.total,
     );

 // SYNC STATUS GETTERS

 int get pendingCount =>
     bills.where((bill) => bill.isPending).length;

 int get syncingCount =>
     bills.where((bill) => bill.isSyncing).length;

 int get failedCount =>
     bills.where((bill) => bill.isFailed).length;

 int get syncedCount =>
     bills.where((bill) => bill.isSynced).length;

 // INITIALIZE

 Future<void> initialize({
  bool refreshOnline = false,
 }) async {
  if (_isInitializing || isSessionLocked) {
   return;
  }

  _isInitializing = true;
  _error = null;

  _notify();

  try {
   await _repository.initialize();
   _lastOnline=isOnline;
   await BillMasterRepository.instance.load(refresh:isOnline);
   if (refreshOnline && isOnline && !isSessionLocked) {
    final version=++_requestVersion;
    final result=await _repository.fetchServerBills(from:_fromDate,to:_toDate,paymentModeId:paymentModeId);
    if(!_disposed && version==_requestVersion && isOnline) _serverBills=result;
   }
  } catch (error) {
   _error = _formatError(
    error,
    'Unable to load bills.',
   );
  } finally {
   _isInitializing = false;

   _notify();
   _flushSyncRefresh();
  }
 }

 // GET NEXT INVOICE NUMBER

 Future<int> getNextInvoiceNumber() async {
  if (isSessionLocked) {
   throw StateError(
    'Location session is currently unavailable.',
   );
  }

  return _repository.getNextInvoiceNumber();
 }

 // SAVE BILL

 Future<POSBill?> add(
     POSBill bill, {
      int? tableId,
     }) async {
  // Prevent repeated Alt+B or button clicks.

  if (isBusy || !_checkSession()) {
   return null;
  }

  _isSaving = true;
  _error = null;

  _notify();

  try {
   // Local-first billing.
   // Repository handles background sync.

   return await _repository.add(
    bill,
    tableId: tableId,
   );
  } catch (error) {
   _error = _formatError(
    error,
    'Unable to save bill.',
   );

   return null;
  } finally {
   _isSaving = false;

   _notify();
  }
 }

 // GET BILL DETAILS

 Future<POSBill?> getById(int id) async {
  if (!_checkSession()) return null;

  try {
   return await _repository.getById(id);
  } catch (error) {
   _error = _formatError(
    error,
    'Unable to load bill details.',
   );

   _notify();

   return null;
  }
 }

 // GET BILL BY UUID

 POSBill? getByUuid(String uuid) {
  if (uuid.trim().isEmpty) return null;

  for (final bill in bills) {
   if (bill.uuid == uuid) {
    return bill;
   }
  }

  return null;
 }

 // SEARCH BILLS

 List<POSBill> search(String query) {
  final value = query.trim().toLowerCase();

  if (value.isEmpty) {
   return filteredBills;
  }

  return filteredBills.where((bill) {
   return bill.invoiceLabel.toLowerCase().contains(value) ||
       bill.number.toString().contains(value) ||
       bill.customer
           .toLowerCase()
           .contains(value) ||
       bill.table
           .toLowerCase()
           .contains(value) ||
       bill.payment
           .toLowerCase()
           .contains(value);
  }).toList();
 }

 // SET DATE FILTER

 void setDateRange({
  required DateTime from,
  required DateTime to,
 }) {
  final localFrom = from.toLocal();
  final localTo = to.toLocal();

  final start = DateTime(
   localFrom.year,
   localFrom.month,
   localFrom.day,
  );

  final end = DateTime(
   localTo.year,
   localTo.month,
   localTo.day,
  );

  if (end.isBefore(start)) {
   _error = 'Invalid date range.';

   _notify();

   return;
  }

  _fromDate = start;
  _toDate = end;
  _serverBills = null;

  _error = null;

  _notify();
 }

 // TODAY'S DATE FILTER

 void filterToday() {
  final now = DateTime.now();

  final today = DateTime(
   now.year,
   now.month,
   now.day,
  );

  setDateRange(
   from: today,
   to: today,
  );
 }

 // CLEAR DATE FILTER

 void clearDateRange() {
  _fromDate = BillApiContract.today();
  _toDate = _fromDate;
  _serverBills = null;
  _error = null;

  _notify();
 }

 // PAYMENT FILTER

 List<POSBill> getByPayment(String payment) {
  final value = payment.trim().toLowerCase();

  return filteredBills.where((bill) {
   return bill.payment
       .trim()
       .toLowerCase() ==
       value;
  }).toList();
 }

 // PAYMENT TOTAL

 double getPaymentTotal(String payment) {
  return getByPayment(payment).fold<double>(
   0,
       (sum, bill) => sum + bill.total,
  );
 }

 // REFRESH BILLS

 Future<bool> refresh({bool refreshMaster=true}) async {
  if (!_checkSession()) return false;
  final version=++_requestVersion;
  _isRefreshing=true; _error=null; _serverBills=null; _notify();
  try {
   await _repository.initialize();
   if (!_checkSession() || version!=_requestVersion) return false;
   await BillMasterRepository.instance.load(refresh:isOnline && refreshMaster);
   if (!_checkSession() || version!=_requestVersion) return false;
   if (isOnline) {
    final rows=await _repository.fetchServerBills(from:_fromDate,to:_toDate,paymentModeId:paymentModeId);
    if(version!=_requestVersion || _disposed || !isOnline) return false;
    _serverBills=rows;
   } else { await _repository.reloadLocal(); }
   return true;
  } catch(error) {
   if(version==_requestVersion) _error=_formatError(error,'Unable to refresh bills. Showing local data.');
   return false;
  } finally { if(version==_requestVersion) { _isRefreshing=false; _notify(); _flushSyncRefresh(); } }
 }

 // RELOAD LOCAL BILLS

 Future<void> reloadLocal() async {
  if (!_checkSession()) return;

  try {
   await _repository.initialize();

   await _repository.reloadLocal();
  } catch (error) {
   _error = _formatError(
    error,
    'Unable to reload bills.',
   );

   _notify();
  }
 }

 // TRIGGER BACKGROUND SYNC

 void triggerSync() {
  if (isOffline || isSessionLocked) {
   return;
  }

  _sync.triggerSync();
 }

 // CLEAR ERROR

 void clearError() {
  _error = null;

  _repository.clearError();

  _notify();
 }

 // ERROR FORMAT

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

  if (error is ArgumentError) {
   return error.message?.toString() ??
       fallback;
  }

  if (error is StateError) {
   return error.message;
  }

  if (kDebugMode) {
   debugPrint(
    '[BILL CONTROLLER] $error',
   );
  }

  return fallback;
 }

 // LISTENERS

 void _forward() {
  _notify();
 }

 void _notify() {
  if (!_disposed) {
   notifyListeners();
  }
 }

 // DISPOSE

 @override
 void dispose() {
  _disposed = true;

  _repository.removeListener(_forward);
  _mode.removeListener(_modeChanged);
  BillMasterRepository.instance.removeListener(_forward);
  _sync.removeListener(_syncChanged);

  super.dispose();
 }
}