import 'bill_api_contract.dart';
import 'bill_master_repository.dart';
import '../../core/services/auth_service.dart';
import '../../core/services/print_queue_service.dart';
import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../core/database/app_database.dart';
import '../../core/network/api_client.dart';
import '../../core/network/api_config.dart';
import '../../core/network/api_endpoints.dart';
import '../../core/services/app_mode_service.dart';
import '../../core/sync/sync_service.dart';
import '../../core/sync/sync_status.dart';
import '../../models/pos_bill.dart';

class BillRepository extends ChangeNotifier {
 BillRepository._();

 static final BillRepository instance =
 BillRepository._();

 AppDatabase get _db =>
     AppDatabase.businessDatabase;

 AppDatabase? _boundDatabase;

 final ApiClient _api = ApiClient.instance;

 final AppModeService _mode =
     AppModeService.instance;

 final SyncService _sync =
     SyncService.instance;

 final Uuid _uuid = const Uuid();

 final List<POSBill> _bills = [];

 StreamSubscription<List<POSBill>>? _subscription;

 Future<void>? _initializationFuture;
 final Set<Future<List<POSBill>>> _fetches = {};

 Completer<void>? _saveIdle;

 bool _initialized = false;
 bool _isLoading = false;
 bool _isSaving = false;
 bool _isRefreshing = false;
 bool _resetting = false;

 String? _lastError;

 static const String _invoiceKey =
     'next_invoice_number';

 // ====================================================
 // GETTERS
 // ====================================================

 bool get isInitialized =>
     _initialized &&
         AppDatabase.hasActiveLocation &&
         !AppDatabase.isSwitchingLocation &&
         identical(_boundDatabase, _db);

 List<POSBill> get all => isInitialized
     ? List.unmodifiable(_bills)
     : const <POSBill>[];

 bool get isLoading => _isLoading;

 bool get isSaving => _isSaving;

 bool get isRefreshing => _isRefreshing;

 String? get lastError => _lastError;

 int get count => all.length;

 double get sales => all.fold<double>(
  0,
      (sum, bill) => sum + bill.total,
 );

 double get paidSales => all
     .where((bill) => bill.isPaid)
     .fold<double>(
  0,
      (sum, bill) => sum + bill.total,
 );

 double get unsettledSales => all
     .where((bill) => bill.isUnsettled)
     .fold<double>(
  0,
      (sum, bill) => sum + bill.total,
 );

 // ====================================================
 // INITIALIZE
 // ====================================================

 Future<void> initialize() {
  if (_resetting) {
   return Future.error(
    StateError('Location session is closing.'),
   );
  }

  if (!AppDatabase.hasActiveLocation) {
   return Future<void>.value();
  }

  if (isInitialized) {
   return Future<void>.value();
  }

  return _initializationFuture ??=
      _initializeInternal();
 }

 Future<void> _initializeInternal() async {
  _isLoading = true;
  _initialized = false;

  notifyListeners();

  try {
   final database = _db;

   await _subscription?.cancel();

   _subscription = null;

   _bills.clear();

   _boundDatabase = database;

   await database.initialize();

   final rows = await _billQuery(database).get();

   _ensureLocation(database);

   _initialized = true;

   _applyBills(
    _mapRows(database, rows),
   );

   _subscription = _billQuery(database)
       .watch()
       .map(
        (rows) => _mapRows(database, rows),
   )
       .listen(
        (bills) {
     if (_isCurrentDatabase(database)) {
      _applyBills(bills);
     }
    },
    onError: (Object error) {
     if (_isCurrentDatabase(database)) {
      _lastError = 'Unable to load bills.';
      notifyListeners();
     }
    },
   );

   _lastError = null;
  } catch (error) {
   _initialized = false;

   _bills.clear();

   _lastError = 'Bill initialization failed.';

   rethrow;
  } finally {
   _isLoading = false;

   _initializationFuture = null;

   notifyListeners();
  }
 }

 bool _isCurrentDatabase(AppDatabase database) {
  return AppDatabase.hasActiveLocation &&
      !AppDatabase.isSwitchingLocation &&
      identical(database, _db);
 }

 void _ensureLocation(AppDatabase database) {
  if (!_isCurrentDatabase(database)) {
   throw StateError(
    'Active location has changed.',
   );
  }
 }

 // ====================================================
 // LOCAL BILL QUERY
 // ====================================================

 JoinedSelectStatement<HasResultSet, dynamic>
 _billQuery(
     AppDatabase database, {
      DateTime? from,
      DateTime? to,
     }) {
  final query = database
      .select(database.bills)
      .join([
   leftOuterJoin(database.appSettings, database.appSettings.key.equalsExp(const CustomExpression<String>("'bill_api_meta_' || bills.uuid"))),
   leftOuterJoin(
    database.billItems,
    database.billItems.billId.equalsExp(
     database.bills.id,
    ),
   ),
  ]);

  if (from != null) {
   query.where(
    database.bills.billDate
        .isBiggerOrEqualValue(from),
   );
  }

  if (to != null) {
   query.where(
    database.bills.billDate
        .isSmallerThanValue(to),
   );
  }

  query.orderBy([
   OrderingTerm.desc(
    database.bills.billDate,
   ),
   OrderingTerm.desc(
    database.bills.id,
   ),
   OrderingTerm.asc(
    database.billItems.id,
   ),
  ]);

  return query;
 }

 // ====================================================
 // CONVERT DATABASE ROWS
 // ====================================================

 List<POSBill> _mapRows(
     AppDatabase database,
     List<TypedResult> rows,
     ) {
  final billMap = <int, Bill>{};

  final itemMap = <int, List<BillItem>>{};
  final metaMap = <int, Map<String,dynamic>>{};

  for (final row in rows) {
   final bill = row.readTable(database.bills);

   final item = row.readTableOrNull(
    database.billItems,
   );

   billMap[bill.id] = bill;
   final metadata = row.readTableOrNull(database.appSettings);
   if (metadata != null && !metaMap.containsKey(bill.id)) {
    try { final m=jsonDecode(metadata.value); if(m is Map<String,dynamic>) metaMap[bill.id]=m; } catch (_) {}
   }

   itemMap.putIfAbsent(
    bill.id,
        () => <BillItem>[],
   );

   if (item != null) {
    itemMap[bill.id]!.add(item);
   }
  }

  return billMap.values.map((bill) {
   return POSBill.fromDatabase(
    bill,
    itemMap[bill.id] ?? [],
    metadata: metaMap[bill.id],
   );
  }).toList();
 }

 // ====================================================
 // LIVE BILL STREAM
 // ====================================================

 Stream<List<POSBill>> watchBills({
  DateTime? from,
  DateTime? to,
 }) {
  if (!AppDatabase.hasActiveLocation) {
   return Stream.value(<POSBill>[]);
  }

  final database = _db;

  return _billQuery(
   database,
   from: from,
   to: to,
  ).watch().map(
       (rows) => _isCurrentDatabase(database)
       ? _mapRows(database, rows)
       : <POSBill>[],
  );
 }

 // Watch just this bill, including its acknowledgement and metadata. The
 // local UUID prevents a reused numeric row ID from showing another bill.
 Stream<POSBill?> watchBill(int id, String uuid) {
  if (!AppDatabase.hasActiveLocation) return Stream<POSBill?>.value(null);
  final database = _db;
  final query = _billQuery(database);
  query.where(database.bills.id.equals(id) & database.bills.uuid.equals(uuid));
  return query.watch().map((rows) {
   if (!_isCurrentDatabase(database) || rows.isEmpty) return null;
   return _mapRows(database, rows).single;
  }).distinct((previous, next) => previous?.id == next?.id &&
      previous?.uuid == next?.uuid && previous?.serverId == next?.serverId &&
      previous?.syncStatus == next?.syncStatus &&
      previous?.serverCreateDate == next?.serverCreateDate &&
      listEquals(previous?.lines.map((l) => l.itemVariant).toList(),
          next?.lines.map((l) => l.itemVariant).toList()));
 }

 // ====================================================
 // RELOAD LOCAL BILLS
 // ====================================================

 Future<void> reloadLocal() async {
  if (!AppDatabase.hasActiveLocation) {
   return;
  }

  final database = _db;

  final rows = await _billQuery(database).get();

  if (_isCurrentDatabase(database)) {
   _applyBills(
    _mapRows(database, rows),
   );
  }
 }

 void _applyBills(List<POSBill> bills) {
  _bills
   ..clear()
   ..addAll(bills);

  _lastError = null;

  notifyListeners();
 }

 // ====================================================
 // LOCATION-WISE INVOICE NUMBER
 // ====================================================

 Future<int> getNextInvoiceNumber() async {
  final database = _db;

  await database.initialize();

  return _readInvoiceNumber(database);
 }

 Future<int> _readInvoiceNumber(
     AppDatabase database,
     ) async {
  final value = await database.getSetting(
   _invoiceKey,
  );

  // Include old KOT numbers and imported bills in the high-water mark.
  var next = int.tryParse(value ?? '') ?? 1042;
  final legacy = int.tryParse(await database.getSetting('next_kot_number') ?? '') ?? 1;
  if (next < legacy) next = legacy;
  if (next < 1042) next = 1042;
  final maxBill = (await database.customSelect('SELECT MAX(number) AS n FROM bills').getSingle()).data['n'] as int?;
  final maxKot = (await database.customSelect('SELECT MAX(kot_number) AS n FROM kot_orders').getSingle()).data['n'] as int?;
  for (final n in [maxBill, maxKot]) {
    if (n != null && n >= next) next = n + 1;
  }
  return next;
 }

 /// Reserve inside the same transaction that writes the KOT and its print job.
 Future<int> reserveInvoiceNumber(AppDatabase database) async {
  if (!AppDatabase.hasActiveLocation || !identical(database, _db)) {
   throw StateError('Location changed before reserving invoice.');
  }
  return database.transaction(() async {
   final number = await _readInvoiceNumber(database);
   await database.saveSetting(_invoiceKey, '${number + 1}');
   return number;
  });
 }

 Future<int?> _reservedForTable(AppDatabase database, int? tableId) async {
  if (tableId == null) return null;
  final kot = await (database.select(database.kotOrders)
   ..where((t) => t.tableId.equals(tableId))).getSingleOrNull();
  if (kot == null) return null;
  final raw = await database.getSetting('kot_meta_${kot.uuid}');
  if (raw == null) return null;
  final meta = jsonDecode(raw);
  return meta is Map && meta['invoiceReserved'] == true ? kot.kotNumber : null;
 }

 // ====================================================
 // SAVE BILL LOCALLY
 // ====================================================

 Future<POSBill> add(
     POSBill bill, {
      int? tableId,
     }) async {
  if (_resetting ||
      _sync.isDrainingForLogout) {
   throw StateError(
    'Logout synchronization is in progress.',
   );
  }

  await initialize();

  if (!isInitialized ||
      _resetting ||
      _sync.isDrainingForLogout ||
      _mode.isSwitching) {
   throw StateError(
    'Billing is currently unavailable.',
   );
  }

  if (_isSaving) {
   throw StateError(
    'Another bill is being saved.',
   );
  }

  _validateBill(bill);
  if (bill.isMixedPayment && !bill.hasValidPaymentSplit) {
   throw ArgumentError('Cash and online amounts must match the bill total.');
  }

  final database = _db;
  await BillMasterRepository.instance.load();
  final employee = await AuthService.getEmployeeId();
  _ensureLocation(database);
  if (employee == null || employee <= 0) throw StateError('Employee ID missing. Sign in online first.');
  final paymentId = bill.paymentModeId ?? BillMasterRepository.instance.paymentId(bill.payment);
  if (paymentId == null || BillMasterRepository.instance.payments[paymentId] != bill.payment) {
   throw StateError('Select a valid payment mode from the payment master.');
  }
  bill = bill.copyWith(date: bill.outTime ?? bill.date, outTime: bill.outTime ?? bill.date, paymentModeId: paymentId, userById: employee, locationId:database.locationId, paymentStatus:'unknown');
  final apiBody = BillApiContract.saveBody(bill, database.locationId!, employee);
  if (_isSaving || _resetting || _sync.isDrainingForLogout || _mode.isSwitching) throw StateError('Billing is currently unavailable.');

  _isSaving = true;

  _saveIdle = Completer<void>();

  _lastError = null;

  notifyListeners();

  try {
   final billUuid = bill.uuid.isNotEmpty
       ? bill.uuid
       : _uuid.v4();

   late POSBill savedBill;

   await database.transaction(() async {
    // Prevent duplicate local bills.

    final existing = await (
        database.select(database.bills)
         ..where(
              (table) =>
              table.uuid.equals(billUuid),
         )
    ).getSingleOrNull();

    if (existing != null) {
     final items = await (
         database.select(database.billItems)
          ..where(
               (table) =>
               table.billId.equals(existing.id),
          )
          ..orderBy([
               (table) =>
               OrderingTerm.asc(table.id),
          ])
     ).get();

     savedBill = POSBill.fromDatabase(
      existing,
      items,
      metadata: await _metadata(database, existing.uuid),
     );

     return;
    }

    final reserved = await _reservedForTable(database, tableId);
    final nextInvoice = await _readInvoiceNumber(database);
    final invoiceNumber = reserved ?? nextInvoice;
    final collision = await (database.select(database.bills)
      ..where((t) => t.number.equals(invoiceNumber))).get();
    if (collision.isNotEmpty) {
     throw StateError('Reserved invoice already exists. Reconcile before billing.');
    }

    final now = DateTime.now();

    final customer = bill.customer.trim();

    final localId = await database
        .into(database.bills)
        .insert(
     BillsCompanion.insert(
      uuid: billUuid,
      number: invoiceNumber,
      billTableName: bill.table,
      customer: Value(customer),
      payment: Value(bill.payment),
      cashAmount: Value(bill.cashAmount),
      onlineAmount: Value(bill.onlineAmount),
      inTime: Value(bill.inTime),
      outTime: Value(bill.outTime),
      paymentStatus: Value(
       bill.effectivePaymentStatus,
      ),
      billDate: bill.date,
      subtotal: bill.subtotal,
      tax: Value(bill.tax),

      total: bill.total,
      taxRate: Value(bill.taxRate),
      syncStatus: Value(
       SyncStatus.pending.value,
      ),
      createdAt: Value(now),
     ),
    );

    // Preserve original product name,
    // price and quantity.

    await database.batch((batch) {
     batch.insertAll(
      database.billItems,
      bill.lines.map((line) {
       return BillItemsCompanion.insert(
        billId: localId,
        productId: line.product.id,
        productName: line.product.name,
        price: line.product.price,
        quantity: line.qty,
        total: line.total,
       );
      }).toList(),
     );
    });

    savedBill = bill.copyWith(
     id: localId,
     uuid: billUuid,
     number: invoiceNumber,
     customer: customer,
     paymentStatus:
     bill.effectivePaymentStatus,
     syncStatus: SyncStatus.pending.value,
     createdAt: now,
    );

    await PrintQueueService.instance.enqueueBill(database, savedBill);

    // Snapshot actual server item IDs, payment ID and original employee at billing time.
    // Do not remap IDs or use the next logged-in employee when synchronizing.
    final apiItems = <Map<String,dynamic>>[];
    for (final line in savedBill.lines) {
     final product = await (database.select(database.products)..where((t)=>t.id.equals(line.product.id))).getSingleOrNull();
     if (product == null || (line.product.uuid.isNotEmpty && line.product.uuid != product.uuid) ||
         product.serverId == null || product.serverId! <= 0 || (product.itemNo ?? '').trim().isEmpty) {
      throw StateError('Product has no valid server ItemId/ItemNo. Refresh product master.');
     }
     apiItems.add({'itemId':product.serverId,'itemNo':product.itemNo,'name':line.product.name,'itemVariant':line.itemVariant,'mrp':line.price,'quantity':line.qty});
    }
    apiBody['items'] = apiItems;
    await database.saveSetting('bill_api_meta_$billUuid',jsonEncode(apiBody));
    await _sync.enqueue(entityType: SyncEntity.bill, entityUuid: billUuid,
      operation: SyncOperation.create, operationId: billUuid, payload: apiBody);

    // Persist next location invoice number.

    await database.saveSetting(
     _invoiceKey,
     (invoiceNumber >= nextInvoice ? invoiceNumber + 1 : nextInvoice).toString(),
    );

    // Clear KOT only after bill save succeeds.

    if (tableId != null) {
     final kot = await (
         database.select(database.kotOrders)
          ..where(
               (table) =>
               table.tableId.equals(tableId),
          )
     ).getSingleOrNull();

     if (kot != null) {
      await PrintQueueService.instance.holdClosedKitchenOrder(database, kot.kotNumber);
      await (
          database.delete(database.kotItems)
           ..where(
                (table) =>
                table.kotId.equals(kot.id),
           )
      ).go();

      await (
          database.delete(database.kotOrders)
           ..where(
                (table) =>
                table.id.equals(kot.id),
           )
      ).go();

      // Remove old KOT metadata.

      await (
          database.delete(database.appSettings)
           ..where(
                (table) => table.key.equals(
             'kot_meta_${kot.uuid}',
            ),
           )
      ).go();
     }
    }
   });

   // Local bill, all items, print snapshot and sync queue are committed.
   // Never wait for older queued bills or the network in the billing UI.
   _sync.triggerSync();
   return savedBill;
  } catch (error) {
   _lastError = 'Unable to save bill locally.';

   rethrow;
  } finally {
   _isSaving = false;

   _saveIdle?.complete();

   _saveIdle = null;

   notifyListeners();
  }
 }

 // ====================================================
 // GET BILL BY LOCAL ID
 // ====================================================

 Future<POSBill?> getById(int id) async {
  if (!AppDatabase.hasActiveLocation) {
   return null;
  }

  final database = _db;

  final bill = await (
      database.select(database.bills)
       ..where(
            (table) => table.id.equals(id),
       )
  ).getSingleOrNull();

  if (bill == null) return null;

  final items = await (
      database.select(database.billItems)
       ..where(
            (table) => table.billId.equals(id),
       )
       ..orderBy([
            (table) =>
            OrderingTerm.asc(table.id),
       ])
  ).get();

  if (!_isCurrentDatabase(database)) {
   return null;
  }

  return POSBill.fromDatabase(
   bill,
   items,
   metadata: await _metadata(database, bill.uuid),
  );
 }

 Future<Map<String,dynamic>?> _metadata(AppDatabase database,String uuid) async {
  final raw=await database.getSetting('bill_api_meta_$uuid');
  if(raw==null) return null;
  try { final m=jsonDecode(raw); return m is Map<String,dynamic> ? m : null; } catch (_) { return null; }
 }

 // ====================================================
 // DATE-WISE BILL FILTER
 // ====================================================

 List<POSBill> getByDateRange({
  required DateTime from,
  required DateTime to,
 }) {
  final start = DateTime(
   from.year,
   from.month,
   from.day,
  );

  final end = DateTime(
   to.year,
   to.month,
   to.day + 1,
  );

  return all.where((bill) {
   final date = bill.displayOutTime.toLocal();

   return !date.isBefore(start) &&
       date.isBefore(end);
  }).toList();
 }

 // ====================================================
 // FETCH BILLS FROM SERVER
 // ====================================================

 Future<void> refreshFromServer({DateTime? from, DateTime? to}) async {
  if (!ApiConfig.billingApiReady || _resetting || _sync.isDrainingForLogout || !_mode.isOnline || !_api.isNetworkEnabled) return;
  await fetchServerBills(from:from,to:to);
 }

 // Independent filtered requests: dashboard and history must not share an
 // in-flight Future for different filters. Transactions serialize local writes.
 Future<List<POSBill>> fetchServerBills({DateTime? from, DateTime? to,
    int paymentModeId=0}) async {
  final task=_fetchServerBills(from:from,to:to,paymentModeId:paymentModeId);
  _fetches.add(task);
  _isRefreshing=true; notifyListeners();
  try { return await task; } finally { _fetches.remove(task); _isRefreshing=_fetches.isNotEmpty; notifyListeners(); }
 }
 Future<List<POSBill>> _fetchServerBills({DateTime? from, DateTime? to,
    int paymentModeId=0}) async {
  if (_resetting || _sync.isDrainingForLogout || !_mode.isOnline || !_api.isNetworkEnabled) throw StateError('Online billing is unavailable.');
  await initialize();
  final database=_db;
  _ensureLocation(database);
  final location=database.locationId!;
  final response=await _api.post(ApiEndpoints.bills,headers:ApiConfig.itemHeaders,isBackground:true,
    body:BillApiContract.listBody(location,from,to,paymentModeId:paymentModeId));
  _ensureLocation(database);
  if (!_mode.isOnline || _resetting || AuthService.isLoggingOut) throw StateError('Online session changed.');
  final records=BillApiContract.records(response);
  final byId=<int,POSBill>{};
  for(final row in records) {
   final bill=BillApiContract.parse(row,location);
   if(paymentModeId>0 && bill.paymentModeId!=paymentModeId) throw const FormatException('Server returned a different payment mode.');
   if(byId.containsKey(bill.serverId)) throw const FormatException('Duplicate server bill ID.');
   byId[bill.serverId!]=bill;
  }
  final result=<POSBill>[];
  await database.transaction(() async {
   _ensureLocation(database);
   for(final bill in byId.values) {
    await _mergeServerBill(database,bill);
    final local=await (database.select(database.bills)..where((t)=>t.serverId.equals(bill.serverId!))).getSingleOrNull();
    result.add(bill.copyWith(id:local?.id,uuid:local?.uuid,number:local?.number));
   }
  });
  _ensureLocation(database);
  result.sort((a,b)=>b.date.compareTo(a.date));
  return List.unmodifiable(result);
 }

 // ====================================================
 // DOWNLOAD TODAY'S SERVER BILLS
 // ====================================================

 Future<void> refreshTodayFromServer() async {
  final today = BillApiContract.today();

  await refreshFromServer(
   from: today,
   to: today,
  );
 }

 // ====================================================
 // MERGE SERVER BILL WITHOUT DUPLICATES
 // ====================================================

 Future<void> _mergeServerBill(
     AppDatabase database,
     POSBill bill,
     ) async {
  if (bill.serverId == null ||
      bill.serverId! <= 0) {
   throw const FormatException(
    'Invalid server bill ID.',
   );
  }

  final existing = await (
      database.select(database.bills)
       ..where(
            (table) => bill.uuid.isNotEmpty
            ? table.serverId.equals(
         bill.serverId!,
        ) |
        table.uuid.equals(bill.uuid)
            : table.serverId.equals(
         bill.serverId!,
        ),
       )
  ).getSingleOrNull();

  // Preserve locally saved immutable bills.
  // Pending records are acknowledged by SyncService.

  if (existing != null) {
   // Upgrade old downloaded snapshots to item-level variants without
   // overwriting locally created bills or their original sale data.
   if (existing.uuid.startsWith('remote-bill-') &&
       existing.syncStatus == SyncStatus.synced.value) {
    await _refreshCachedServerVariants(database, existing, bill);
   }
   return;
  }

  _validateBill(bill);
  // isBillId is a server primary key, not our locally reserved invoice number.
  // Downloaded bills use a new local number only when the server ID would collide.
  final occupied = await (database.select(database.bills)..where((t)=>t.number.equals(bill.number))).get();
  final kots = await (database.select(database.kotOrders)..where((t)=>t.kotNumber.equals(bill.number))).get();
  if (occupied.isNotEmpty || kots.isNotEmpty) bill = bill.copyWith(number:await _readInvoiceNumber(database));

  final localId = await database
      .into(database.bills)
      .insert(
   BillsCompanion.insert(
    uuid: bill.uuid.isNotEmpty
        ? bill.uuid
        : _uuid.v4(),
    serverId: Value(bill.serverId),
    number: bill.number,
    billTableName: bill.table,
    customer: Value(bill.customer),
    payment: Value(bill.payment),
      cashAmount: Value(bill.cashAmount),
      onlineAmount: Value(bill.onlineAmount),
      inTime: Value(bill.inTime),
      outTime: Value(bill.outTime),
    paymentStatus: Value(
     bill.effectivePaymentStatus,
    ),
    billDate: bill.date,
    subtotal: bill.subtotal,
    tax: Value(bill.tax),

    total: bill.total,
    taxRate: Value(bill.taxRate),
    syncStatus: Value(
     SyncStatus.synced.value,
    ),
    createdAt: Value(
     bill.createdAt ?? DateTime.now(),
    ),
   ),
  );

  for (final line in bill.lines) {
   Product? localProduct;

   final serverId = line.product.serverId;

   if (serverId != null) {
    localProduct = await (
        database.select(database.products)
         ..where(
              (table) =>
              table.serverId.equals(serverId),
         )
    ).getSingleOrNull();
   }

   if (localProduct == null &&
       line.product.uuid.isNotEmpty) {
    localProduct = await (
        database.select(database.products)
         ..where(
              (table) => table.uuid.equals(
           line.product.uuid,
          ),
         )
    ).getSingleOrNull();
   }

   // Preserve historical bill items even if
   // the product no longer exists in the master.

   await database.into(database.billItems).insert(
    BillItemsCompanion.insert(
     billId: localId,
     productId: localProduct?.id ?? 0,
     productName: line.product.name,
     price: line.product.price,
     quantity: line.qty,
     total: line.total,
    ),
   );
  }

  await database.saveSetting('bill_api_meta_${bill.uuid}',jsonEncode({
   'paymentModeId':bill.paymentModeId,'userById':bill.userById,
   'locationId':bill.locationId,'locationName':bill.locationName,'userName':bill.userName,'serverCreateDate':bill.serverCreateDate?.toIso8601String(),
   'items':[for(final line in bill.lines) {'itemId':line.product.serverId,'itemNo':line.product.itemNo,'itemVariant':line.itemVariant}]
  }));

  // Avoid reusing imported invoice numbers.

  final nextInvoice =
  await _readInvoiceNumber(database);

  if (bill.number >= nextInvoice) {
   await database.saveSetting(
    _invoiceKey,
    (bill.number + 1).toString(),
   );
  }
 }

 // Old downloaded records had only a bill-level variant. Match their
 // persisted line identities to the authoritative server items, never by
 // product ID alone (the same item can occur with different variants).
 Future<void> _refreshCachedServerVariants(
     AppDatabase database, Bill existing, POSBill remote) async {
  final key = 'bill_api_meta_${existing.uuid}';
  final meta = await _metadata(database, existing.uuid);
  if (meta == null) return;
  final remoteEntries = [for (final line in remote.lines)
    {'itemId': line.product.serverId, 'itemNo': line.product.itemNo,
      'itemVariant': line.itemVariant}];
  if (!meta.containsKey('itemVariant') &&
      jsonEncode(meta['items']) == jsonEncode(remoteEntries)) return;
  final rows = await (database.select(database.billItems)
    ..where((t) => t.billId.equals(existing.id))
    ..orderBy([(t) => OrderingTerm.asc(t.id)])).get();
  if (rows.length != remote.lines.length) return;
  final cached = POSBill.fromDatabase(existing, rows, metadata: meta);
  final remaining = remote.lines.toList();
  final entries = <Map<String, dynamic>>[];
  for (final local in cached.lines) {
   final index = remaining.indexWhere((line) =>
       local.product.serverId == line.product.serverId &&
       local.product.itemNo == line.product.itemNo &&
       local.productName == line.productName &&
       local.qty == line.qty &&
       (local.price * 100).round() == (line.price * 100).round());
   // If a historical snapshot cannot be matched safely, preserve it.
   if (index < 0) return;
   final line = remaining.removeAt(index);
   entries.add({'itemId': line.product.serverId,
     'itemNo': line.product.itemNo, 'itemVariant': line.itemVariant});
  }
  if (jsonEncode(meta['items']) == jsonEncode(entries) &&
      !meta.containsKey('itemVariant')) return;
  meta.remove('itemVariant');
  meta['items'] = entries;
  await database.saveSetting(key, jsonEncode(meta));
 }

 // ====================================================
 // EXTRACT SERVER BILL LIST
 // ====================================================

 List<Map<String, dynamic>> _extractBillList(
     dynamic response,
     ) {
  dynamic data = response;

  if (response is Map) {
   if (response.containsKey('APIStatus') &&
       response['APIStatus'].toString() != '0') {
    throw FormatException(
     response['Message']?.toString() ??
         'Unable to fetch bills.',
    );
   }

   data = response['Data'] ??
       response['data'] ??
       response['bills'];
  }

  if (data is Map) {
   data = data['bills'] ?? data['items'];
  }

  if (data is! List) {
   throw const FormatException(
    'Invalid bill response.',
   );
  }

  return data.map((item) {
   if (item is! Map) {
    throw const FormatException(
     'Invalid bill record.',
    );
   }

   return Map<String, dynamic>.from(item);
  }).toList();
 }

 // ====================================================
 // WAIT FOR ACTIVE OPERATIONS
 // ====================================================

 Future<void> waitUntilIdle() async {
  await BillMasterRepository.instance.waitUntilIdle();
  final initialization = _initializationFuture;

  final saving = _saveIdle?.future;

  if (initialization != null) {
   try {
    await initialization;
   } catch (_) {}
  }

  for (final task in _fetches.toList()) { try { await task; } catch (_) {} }

  if (saving != null) {
   await saving;
  }
 }

 // ====================================================
 // RESET LOCATION SESSION
 // ====================================================

 Future<void> resetLocationSession() async {
  _resetting = true;

  try {
   await waitUntilIdle();

   await _subscription?.cancel();

   _subscription = null;

   _boundDatabase = null;

   _bills.clear();

   _initialized = false;
   _isLoading = false;
   _isSaving = false;
   _isRefreshing = false;

   _lastError = null;
  } finally {
   _resetting = false;

   notifyListeners();
  }
 }

 // ====================================================
 // VALIDATE BILL
 // ====================================================

 void _validateBill(POSBill bill) {
  if (bill.lines.isEmpty) {
   throw ArgumentError(
    'Please add at least one item.',
   );
  }

  for (final line in bill.lines) {
   if (line.qty <= 0 ||
       !line.product.price.isFinite ||
       line.product.price < 0 ||
       !line.total.isFinite ||
       line.total < 0) {
    throw ArgumentError(
     'Invalid bill item.',
    );
   }
  }

  if (bill.isMixedPayment &&
      (bill.cashAmount != null || bill.onlineAmount != null) &&
      !bill.hasValidPaymentSplit) {
   throw ArgumentError('Invalid split payment amounts.');
  }
  if (bill.inTime != null && bill.outTime != null &&
      bill.outTime!.isBefore(bill.inTime!)) {
   throw ArgumentError('Out time cannot be before in time.');
  }

  final amounts = [
   bill.subtotal,
   bill.tax,
   bill.total,
   bill.taxRate,
  ];

  if (amounts.any(
       (amount) =>
   !amount.isFinite || amount < 0,
  )) {
   throw ArgumentError(
    'Invalid bill amount.',
   );
  }
 }

 // ====================================================
 // DATE FORMAT
 // ====================================================

 String _formatDate(DateTime date) {
  final month =
  date.month.toString().padLeft(2, '0');

  final day =
  date.day.toString().padLeft(2, '0');

  return '${date.year}-$month-$day';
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