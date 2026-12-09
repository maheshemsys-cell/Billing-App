import 'dart:convert';
import 'package:drift/drift.dart';
import 'qr_order_service.dart';
import '../../app/backup_service.dart';
import '../../core/database/app_database.dart';
import '../../core/network/api_client.dart';
import '../../core/network/api_config.dart';
import '../../core/network/api_endpoints.dart';
import '../../core/services/app_mode_service.dart';
import '../../core/services/auth_service.dart';
import '../../core/sync/sync_service.dart';
import '../../models/factory_order.dart';
import '../../models/pos_product.dart';

/// Location-local durable outbox. One record contains the complete immutable
/// confirmed order and its delivery state, so there cannot be partial items.
/// Uses the existing Drift AppSettings key/value table, without schema changes.
class OrderRepository {
  OrderRepository(this.db);
  final AppDatabase db;
  static const prefix = 'factory_order_v1_';
  static const counter = 'factory_next_order_v1';
  static const catalog = 'factory_catalog_v1';
  final _api = ApiClient.instance;
  bool _busy = false;
  bool get busy => _busy;
  bool get available => AppDatabase.hasActiveLocation &&
      !AppDatabase.isSwitchingLocation && identical(db, AppDatabase.businessDatabase) &&
      !AuthService.isLoggingOut && !AppModeService.instance.isSwitching &&
      !SyncService.instance.isDrainingForLogout && !BackupService.instance.isBusy;
  bool get online => available && AppModeService.instance.isOnline && _api.isNetworkEnabled && ApiConfig.factoryApiReady;
  void _requireAvailable() { if (!available) throw StateError('Order workspace is unavailable.'); }
  String _key(String uuid) => '$prefix$uuid';
  FactoryOrder _decode(String raw) => FactoryOrder.fromJson(Map<String, dynamic>.from(jsonDecode(raw) as Map));
  Future<FactoryOrder?> _read(String uuid) async {
    final raw = await db.getSetting(_key(uuid));
    return raw == null ? null : _decode(raw);
  }
  Future<FactoryOrder?> find(String uuid) => _read(uuid);
  Future<void> _put(FactoryOrder order) => db.saveSetting(_key(order.uuid), jsonEncode(order.toJson()));
  Stream<List<FactoryOrder>> watch() =>
      (db.select(db.appSettings)..where((t) => t.key.like('$prefix%'))).watch().map((rows) {
        final result = rows.where((r) => r.key.startsWith(prefix)).map((r) => _decode(r.value))
            .where((o) => o.locationId == db.locationId).toList();
        result.sort((a, b) => b.createdAt.compareTo(a.createdAt));
        return result;
      });
  Future<List<FactoryOrder>> _all() async => (await (db.select(db.appSettings)
    ..where((t) => t.key.like('$prefix%'))).get()).where((r) => r.key.startsWith(prefix))
      .map((r) => _decode(r.value)).where((o) => o.locationId == db.locationId).toList();

  Future<List<FactoryProduct>> products() async {
    _requireAvailable();
    final cached = await db.getSetting(catalog);
    if (cached != null) {
      return (jsonDecode(cached) as List).map((e) => FactoryProduct.fromJson(Map<String, dynamic>.from(e as Map))).toList();
    }
    // Shared-master mode uses only actual cached GetItem server IDs, never local IDs/codes.
    // A separately downloaded factory catalog above takes precedence.
    final rows = await (db.select(db.products)..where((p) => p.isDeleted.equals(false))).get();
    return rows.map(POSProduct.fromDatabase).map((p) => FactoryProduct(
        key: 'local:${p.uuid.isEmpty ? p.id : p.uuid}', name: p.name,
        code: p.itemNo, serverId: p.serverId,
        factoryVerified: ApiConfig.factoryUsesBillingItemIds && p.isSynced)).toList();
  }
  Future<void> refreshProducts() async {
    if (!online) return;
    final response = await _api.get(ApiEndpoints.factoryProducts, queryParameters: {'location_id': db.locationId});
    if (!online) return;
    final data = _data(response)['products'];
    if (data is! List) throw const FormatException('Invalid factory product response.');
    final products = <FactoryProduct>[];
    final ids = <int>{};
    for (final row in data) {
      final m = Map<String, dynamic>.from(row as Map);
      final id = int.tryParse('${m['product_id']}');
      final name = '${m['name'] ?? ''}'.trim();
      if (id == null || id <= 0 || name.isEmpty || !ids.add(id)) throw const FormatException('Invalid factory product.');
      products.add(FactoryProduct(key: 'factory:$id', name: name, code: '${m['code'] ?? ''}', serverId: id, factoryVerified: true));
    }
    _requireAvailable();
    await db.saveSetting(catalog, jsonEncode(products.map((p) => p.toJson()).toList()));
  }
  Future<void> recover() async {
    if (!available) return;
    await db.transaction(() async {
      for (final order in await _all()) {
        if (order.state == 'qr_cancelled') {
          // Remove legacy cancelled QR attempts, not confirmed cancelled orders.
          await (db.delete(db.appSettings)..where((t) => t.key.equals(_key(order.uuid)))).go();
        } else if (order.state == 'sending') {
          await _put(order.transition('verify', error: 'Previous submission interrupted. Verify server before retry.'));
        }
      }
    });
  }
  Future<FactoryOrder> save({required String uuid, required List<FactoryOrderItem> items,
    required String remarks, required bool draft, bool qr = false}) async {
    _requireAvailable();
    if (qr && (draft || AppModeService.instance.isOnline)) throw StateError('QR is available offline only.');
    if (!draft && !qr && !AppModeService.instance.isOnline) {
      throw StateError('Offline orders must be submitted through Mobile QR.');
    }
    if (items.isEmpty || items.any((i) => parseFactoryQuantity(i.quantity, i.unit) != i.milli)) {
      throw ArgumentError('Add valid product quantities.');
    }
    final location = await AuthService.getLocationId();
    final name = await AuthService.getLocationName();
    final user = await AuthService.getUserName();
    final employee = await AuthService.getEmployeeId();
    _requireAvailable();
    if (location == null || location != db.locationId || user == null || user.isEmpty) throw StateError('Session location is invalid.');
    return db.transaction(() async {
      _requireAvailable();
      if (!draft && !qr && !AppModeService.instance.isOnline) {
        throw StateError('Offline orders must be submitted through Mobile QR.');
      }
      final existing = await _read(uuid);
      if (existing != null && !existing.editable) {
        if (existing.userName != user) throw StateError('Only the original user may resume this order.');
        if (qr) throw StateError('This order already has a QR submission record. It cannot be reopened.');
        return existing;
      }
      if (existing != null && existing.userName != user) throw StateError('Only the draft owner may edit this draft.');
      var number = existing?.number;
      if (number == null) {
        var next = int.tryParse(await db.getSetting(counter) ?? '') ?? 1;
        for (final order in await _all()) {
          final n = order.number.startsWith('ORD-') ? int.tryParse(order.number.substring(4)) : null;
          if (n != null && n >= next) next = n + 1;
        }
        number = 'ORD-${next.toString().padLeft(4, '0')}';
        await db.saveSetting(counter, '${next + 1}');
      }
      // Re-resolve old draft items by their exact saved identity, not by name/code.
      // This also upgrades old unverified cached billing products after GetItem refresh.
      final currentProducts = !draft && items.any((i) => !i.product.factoryVerified)
          ? {for (final p in await products()) p.key: p}
          : <String, FactoryProduct>{};
      final resolvedItems = items.map((item) {
        final current = currentProducts[item.product.key];
        if (!item.product.factoryVerified && current != null && current.factoryVerified &&
            (current.serverId ?? 0) > 0 &&
            (item.product.serverId == null || item.product.serverId == current.serverId)) {
          return FactoryOrderItem(product: current, milli: item.milli, unit: item.unit);
        }
        return item;
      }).toList();
      var order = FactoryOrder(uuid: uuid, number: number, locationId: location,
          locationName: name ?? 'Location $location', userName: user, userId: employee,
          createdAt: existing?.createdAt ?? DateTime.now(), items: List.unmodifiable(resolvedItems),
          remarks: remarks.trim(), state: qr ? 'qr_open' : draft ? 'draft' : 'pending',
          submissionType: qr ? 'qr' : draft || !AppModeService.instance.isOnline ? 'local' : 'online',
          history: [...?existing?.history, {'state': qr ? 'qr_open' : draft ? 'draft' : 'pending', 'at': DateTime.now().toUtc().toIso8601String()}]);
      if (qr) {
        _requireOffline();
        final url = QrOrderService.buildUrl(order);
        order = FactoryOrder.fromJson({...order.toJson(), 'qr_url': url});
      }
      await _put(order);
      return order;
    });
  }
  void _requireOffline() {
    _requireAvailable();
    if (AppModeService.instance.isOnline) throw StateError('Available in Offline mode only.');
  }

  Future<void> finishQr(String uuid, {required bool success}) async {
    _requireOffline();
    await db.transaction(() async {
      _requireOffline();
      final order = await _read(uuid);
      if (order == null || order.state != 'qr_open') {
        throw StateError('QR order is no longer awaiting confirmation.');
      }
      if (!success) {
        // Cancel discards the entire temporary order, including its QR payload.
        // Do not roll back the counter: the QR might already have been scanned.
        // Any real server order will be discovered by the location order list.
        await (db.delete(db.appSettings)..where((t) => t.key.equals(_key(uuid)))).go();
        return;
      }
      await _put(order.transition('qr_unverified'));
    });
  }

  Future<void> updateLocalStatus(String uuid, String status) async {
    _requireOffline();
    if (!['pending','completed','cancelled'].contains(status)) throw ArgumentError('Invalid order status.');
    final user = await AuthService.getUserName();
    if (user == null || user.isEmpty) throw StateError('No active user.');
    await db.transaction(() async {
      _requireOffline();
      final order = await _read(uuid);
      if (order == null || order.businessLabel(false) != 'Pending' ||
          !order.canUpdateLocalStatus) {
        throw StateError('Only pending orders can be updated. Completed and cancelled orders are final.');
      }
      // A never-submitted local order can be cancelled without contacting factory.
      // QR/verified orders are not remotely cancelled by this local action.
      final updated = status == 'cancelled' && order.state == 'pending'
          ? order.transition('cancelled') : order;
      await _put(FactoryOrder.fromJson({...updated.toJson(), 'local_status': status,
        'history': [...updated.history, {'state': 'local_$status', 'by': user,
          'at': DateTime.now().toUtc().toIso8601String()}]}));
    });
  }

  // Explicit mapping of offline billing-master items to real factory products.
  // Never silently infer identity from similar names or codes.
  Future<void> mapProducts(String uuid, Map<String, FactoryProduct> mapping) async {
    _requireAvailable();
    final verified = {for (final product in await products()) if (product.factoryVerified) product.key: product};
    await db.transaction(() async {
      _requireAvailable();
      final order = await _read(uuid);
      if (order == null || order.state != 'pending') throw StateError('Only never-submitted orders can be mapped.');
      final items = <FactoryOrderItem>[];
      for (final item in order.items) {
        final product = item.product.factoryVerified ? item.product : verified[mapping[item.product.key]?.key];
        if (product == null || !product.factoryVerified || product.serverId == null) throw StateError('Map all products to the factory catalog.');
        items.add(FactoryOrderItem(product: product, milli: item.milli, unit: item.unit));
      }
      await _put(FactoryOrder.fromJson({...order.toJson(),
        'items': items.map((e) => e.toJson()).toList(),
        'history': [...order.history, {'state': 'products_mapped', 'at': DateTime.now().toUtc().toIso8601String()}]}));
    });
  }
  Future<void> cancel(String uuid) async {
    _requireAvailable();
    await db.transaction(() async {
      _requireAvailable();
      final order = await _read(uuid);
      if (order == null || !order.canCancel) throw StateError('This order may already be sent. Verify with factory.');
      await _put(order.transition('cancelled'));
    });
  }
  Map<String, dynamic> _envelope(dynamic result) {
    if (result is! Map || result['success'] != true) throw const FormatException('Factory API did not confirm success.');
    return Map<String, dynamic>.from(result);
  }
  static const _remoteStatuses = {'pending','completed','sent','accepted','processing','dispatched','partially_delivered','delivered','cancelled'};
  Map<String, dynamic> _data(dynamic result) {
    final envelope = _envelope(result);
    return envelope['data'] is Map ? Map<String, dynamic>.from(envelope['data'] as Map) : envelope;
  }
  FactoryOrder _ack(FactoryOrder order, dynamic response) {
    final data = _data(response);
    final id = int.tryParse('${data['order_id']}');
    final status = '${data['status']}';
    final number = '${data['order_number'] ?? ''}'.trim();
    if (data['uuid'] != order.uuid || number.isEmpty ||
        int.tryParse('${data['location_id']}') != order.locationId || id == null || id <= 0 ||
        (order.serverId != null && order.serverId != id) || !_remoteStatuses.contains(status)) {
      throw const FormatException('Factory acknowledgment does not match the saved order.');
    }
    if (order.state == 'sent' && order.serverId == id && order.remoteStatus == status && order.serverNumber == number && order.error == null) return order;
    return FactoryOrder.fromJson({...order.transition('sent', serverId: id, remoteStatus: status).toJson(),
      'server_number': number, 'local_status': null});
  }

  // Proposed list contract: {success:true, data:{orders:[full order rows]}}.
  // Validate and merge inside one transaction. Missing rows never mean deletion.
  Future<Set<String>> refreshOrders() async {
    if (!online) return <String>{};
    final response = await _api.get(ApiEndpoints.factoryOrders,
        queryParameters: {'location_id': db.locationId}, isBackground: true);
    if (!online) return <String>{};
    final rows = _data(response)['orders'];
    if (rows is! List) throw const FormatException('Invalid factory order list.');
    final seen = <String>{};
    await db.transaction(() async {
      if (!online) return;
      for (final raw in rows) {
        final row = Map<String, dynamic>.from(raw as Map);
        final uuid = '${row['uuid'] ?? ''}';
        if (!RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$').hasMatch(uuid) ||
            !seen.add(uuid) || int.tryParse('${row['location_id']}') != db.locationId) {
          throw const FormatException('Invalid or duplicate factory order identity.');
        }
        await _mergeServerOrder(row);
      }
    });
    return seen;
  }

  Future<void> _mergeServerOrder(Map<String, dynamic> row) async {
    final uuid = '${row['uuid'] ?? ''}';
    if (!RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$').hasMatch(uuid) ||
        int.tryParse('${row['location_id']}') != db.locationId) {
      throw const FormatException('Invalid server order identity.');
    }
    final old = await _read(uuid);
    final rawItems = row['items'];
    if (rawItems is! List || rawItems.isEmpty) throw const FormatException('Missing order items.');
    final items = <FactoryOrderItem>[];
    for (final rawItem in rawItems) {
      final item = Map<String, dynamic>.from(rawItem as Map);
      final id = int.tryParse('${item['product_id']}');
      final name = '${item['product_name'] ?? item['name'] ?? ''}'.trim();
      final unit = '${item['unit']}';
      final milli = parseFactoryQuantity('${item['quantity']}', unit);
      if (id == null || id <= 0 || name.isEmpty || milli == null) throw const FormatException('Invalid server order item.');
      items.add(FactoryOrderItem(product: FactoryProduct(key: 'factory:$id', name: name,
          code: '${item['product_code'] ?? ''}', serverId: id, factoryVerified: true), milli: milli, unit: unit));
    }
    final date = DateTime.tryParse('${row['order_date'] ?? row['created_at']}');
    if (date == null) throw const FormatException('Invalid server order date.');
    final base = FactoryOrder(uuid: uuid, number: old?.number ?? 'SERVER-$uuid', locationId: db.locationId!,
        locationName: '${row['location_name'] ?? old?.locationName ?? 'Location ${db.locationId}'}',
        userName: '${row['user_name'] ?? old?.userName ?? ''}', userId: int.tryParse('${row['user_id']}') ?? old?.userId,
        createdAt: date, items: items, remarks: '${row['remarks'] ?? ''}',
        state: old?.state ?? 'verify', serverId: old?.serverId, remoteStatus: old?.remoteStatus,
        serverNumber: old?.serverNumber, submissionType: old?.submissionType ?? '${row['submission_type'] ?? 'online'}',
        history: old?.history ?? const [], error: old?.error);
    final ack = _ack(base, {'success': true, 'data': row});
    await _put(ack);
  }

  /// Each order is independent. Unknown POST outcomes are never blindly retried.
  /// Placeholder API is disabled until its real contract/idempotency is verified.
  Future<void> sync({String? preferredUuid}) async {
    if (!online || _busy) return;
    _busy = true;
    try {
      // A mode switch or logout may have prevented recording an acknowledgment.
      await recover();
      // Reconcile before POST to prevent resending a QR/previously received order.
      // A failed list request must not prevent new, never-exposed UUIDs from being sent.
      // QR and interrupted orders remain verify-only regardless of list availability.
      Object? listError;
      var matched = <String>{};
      if (preferredUuid == null) {
        try { matched = await refreshOrders(); } catch (error) { listError = error; }
      }
      final orders = (await _all()).where((o) => preferredUuid == null || o.uuid == preferredUuid).toList();
      // Direct confirmation handles only the selected order. Background work handles the rest.
      orders.sort((a, b) {
        if (a.uuid == b.uuid) return 0;
        if (a.uuid == preferredUuid) return -1;
        if (b.uuid == preferredUuid) return 1;
        final ap = a.state == 'pending' ? 0 : 1;
        final bp = b.state == 'pending' ? 0 : 1;
        return ap == bp ? a.createdAt.compareTo(b.createdAt) : ap.compareTo(bp);
      });
      for (final order in orders) {
        if (!online) break;
        if (matched.contains(order.uuid)) continue;
        if (order.hiddenQr || order.state == 'qr_unverified' || order.state == 'verify' || (order.state == 'sent' && !['completed','delivered','cancelled'].contains(order.remoteStatus))) {
          try {
            final response = await _api.get(ApiEndpoints.factoryOrderStatus(order.uuid),
                queryParameters: {'location_id': order.locationId}, isBackground: true);
            if (!online) break;
            final acknowledged = _ack(order, response);
            if (order.state != 'sent') {
              // A status match alone is insufficient to display the original items.
              final details = _data(await _api.get(ApiEndpoints.factoryOrderDetails(acknowledged.serverId!),
                  queryParameters: {'location_id': order.locationId}, isBackground: true));
              if (details['uuid'] != order.uuid || int.tryParse('${details['order_id']}') != acknowledged.serverId) {
                throw const FormatException('Server order details do not match UUID.');
              }
              if (online) await db.transaction(() async { if (online) await _mergeServerOrder(details); });
            } else if (!identical(acknowledged, order) && online) {
              await _put(acknowledged);
            }
          } catch (_) { /* Keep previous state; no fabricated acknowledgment. */ }
          continue;
        }
        if (order.state != 'pending' || order.submissionType == 'qr') continue;
        // Never send unverified product IDs, or orders without real employee ID.
        if (order.userId == null || order.items.any((i) => !i.product.factoryVerified || (i.product.serverId ?? 0) <= 0)) continue;
        final claimed = await db.transaction(() async {
          if (!online) return false;
          final current = await _read(order.uuid);
          if (current?.state != 'pending' || jsonEncode(current!.toJson()) != jsonEncode(order.toJson())) return false;
          await _put(order.transition('sending'));
          return true;
        });
        if (!claimed) continue;
        try {
          final response = await _api.post(ApiEndpoints.factoryCreateOrder,
              body: order.toApiJson(), idempotencyKey: order.uuid, isBackground: true);
          if (online) await _put(_ack((await _read(order.uuid)) ?? order, response));
        } catch (_) {
          if (online) await _put(((await _read(order.uuid)) ?? order).transition('verify', error: 'Submission not confirmed. Verify with factory before retry.'));
        }
      }
      if (listError != null && online) throw listError;
    } finally { _busy = false; }
  }
}
