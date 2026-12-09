// Factory quantities use integer thousandths, independent of billing quantities.
const factoryUnits = <String, String>{
  'LTR': 'Litre', 'ML': 'ML', 'KG': 'KG', 'GRAM': 'Gram',
  'BOTTLE': 'Bottle', 'PACKET': 'Packet', 'CAN': 'Can', 'BOX': 'Box',
};
const wholeFactoryUnits = {'BOTTLE', 'PACKET', 'CAN', 'BOX'};

int? parseFactoryQuantity(String text, String unit) {
  if (!factoryUnits.containsKey(unit)) return null;
  final value = text.trim();
  if (!RegExp(r'^\d{1,7}(\.\d{1,3})?$').hasMatch(value)) return null;
  final parts = value.split('.');
  final milli = int.parse(parts.first) * 1000 +
      (parts.length == 2 ? int.parse(parts[1].padRight(3, '0')) : 0);
  if (milli <= 0 || milli > 9999999999 ||
      (wholeFactoryUnits.contains(unit) && milli % 1000 != 0)) return null;
  return milli;
}

String formatFactoryQuantity(int milli) =>
    (milli / 1000).toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');

class FactoryProduct {
  const FactoryProduct({required this.key, required this.name,
    required this.code, this.serverId, required this.factoryVerified});
  final String key, name, code;
  final int? serverId;
  final bool factoryVerified;
  factory FactoryProduct.fromJson(Map<String, dynamic> j) => FactoryProduct(
      key: j['key'] as String, name: j['name'] as String, code: j['code'] as String,
      serverId: j['server_id'] as int?, factoryVerified: j['factory_verified'] == true);
  Map<String, dynamic> toJson() => {'key': key, 'name': name, 'code': code,
    'server_id': serverId, 'factory_verified': factoryVerified};
}

class FactoryOrderItem {
  const FactoryOrderItem({required this.product, required this.milli, required this.unit});
  final FactoryProduct product;
  final int milli;
  final String unit;
  String get quantity => formatFactoryQuantity(milli);
  String get unitLabel => factoryUnits[unit] ?? unit;
  FactoryOrderItem withQuantity(int value) => FactoryOrderItem(product: product, milli: value, unit: unit);
  factory FactoryOrderItem.fromJson(Map<String, dynamic> j) => FactoryOrderItem(
      product: FactoryProduct.fromJson(Map<String, dynamic>.from(j['product'] as Map)),
      milli: j['milli'] as int, unit: j['unit'] as String);
  Map<String, dynamic> toJson() => {'product': product.toJson(), 'milli': milli, 'unit': unit};
  Map<String, dynamic> toApiJson() => {'product_id': product.serverId,
    'product_code': product.code, 'quantity': milli / 1000, 'unit': unit};
}

class FactoryOrder {
  const FactoryOrder({required this.uuid, required this.number, required this.locationId,
    required this.locationName, required this.userName, required this.userId,
    required this.createdAt, required this.items, required this.remarks,
    required this.state, this.serverId, this.error, this.remoteStatus, this.history = const [], this.localStatus, this.serverNumber, this.submissionType = 'local', this.qrUrl});
  final String uuid, number, locationName, userName, remarks, state;
  final int locationId;
  final int? userId, serverId;
  final DateTime createdAt;
  final List<FactoryOrderItem> items;
  final String? error, remoteStatus, localStatus, serverNumber, qrUrl;
  final String submissionType;
  bool get hiddenQr => state == 'qr_open' || state == 'qr_cancelled';
  // Only a pending, visible order can be manually updated offline.
  // Completed/cancelled are terminal local statuses until server reconciliation.
  bool get canUpdateLocalStatus => !hiddenQr && !editable &&
      state != 'cancelled' && businessLabel(false) == 'Pending';
  String get displayNumber => serverNumber ?? number;
  String get businessStatus => state == 'cancelled' ? 'cancelled' :
  remoteStatus == 'cancelled' ? 'cancelled' :
  ['completed','delivered'].contains(remoteStatus) ? 'completed' : 'pending';
  String businessLabel(bool online) {
    if (editable) return 'Draft';
    final status = online ? businessStatus : localStatus ?? businessStatus;
    return status == 'completed' ? 'Completed' : status == 'cancelled' ? 'Cancelled' : 'Pending';
  }
  final List<Map<String, dynamic>> history;
  bool get editable => state == 'draft';
  bool get canCancel => state == 'draft' ||
      (state == 'pending' && canUpdateLocalStatus);
  String get statusLabel => switch (state) {
    'draft' => 'Draft', 'pending' => 'Pending Sync', 'sending' => 'Sending',
    'qr_open' => 'QR awaiting confirmation', 'qr_cancelled' => 'QR cancelled locally',
    'qr_unverified' => 'QR submitted • Awaiting verification', 'verify' => 'Verification Required', 'sent' => remoteStatus == null ? 'Sent' :
    (const {'pending':'Pending','completed':'Completed','sent':'Sent','accepted':'Accepted','processing':'Processing','dispatched':'Dispatched','partially_delivered':'Partially Delivered','delivered':'Delivered','cancelled':'Cancelled'}[remoteStatus] ?? 'Sent'),
    'cancelled' => 'Cancelled', 'failed' => 'Needs Review', _ => state,
  };
  Map<String, int> get totals {
    final result = <String, int>{};
    for (final item in items) { result.update(item.unit, (v) => v + item.milli, ifAbsent: () => item.milli); }
    return result;
  }
  String get summary => totals.entries.map((e) => '${formatFactoryQuantity(e.value)} ${factoryUnits[e.key] ?? e.key}').join(' • ');
  factory FactoryOrder.fromJson(Map<String, dynamic> j) => FactoryOrder(
      uuid: j['uuid'] as String, number: j['number'] as String, locationId: j['location_id'] as int,
      locationName: j['location_name'] as String, userName: j['user_name'] as String,
      userId: j['user_id'] as int?, createdAt: DateTime.parse(j['created_at'] as String),
      items: (j['items'] as List).map((e) => FactoryOrderItem.fromJson(Map<String, dynamic>.from(e as Map))).toList(),
      remarks: j['remarks'] as String? ?? '', state: j['state'] as String,
      serverId: j['server_id'] as int?, error: j['error'] as String?, remoteStatus: j['remote_status'] as String?,
      localStatus: j['local_status'] as String?, serverNumber: j['server_number'] as String?,
      submissionType: j['submission_type'] as String? ?? 'local', qrUrl: j['qr_url'] as String?,
      history: (j['history'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList());
  Map<String, dynamic> toJson() => {'uuid': uuid, 'number': number, 'location_id': locationId,
    'location_name': locationName, 'user_name': userName, 'user_id': userId,
    'created_at': createdAt.toUtc().toIso8601String(), 'items': items.map((e) => e.toJson()).toList(),
    'remarks': remarks, 'state': state, 'server_id': serverId, 'error': error,
    'remote_status': remoteStatus, 'history': history, 'local_status': localStatus,
    'server_number': serverNumber, 'submission_type': submissionType, 'qr_url': qrUrl};
  Map<String, dynamic> toApiJson() => {'uuid': uuid, 'order_number': number,
    'location_id': locationId, 'user_id': userId, 'order_date': createdAt.toUtc().toIso8601String(),
    'remarks': remarks, 'submission_type': submissionType, 'items': items.map((e) => e.toApiJson()).toList()};
  FactoryOrder transition(String next, {String? error, int? serverId, String? remoteStatus}) =>
      FactoryOrder.fromJson({...toJson(), 'state': next, 'error': error,
        'server_id': serverId ?? this.serverId, 'remote_status': remoteStatus ?? this.remoteStatus,
        'history': [...history, {'state': next, 'at': DateTime.now().toUtc().toIso8601String(), if (error != null) 'message': error}]});
}
