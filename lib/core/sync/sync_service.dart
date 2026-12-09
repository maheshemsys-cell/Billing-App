import '../../screens/bills/bill_api_contract.dart';

import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../database/app_database.dart';
import '../network/api_client.dart';
import '../network/api_config.dart';
import '../network/api_endpoints.dart';
import '../network/api_exception.dart';
import '../services/app_mode_service.dart';

import 'sync_status.dart';

class SyncService extends ChangeNotifier {
  SyncService._();

  static final SyncService instance = SyncService._();

  final ApiClient _api = ApiClient.instance;

  final AppModeService _mode =
      AppModeService.instance;

  final Uuid _uuid = const Uuid();

  AppDatabase? _initializedDatabase;

  AppDatabase get _db =>
      AppDatabase.businessDatabase;

  Timer? _syncTimer;
  Timer? _nextBatchTimer;
  bool _syncRequested = false;

  Future<void>? _initializationFuture;
  Future<void>? _activeRun;

  bool _initialized = false;
  bool _running = false;
  bool _sessionEnabled = false;
  bool _authBlocked = false;
  bool _drainingForLogout = false;

  DateTime? _lastSyncAt;
  DateTime? _retryAfter;
  DateTime? _lastVerification;

  String? _lastError;

  static const String _lastSyncKey =
      'last_sync_at';

  // ====================================================
  // GETTERS
  // ====================================================

  bool get isInitialized =>
      _initialized &&
          AppDatabase.hasActiveLocation &&
          identical(
            _initializedDatabase,
            AppDatabase.businessDatabase,
          );

  bool get isRunning => _running;

  bool get isAuthBlocked => _authBlocked;

  bool get isDrainingForLogout =>
      _drainingForLogout;

  DateTime? get lastSyncAt => _lastSyncAt;

  String? get lastError => _lastError;

  int? get locationId =>
      _initializedDatabase?.locationId;

  bool get canRun =>
      ApiConfig.billingApiReady &&
          isInitialized &&
          _sessionEnabled &&
          !_authBlocked &&
          _mode.canSync &&
          _api.isNetworkEnabled;

  // ====================================================
  // INITIALIZE
  // ====================================================

  Future<void> initialize() {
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
    try {
      await disableSession();

      _initialized = false;

      _mode.removeListener(_onModeChanged);

      final database =
          AppDatabase.businessDatabase;

      await database.initialize();
      // Existing SQLite data is unchanged. Indexes keep large queues responsive.
      await database.customStatement('CREATE INDEX IF NOT EXISTS idx_bill_sync_status_id ON sync_queue(status, id)');
      await database.customStatement('CREATE INDEX IF NOT EXISTS idx_bill_sync_entity_id ON sync_queue(entity_type, entity_uuid, id, status)');

      await _mode.initialize();

      await _recoverInterruptedRecords(
        database,
      );

      final savedLastSync =
      await database.getSetting(
        _lastSyncKey,
      );

      _lastSyncAt = DateTime.tryParse(
        savedLastSync ?? '',
      )?.toLocal();

      final held = await (database.select(database.syncQueue)..where((t) => t.status.equals(SyncStatus.failed.value))..orderBy([(t) => OrderingTerm.asc(t.id)])..limit(1)).get();
      _lastError = held.isEmpty ? null : held.first.lastError;
      _retryAfter = null;
      _lastVerification = null;
      _authBlocked = false;

      _initializedDatabase = database;

      _initialized = true;

      _mode.addListener(_onModeChanged);

      notifyListeners();

      _log(
        'Sync initialized for location: '
            '${database.locationId}',
      );
    } finally {
      _initializationFuture = null;
    }
  }

  // ====================================================
  // AUTHENTICATED SESSION CONTROL
  // ====================================================

  void enableSession() {
    if (!isInitialized) {
      return;
    }

    _sessionEnabled = true;

    _authBlocked = false;

    _retryAfter = null;

    _onModeChanged();

    notifyListeners();
  }

  Future<void> disableSession() async {
    _sessionEnabled = false;

    stop();

    await waitUntilIdle();

    notifyListeners();
  }

  // ====================================================
  // MODE CHANGE LISTENER
  // ====================================================

  void _onModeChanged() {
    if (_drainingForLogout) {
      stop();
      return;
    }

    if (canRun) {
      start();
    } else {
      stop();
    }
  }

  // ====================================================
  // START BACKGROUND SYNC
  // ====================================================

  void start() {
    if (!canRun || _drainingForLogout) {
      return;
    }

    if (_syncTimer != null) {
      return;
    }

    _syncTimer = Timer.periodic(
      ApiConfig.syncInterval,
          (_) => triggerSync(),
    );

    triggerSync();

    _log('Background sync started');
  }

  // ====================================================
  // STOP BACKGROUND SYNC
  // ====================================================

  void stop() {
    _syncTimer?.cancel();

    _syncTimer = null;
    _nextBatchTimer?.cancel();
    _nextBatchTimer = null;
    _syncRequested = false;

    _log('Background sync paused');
  }

  // ====================================================
  // RECOVER INTERRUPTED RECORDS
  // ====================================================

  Future<void> _recoverInterruptedRecords(
      AppDatabase database,
      ) async {
    await database.transaction(() async {
      final interrupted = await (database.select(database.syncQueue)..where((t) =>
      t.entityType.equals(SyncEntity.bill) & t.status.equals(SyncStatus.inProgress.value))).get();
      for (final job in interrupted) {
        await _updateQueueStatus(database: database, id: job.id, status: SyncStatus.failed,
            error: 'VERIFY_REQUIRED: Previous request interrupted; server commit unknown.');
      }

      await (
          database.update(database.syncQueue)
            ..where(
                  (table) => table.status.equals(
                SyncStatus.inProgress.value,
              ),
            )
      ).write(
        SyncQueueCompanion(
          status: Value(
            SyncStatus.pending.value,
          ),
        ),
      );

      await (
          database.update(database.bills)
            ..where(
                  (table) => table.syncStatus.equals(
                SyncStatus.inProgress.value,
              ),
            )
      ).write(
        BillsCompanion(
          syncStatus: Value(
            SyncStatus.pending.value,
          ),
        ),
      );
    });
  }

  // ====================================================
  // ADD RECORD TO SYNC QUEUE
  // ====================================================


  Future<String> enqueue({
    required String entityType,
    required String entityUuid,
    required String operation,
    required Map<String, dynamic> payload,
    String? operationId,
  }) async {
    // ====================================================
    // BLOCK NEW PRODUCT SYNC OPERATIONS
    // ====================================================

    if (entityType == SyncEntity.product) {
      throw StateError(
        'Product Add and Edit must be performed '
            'directly through the API in Online Mode. '
            'Product synchronization queue is disabled.',
      );
    }

    // ====================================================
    // ALLOW BILL SYNCHRONIZATION ONLY
    // ====================================================

    if (entityType != SyncEntity.bill) {
      throw StateError(
        'Unsupported synchronization entity.',
      );
    }

    if (operation != SyncOperation.create) {
      throw StateError(
        'Unsupported bill synchronization operation.',
      );
    }

    // ====================================================
    // LOGOUT AND LOCATION VALIDATION
    // ====================================================

    if (_drainingForLogout) {
      throw StateError(
        'Logout synchronization is in progress.',
      );
    }

    if (!AppDatabase.hasActiveLocation ||
        AppDatabase.isSwitchingLocation) {
      throw StateError(
        'No active location session.',
      );
    }

    if (entityUuid.trim().isEmpty) {
      throw StateError(
        'Invalid synchronization entity UUID.',
      );
    }

    final database = _db;

    final id = operationId ?? _uuid.v4();

    // ====================================================
    // INSERT BILL INTO LOCAL SYNC QUEUE
    // ====================================================

    await database.into(database.syncQueue).insert(
      SyncQueueCompanion.insert(
        operationId: id,
        entityType: entityType,
        entityUuid: entityUuid,
        operation: operation,
        payload: jsonEncode(payload),
        status: Value(
          SyncStatus.pending.value,
        ),
      ),
    );

    // Repository triggers synchronization
    // after the local transaction commits.

    return id;
  }


  // ====================================================
  // TRIGGER BACKGROUND SYNC
  // ====================================================

  void triggerSync() {
    if (!canRun || _drainingForLogout) return;
    if (_activeRun != null) {
      // A new durable bill may have arrived during the current batch.
      _syncRequested = true;
      return;
    }
    _nextBatchTimer?.cancel();
    _nextBatchTimer = null;
    unawaited(
      syncNow().catchError(
            (Object error, StackTrace stackTrace) {
          _log('Sync execution failed');
        },
      ),
    );
  }

  // ====================================================
  // RUN SYNC
  // ====================================================

  Future<void> syncNow() {
    if (_drainingForLogout) {
      return Future<void>.value();
    }

    return _executeSync();
  }

  Future<void> _executeSync() {
    if (_activeRun != null) {
      return _activeRun!;
    }

    if (!canRun) {
      return Future<void>.value();
    }

    final retryAfter = _retryAfter;

    if (retryAfter != null &&
        DateTime.now().isBefore(retryAfter)) {
      return Future<void>.value();
    }

    final database = _db;

    final completer = Completer<void>();

    _activeRun = completer.future;

    unawaited(
      _completeSync(
        database,
        completer,
      ),
    );

    return completer.future;
  }

  Future<void> _completeSync(
      AppDatabase database,
      Completer<void> completer,
      ) async {
    var more = false;
    try {
      more = await _runSync(database);
    } finally {
      _running = false;

      _activeRun = null;

      if (!completer.isCompleted) {
        completer.complete();
      }

      notifyListeners();
      final requested = _syncRequested;
      _syncRequested = false;
      // Drain arbitrarily large backlogs without waiting for the 10-second
      // periodic timer between batches. Yield to foreground billing/UI.
      // Logout has its own drain loop; offline and backoff must stop dispatch.
      if ((more || requested) && canRun && !_drainingForLogout &&
          (_retryAfter == null || !DateTime.now().isBefore(_retryAfter!))) {
        _nextBatchTimer?.cancel();
        _nextBatchTimer = Timer(const Duration(milliseconds: 150), () {
          _nextBatchTimer = null;
          triggerSync();
        });
      }
    }
  }

  Future<bool> _runSync(
      AppDatabase database,
      ) async {
    _running = true;

    notifyListeners();

    try {
      final now = DateTime.now();
      if (_lastVerification == null || now.difference(_lastVerification!) >= const Duration(minutes: 1)) {
        _lastVerification = now;
        await _verifyHeldBills(database);
      }
      final records = await _getPendingRecords(database);
      var progressed = 0;
      for (var index = 0; index < records.length; index++) {
        if (!canRun ||
            !identical(
              database,
              AppDatabase.businessDatabase,
            )) {
          break;
        }

        // Re-read the oldest eligible bill, including a bill entered while
        // this batch is running. An already in-flight request cannot be reordered.
        final next = await _getPendingRecords(database, limit: 1);
        if (next.isEmpty || !canRun) break;
        final record = next.first;
        // Independent pending entities may progress past a held/failed bill.
        if (record.status !=
            SyncStatus.pending.value) {
          _lastError =
              record.lastError ??
                  'An earlier record requires synchronization.';

          continue;
        }

        final retryAfter = _retryAfter;

        if (retryAfter != null &&
            DateTime.now().isBefore(retryAfter)) {
          break;
        }

        await _processRecord(
          database: database,
          id: record.id,
          operationId: record.operationId,
          entityType: record.entityType,
          entityUuid: record.entityUuid,
          operation: record.operation,
          payload: record.payload,
          retryCount: record.retryCount,
        );

        final updatedRecord = await (
            database.select(database.syncQueue)
              ..where(
                    (table) =>
                    table.id.equals(record.id),
              )
        ).getSingleOrNull();

        if (updatedRecord != null && updatedRecord.status != SyncStatus.pending.value) {
          progressed++;
        }
        if (!canRun) break;
        // Only one POST may be in flight. Give the UI and local DB work a turn.
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      return progressed > 0 && records.length == ApiConfig.syncBatchSize;
    } catch (error) {
      _lastError =
      'Unable to process sync queue.';

      _log(
        'Queue processing error: '
            '${error.runtimeType}',
      );
      return false;
    }
  }

  // ====================================================
  // WAIT FOR ACTIVE SYNC
  // ====================================================

  Future<void> waitUntilIdle() async {
    final activeRun = _activeRun;

    if (activeRun != null) {
      await activeRun;
    }
  }

  // ====================================================
  // GET PENDING RECORDS
  // ====================================================

  Future<List<SyncQueueData>> _getPendingRecords(
      AppDatabase database, {int limit = ApiConfig.syncBatchSize}
      ) {
    return database.customSelect(
      'SELECT q.* FROM sync_queue q LEFT JOIN bills b '
          "ON q.entity_type = 'bill' AND b.uuid = q.entity_uuid "
          'WHERE q.status = ? '
          'AND NOT EXISTS (SELECT 1 FROM sync_queue p WHERE p.entity_type = q.entity_type '
          'AND p.entity_uuid = q.entity_uuid AND p.id < q.id AND p.status <> ?) '
          'ORDER BY COALESCE(b.out_time, b.bill_date, q.created_at), q.id LIMIT ?',
      variables: [Variable.withString(SyncStatus.pending.value),
        Variable.withString(SyncStatus.synced.value), Variable.withInt(limit)],
      readsFrom: {database.syncQueue, database.bills},
    ).get().then((rows) => rows.map((row) => database.syncQueue.map(row.data)).toList());
  }

  // ====================================================
  // PROCESS SINGLE RECORD
  // ====================================================

  Future<void> _processRecord({
    required AppDatabase database,
    required int id,
    required String operationId,
    required String entityType,
    required String entityUuid,
    required String operation,
    required String payload,
    required int retryCount,
  }) async {
    var billRequestStarted = false;
    var committed = false;
    try {
      final previousRecords = await (
          database.select(database.syncQueue)
            ..where(
                  (table) =>
              table.entityType.equals(entityType) &
              table.entityUuid.equals(entityUuid) &
              table.id.isSmallerThanValue(id) &
              table.status
                  .equals(SyncStatus.synced.value)
                  .not(),
            )
            ..limit(1)
      ).get();

      if (previousRecords.isNotEmpty) {
        return;
      }

      if (!canRun) {
        return;
      }

      if (entityType == SyncEntity.bill) {
        final local = await (database.select(database.bills)
          ..where((b) => b.uuid.equals(entityUuid))).getSingleOrNull();
        if (local != null && (local.serverId ?? 0) > 0) {
          if (local.syncStatus == SyncStatus.synced.value) {
            // Acknowledged bill with a stale queue row: repair the queue only.
            await (database.update(database.syncQueue)..where((q) => q.id.equals(id))).write(
                SyncQueueCompanion(status: Value(SyncStatus.synced.value),
                    syncedAt: Value(DateTime.now()), lastError: const Value(null)));
          } else {
            await _holdUncertainBill(database, id, 'Existing server bill ID; reconcile before retry.');
          }
          return;
        }
      }
      if (!canRun) return;
      await _updateQueueStatus(
        database: database,
        id: id,
        status: SyncStatus.inProgress,
      );

      final decoded = jsonDecode(payload);

      if (decoded is! Map<String, dynamic>) {
        throw const ApiException(
          message: 'Invalid sync payload.',
          type: ApiErrorType.validation,
        );
      }

      dynamic response;

      switch (entityType) {
        case SyncEntity.product:
          response = await _syncProduct(
            database: database,
            entityUuid: entityUuid,
            operation: operation,
            operationId: operationId,
            payload: decoded,
          );
          break;

        case SyncEntity.bill:
          response = await _syncBill(
            database: database,
            entityUuid: entityUuid,
            operation: operation,
            operationId: operationId,
            payload: decoded,
            onSubmit: () => billRequestStarted = true,
          );
          if(response is Map && response['APIStatus']?.toString()=='1' && response.containsKey('Data') && response['Data']==null) {
            billRequestStarted=false;
            throw ApiException(message:'${response['Message']??'Bill rejected'}',type:ApiErrorType.validation,data:response);
          }
          _validateBillAcknowledgement(response, entityUuid);
          break;

        default:
          throw const ApiException(
            message: 'Unsupported sync entity.',
            type: ApiErrorType.validation,
          );
      }

      _validateServerResponse(response);

      final syncedAt = DateTime.now();

      // Update the entity and queue atomically.

      await database.transaction(() async {
        await _applyServerResponse(
          database: database,
          entityType: entityType,
          entityUuid: entityUuid,
          operation: operation,
          response: response,
        );

        await (
            database.update(database.syncQueue)
              ..where(
                    (table) => table.id.equals(id),
              )
        ).write(
          SyncQueueCompanion(
            status: Value(
              SyncStatus.synced.value,
            ),
            syncedAt: Value(syncedAt),
            lastError: const Value(null),
          ),
        );

        await database.saveSetting(
          _lastSyncKey,
          syncedAt.toUtc().toIso8601String(),
        );
      });

      committed = true;
      _lastSyncAt = syncedAt;

      final held = await (database.select(database.syncQueue)..where((t) => t.status.equals(SyncStatus.failed.value))..orderBy([(t) => OrderingTerm.asc(t.id)])..limit(1)).get();
      _lastError = held.isEmpty ? null : held.first.lastError;

      _log(
        'Record synced: '
            '$entityType / $id / '
            'Location ${database.locationId}',
      );
    } on ApiException catch (error) {
      if (committed) return;
      if (billRequestStarted && error.isOffline) {
        // ApiClient only reports offline before sending the HTTP request.
        // A mode-switch race is safe to keep pending rather than hold as uncertain.
        await _handleSyncError(database: database, id: id, error: error, retryCount: retryCount);
        return;
      }
      if (billRequestStarted) {
        // Some servers return the documented rejection envelope with HTTP 4xx.
        final rejected=error.data;
        if(rejected is Map && rejected['APIStatus']?.toString()=='1' && rejected.containsKey('Data') && rejected['Data']==null && error.type==ApiErrorType.validation) {
          await _handleSyncError(database:database,id:id,error:error,retryCount:retryCount);
          return;
        }
        await _holdUncertainBill(database, id, error.message);
        return;
      }
      await _handleSyncError(
        database: database,
        id: id,
        error: error,
        retryCount: retryCount,
      );
    } catch (error) {
      if (committed) return;
      if (billRequestStarted) {
        await _holdUncertainBill(database, id, error is FormatException
            ? error.message : 'Response or local acknowledgement failed.');
        return;
      }
      await _handleSyncError(
        database: database,
        id: id,
        error: const ApiException(
          message:
          'Unable to synchronize record.',
          type: ApiErrorType.unknown,
        ),
        retryCount: retryCount,
      );
    }
  }

  // ====================================================
  // PRODUCT SYNCHRONIZATION
  // ====================================================

  Future<dynamic> _syncProduct({
    required AppDatabase database,
    required String entityUuid,
    required String operation,
    required String operationId,
    required Map<String, dynamic> payload,
  }) async {
    throw const ApiException(
      message:
      'Legacy product synchronization is disabled. '
          'Product Add and Edit must be performed '
          'directly through the API in Online Mode. '
          'Please contact the administrator to resolve '
          'this pending product record.',
      type: ApiErrorType.validation,
    );
  }

  // ====================================================
  // BILL SYNCHRONIZATION
  // ====================================================

  Future<dynamic> _syncBill({
    required AppDatabase database,
    required String entityUuid,
    required String operation,
    required String operationId,
    required Map<String, dynamic> payload,
    required void Function() onSubmit,
  }) async {
    if (operation != SyncOperation.create) {
      throw const ApiException(
        message: 'Unsupported bill operation.',
        type: ApiErrorType.validation,
      );
    }

    final local = await (database.select(database.bills)
      ..where((b) => b.uuid.equals(entityUuid))).getSingleOrNull();
    if (local == null) {
      throw const ApiException(message: 'Local bill missing; not submitted.', type: ApiErrorType.validation);
    }
    // Convert old createdDate payloads without changing persisted records.
    // Validate every line before sending one POST containing all items.
    late final Map<String, dynamic> request;
    try {
      request = BillApiContract.queuedSaveBody(payload,
          location: database.locationId!, outTime: local.outTime ?? local.billDate);
    } on FormatException catch (error) {
      throw ApiException(message: error.message.toString(), type: ApiErrorType.validation);
    }
    final rawItems = request['items'] as List<Map<String, dynamic>>;
    final parsed = DateTime.parse(request['createDate'] as String);
    int cents(dynamic n) => (BillApiContract.amount(n) * 100).round();
    final subtotal = rawItems.fold<double>(0.0,
            (sum, item) => sum + BillApiContract.amount(item['mrp']) * BillApiContract.integer(item['quantity']));
    final gst = subtotal * BillApiContract.amount(request['gstRate']) / 100;
    if (cents(subtotal) != cents(local.subtotal) || cents(gst) != cents(local.tax) ||
        cents(subtotal + gst) != cents(local.total)) {
      throw const ApiException(message: 'Saved bill amount is incompatible with the current API. Manual review required; not submitted.', type: ApiErrorType.validation);
    }
    // A previously acknowledged local bill must never be posted a second time.
    if (local.serverId != null && local.serverId! > 0) {
      throw const ApiException(message: 'Local bill already has a server ID. Review synchronization state; not resubmitted.', type: ApiErrorType.validation);
    }
    if (!canRun || !identical(database, _db)) {
      throw const ApiException(message: 'Synchronization paused.', type: ApiErrorType.offline);
    }
    onSubmit();
    final response = await _api.post(ApiEndpoints.createBill,
        body: request, headers: ApiConfig.itemHeaders, isBackground: true);
    // Only an explicit documented rejection with null data is treated as a
    // definite failure. Transport errors and malformed acknowledgements are held.
    if(response is Map && response['APIStatus']?.toString()=='1' && response.containsKey('Data') && response['Data']==null) {
      return response;
    }
    final data=BillApiContract.data(response);
    if(data is! Map) throw const FormatException('Missing saved bill data.');
    final remote=BillApiContract.parse(Map<String,dynamic>.from(data),database.locationId!);
    List<String> requestItems() => rawItems.map<String>((i)=>jsonEncode([BillApiContract.integer(i['itemId']), '${i['itemNo']}', '${i['name']}', '${i['itemVariant']}'.trim(),cents(i['mrp']),BillApiContract.integer(i['quantity'])])).toList()..sort();
    final remoteItems=remote.lines.map((l)=>jsonEncode([l.product.serverId,l.product.itemNo,l.product.name,l.itemVariant.trim(),cents(l.price),l.qty])).toList()..sort();
    if(remote.userById!=BillApiContract.integer(request['userById']) ||
        remote.paymentModeId!=BillApiContract.integer(request['paymentModeId']) ||
        remote.table!='${request['tokenNo']}' || remote.customer!='${request['customerName']}' ||
        cents(remote.taxRate*100)!=cents(request['gstRate']) ||
        cents(remote.total)!=cents(local.total) || cents(remote.tax)!=cents(local.tax) ||
        remote.serverCreateDate==null || remote.serverCreateDate!.toUtc().difference(parsed.toUtc()).inMilliseconds.abs() >= 1000 ||
        jsonEncode(remoteItems)!=jsonEncode(requestItems())) {
      throw const FormatException('Server saved bill does not match local bill; verification required.');
    }
    return response;
  }

  void _validateBillAcknowledgement(dynamic response, String uuid) {
    if (response is! Map || response['APIStatus']?.toString()!='0' || _extractServerId(response)==null) {
      throw const ApiException(message:'Bill commit acknowledgement is incomplete.',type:ApiErrorType.invalidResponse);
    }
  }

  Future<void> _holdUncertainBill(AppDatabase database, int id, String message) async {
    _lastError = 'VERIFY_REQUIRED: $message';
    await _updateQueueStatus(database: database, id: id, status: SyncStatus.failed, error: _lastError);
    _retryAfter = DateTime.now().add(ApiConfig.retryDelay);
  }

  // The real GetItemSaleBill response has no client UUID, invoice number or
  // idempotency lookup. Never guess a match by amount/customer/date.
  Future<void> _verifyHeldBills(AppDatabase database) async {
    // VERIFY_REQUIRED records remain held for manual server reconciliation.
  }

  // ====================================================
  // VALIDATE SERVER RESPONSE
  // ====================================================

  void _validateServerResponse(
      dynamic response,
      ) {
    if (response is! Map) {
      return;
    }

    // Support existing Samarth API response
    // envelope when APIStatus is present.

    if (!response.containsKey('APIStatus')) {
      return;
    }

    final status = int.tryParse(
      response['APIStatus']?.toString() ?? '',
    );

    if (status != 0) {
      throw ApiException(
        message:
        response['Message']?.toString() ??
            response['message']?.toString() ??
            'Server rejected synchronization.',
        type: ApiErrorType.validation,
        data: response,
      );
    }
  }

  // ====================================================
  // APPLY SERVER RESPONSE
  // ====================================================

  Future<void> _applyServerResponse({
    required AppDatabase database,
    required String entityType,
    required String entityUuid,
    required String operation,
    required dynamic response,
  }) async {
    final serverId =
    _extractServerId(response);

    if (operation == SyncOperation.create &&
        serverId == null) {
      throw const ApiException(
        message:
        'Server response does not contain an ID.',
        type: ApiErrorType.invalidResponse,
      );
    }

    if (entityType == SyncEntity.product) {
      if (serverId != null &&
          operation == SyncOperation.create) {
        final updated = await (
            database.update(database.products)
              ..where(
                    (table) =>
                    table.uuid.equals(entityUuid),
              )
        ).write(
          ProductsCompanion(
            serverId: Value(serverId),
          ),
        );

        if (updated == 0) {
          throw const ApiException(
            message: 'Local product not found.',
            type: ApiErrorType.conflict,
          );
        }
      }

      return;
    }

    if (entityType == SyncEntity.bill) {
      final serverData=BillApiContract.data(response);
      final remote=BillApiContract.parse(Map<String,dynamic>.from(serverData as Map),database.locationId!);
      final key='bill_api_meta_$entityUuid';
      final raw=await database.getSetting(key);
      final meta=raw==null ? <String,dynamic>{} : Map<String,dynamic>.from(jsonDecode(raw) as Map);
      final oldItems = meta['items'];
      if (oldItems is List && oldItems.every((item) => item is Map)) {
        meta['items'] = [for (final item in oldItems)
          {...Map<String, dynamic>.from(item as Map),
            'itemVariant': (item['itemVariant'] ?? meta['itemVariant'] ?? '').toString()}];
        meta.remove('itemVariant');
      }
      meta.addAll({'locationId':remote.locationId,'locationName':remote.locationName,'userName':remote.userName,
        'serverCreateDate':remote.serverCreateDate?.toIso8601String(),'serverId':remote.serverId});
      await database.saveSetting(key,jsonEncode(meta));
      final conflicts = await (database.select(database.bills)..where((b)=>b.serverId.equals(serverId!) & b.uuid.equals(entityUuid).not())).get();
      for(final existing in conflicts) {
        if(existing.uuid!='remote-bill-${database.locationId}-$serverId') throw const ApiException(message:'Server ID already belongs to another local bill.',type:ApiErrorType.conflict);
        await (database.delete(database.billItems)..where((t)=>t.billId.equals(existing.id))).go();
        await (database.delete(database.bills)..where((t)=>t.id.equals(existing.id))).go();
        await (database.delete(database.appSettings)..where((t)=>t.key.equals('bill_api_meta_${existing.uuid}'))).go();
      }
      final updated = await (
          database.update(database.bills)
            ..where(
                  (table) =>
                  table.uuid.equals(entityUuid),
            )
      ).write(
        BillsCompanion(
          serverId: serverId == null
              ? const Value.absent()
              : Value(serverId),
          syncStatus: Value(
            SyncStatus.synced.value,
          ),
        ),
      );

      if (updated == 0) {
        throw const ApiException(
          message: 'Local bill not found.',
          type: ApiErrorType.conflict,
        );
      }
    }
  }

  // ====================================================
  // EXTRACT SERVER ID
  // ====================================================

  int? _extractServerId(
      dynamic response,
      ) {
    if (response is! Map) {
      return null;
    }

    final data =
        response['Data'] ?? response['data'];

    // Bill acknowledgements use the same strict whole-number parser as
    // the bill model (the API may serialize integer fields as decimals).
    if (data is Map && data.containsKey('isBillId')) {
      final billId = BillApiContract.integer(data['isBillId']);
      return billId > 0 ? billId : null;
    }

    final value = data is Map
        ? data['isBillId'] ?? data['Id'] ??
        data['id'] ??
        data['server_id'] ??
        response['Id'] ??
        response['id']
        : response['Id'] ??
        response['id'] ??
        response['server_id'];

    final id = value is int
        ? value
        : int.tryParse(
      value?.toString() ?? '',
    );

    return id != null && id > 0
        ? id
        : null;
  }

  // ====================================================
  // HANDLE SYNC ERRORS
  // ====================================================

  Future<void> _handleSyncError({
    required AppDatabase database,
    required int id,
    required ApiException error,
    required int retryCount,
  }) async {
    _lastError = error.message;

    // Offline mode: keep the record pending.

    if (error.isOffline) {
      await _updateQueueStatus(
        database: database,
        id: id,
        status: SyncStatus.pending,
      );

      return;
    }

    // Authentication required:
    // pause synchronization.

    if (error.isUnauthorized) {
      _authBlocked = true;

      stop();

      await _updateQueueStatus(
        database: database,
        id: id,
        status: SyncStatus.pending,
        error: error.message,
      );

      return;
    }

    final attempts = retryCount + 1;

    final shouldRetry =
        error.isRetryable &&
            attempts < ApiConfig.maxRetryAttempts;

    await _updateQueueStatus(
      database: database,
      id: id,
      status: shouldRetry
          ? SyncStatus.pending
          : SyncStatus.failed,
      retryCount: attempts,
      error: error.message,
    );

    if (error.isRetryable) {
      _retryAfter = DateTime.now().add(
        Duration(seconds: (5 * (1 << attempts.clamp(0, 6).toInt())).clamp(5, 300).toInt()),
      );
    }

    _log('Record sync failed: $id');
  }

  // ====================================================
  // UPDATE QUEUE STATUS
  // ====================================================

  Future<void> _updateQueueStatus({
    required AppDatabase database,
    required int id,
    required SyncStatus status,
    int? retryCount,
    String? error,
  }) async {
    await database.transaction(() async {
      final record = await (
          database.select(database.syncQueue)
            ..where(
                  (table) => table.id.equals(id),
            )
      ).getSingleOrNull();

      if (record == null) {
        return;
      }

      await (
          database.update(database.syncQueue)
            ..where(
                  (table) => table.id.equals(id),
            )
      ).write(
        SyncQueueCompanion(
          status: Value(status.value),
          retryCount: retryCount == null
              ? const Value.absent()
              : Value(retryCount),
          lastError: Value(error),
        ),
      );

      if (record.entityType ==
          SyncEntity.bill) {
        await (
            database.update(database.bills)
              ..where(
                    (table) => table.uuid.equals(
                  record.entityUuid,
                ),
              )
        ).write(
          BillsCompanion(
            syncStatus: Value(status.value),
          ),
        );
      }
    });
  }

  // ====================================================
  // RETRY FAILED RECORDS
  // ====================================================

  Future<void> retryFailed() async {
    if (!canRun ||
        _drainingForLogout) {
      return;
    }

    await waitUntilIdle();

    if (!canRun ||
        _drainingForLogout) {
      return;
    }

    final database = _db;
    if (_activeRun != null) return;
    final done = Completer<void>();
    _activeRun = done.future;
    try { await _resetFailedRecords(database); }
    finally { _activeRun = null; done.complete(); }
    _retryAfter = null;

    triggerSync();
  }

  Future<void> _resetFailedRecords(AppDatabase database) async {
    await _verifyHeldBills(database);
    await database.transaction(() async {
      final failed = await (database.select(database.syncQueue)..where((t) => t.status.equals(SyncStatus.failed.value))).get();
      for (final job in failed) {
        if (job.lastError?.startsWith('VERIFY_REQUIRED:') ?? false) continue;
        await _updateQueueStatus(database: database, id: job.id, status: SyncStatus.pending, retryCount: 0);
      }
    });
  }

  // ====================================================
  // GET REMAINING RECORDS COUNT
  // ====================================================

  Future<int> getRemainingCount() async {
    final database = _db;

    final queue = database.syncQueue;

    final count = queue.id.count();

    final query = database.selectOnly(queue)
      ..addColumns([count])
      ..where(
        queue.status
            .equals(SyncStatus.synced.value)
            .not(),
      );

    final result = await query.getSingle();

    return result.read(count) ?? 0;
  }

  // ====================================================
  // COMPULSORY SYNC BEFORE LOGOUT
  // ====================================================

  Future<void> syncBeforeLogout() async {
    if (!AppDatabase.hasActiveLocation) {
      throw StateError(
        'No active location found.',
      );
    }

    if (!_mode.isOnline ||
        _mode.isSwitching) {
      throw StateError(
        'Please switch to Online Mode '
            'before logout.',
      );
    }

    if (_drainingForLogout) {
      throw StateError(
        'Logout synchronization is already running.',
      );
    }

    _drainingForLogout = true;

    stop();

    notifyListeners();

    bool completed = false;

    try {
      await waitUntilIdle();

      final database = _db;

      int remaining =
      await getRemainingCount();

      if (remaining == 0 || !ApiConfig.billingApiReady) {
        // Billing API is not integrated yet. Keep every queued record.
        completed = true;
        return;
      }

      if (!canRun) {
        throw StateError(
          'Synchronization is unavailable. '
              'Pending records are retained.',
        );
      }

      // Retry previously failed records.

      await _resetFailedRecords(database);

      _retryAfter = null;

      while (remaining > 0) {
        if (!canRun) {
          throw StateError(
            _lastError ??
                'Synchronization is unavailable.',
          );
        }

        await _executeSync();

        final updatedRemaining =
        await getRemainingCount();

        if (updatedRemaining == 0) {
          _lastError = null;

          completed = true;

          return;
        }

        if (updatedRemaining >= remaining) {
          throw StateError(
            _lastError ??
                'Pending records could not be '
                    'synchronized. Please retry.',
          );
        }

        remaining = updatedRemaining;
      }

      completed = true;
    } finally {
      if (completed) {
        // Keep background synchronization paused
        // while the authentication service logs out.

        _sessionEnabled = false;

        stop();
      }

      _drainingForLogout = false;

      if (!completed) {
        _onModeChanged();
      }

      notifyListeners();
    }
  }

  // ====================================================
  // RESET LOCATION SESSION
  // ====================================================

  Future<void> resetLocationSession() async {
    if (_drainingForLogout) {
      throw StateError(
        'Logout synchronization is in progress.',
      );
    }

    final initialization =
        _initializationFuture;

    if (initialization != null) {
      await initialization;
    }

    await disableSession();

    _mode.removeListener(_onModeChanged);

    _initialized = false;

    _initializedDatabase = null;

    _authBlocked = false;

    _lastSyncAt = null;

    _retryAfter = null;

    _lastError = null;

    notifyListeners();
  }

  // ====================================================
  // LIVE SYNC STATISTICS
  // ====================================================

  Stream<SyncStatistics> watchStatistics() {
    if (!AppDatabase.hasActiveLocation) {
      return Stream.value(
        SyncStatistics(
          pending: 0,
          inProgress: 0,
          failed: 0,
          synced: 0,
        ),
      );
    }

    final database = _db;

    final queue = database.syncQueue;

    final count = queue.id.count();

    final query = database.selectOnly(queue)
      ..addColumns([
        queue.status,
        count,
      ])
      ..groupBy([
        queue.status,
      ]);

    return query.watch().map((rows) {
      final counts = <String, int>{};

      for (final row in rows) {
        final status =
        row.read(queue.status);

        if (status != null) {
          counts[status] =
              row.read(count) ?? 0;
        }
      }

      return SyncStatistics(
        pending:
        counts[SyncStatus.pending.value] ??
            0,
        inProgress:
        counts[SyncStatus.inProgress.value] ??
            0,
        failed:
        counts[SyncStatus.failed.value] ??
            0,
        synced:
        counts[SyncStatus.synced.value] ??
            0,
      );
    });
  }

  // ====================================================
  // DEBUG LOGS
  // ====================================================

  void _log(String message) {
    if (kDebugMode) {
      debugPrint(
        '[SYNC] $message',
      );
    }
  }

  // ====================================================
  // DISPOSE
  // ====================================================

  @override
  void dispose() {
    _sessionEnabled = false;

    stop();

    _mode.removeListener(_onModeChanged);

    super.dispose();
  }
}
