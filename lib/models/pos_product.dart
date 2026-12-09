
import '../core/database/app_database.dart' as db;

class POSProduct {
  const POSProduct({
    required this.id,
    required this.name,
    required this.price,
    this.itemNo = '',
    this.uuid = '',
    this.serverId,
    this.sortOrder = 0,
    this.isDeleted = false,
    this.createdAt,
    this.updatedAt,
  });

  // ====================================================
  // PRODUCT PROPERTIES
  // ====================================================

  final int id;
  final String itemNo;
  final String name;
  final double price;

  // LOCAL AND SERVER IDENTIFICATION

  final String uuid;
  final int? serverId;

  // PRODUCT MANAGEMENT

  final int sortOrder;
  final bool isDeleted;

  // TIMESTAMPS

  final DateTime? createdAt;
  final DateTime? updatedAt;

  // ====================================================
  // GETTERS
  // ====================================================

  bool get isSynced =>
      serverId != null && serverId! > 0;

  bool get isActive => !isDeleted;

  bool get hasUuid => uuid.trim().isNotEmpty;

  bool get hasItemNo => itemNo.trim().isNotEmpty;

  int? get itemId => serverId;

  double get mrp => price;

  String get formattedPrice =>
      price.toStringAsFixed(2);

  String get displayItemNo =>
      hasItemNo ? itemNo : '—';

  // ====================================================
  // DRIFT DATABASE TO MODEL
  // ====================================================

  factory POSProduct.fromDatabase(db.Product product) {
    return POSProduct(
      id: product.id,
      uuid: product.uuid,
      serverId: product.serverId,
      itemNo: product.itemNo ?? '',
      name: product.name,
      price: product.price,
      sortOrder: product.sortOrder,
      isDeleted: product.isDeleted,
      createdAt: product.createdAt,
      updatedAt: product.updatedAt,
    );
  }

  // ====================================================
  // LIVE SERVER JSON TO MODEL
  // ====================================================

  factory POSProduct.fromJson(
      Map<String, dynamic> json, {
        int localId = 0,
      }) {
    return POSProduct(
      id: localId,

      uuid: json['uuid']?.toString() ?? '',

      serverId: _toNullableInt(
        json['ItemId'] ??
            json['itemId'] ??
            json['server_id'] ??
            json['id'],
      ),

      itemNo: (
          json['ItemNo'] ??
              json['itemNo'] ??
              json['item_no'] ??
              ''
      ).toString().trim(),

      name: (
          json['Name'] ??
              json['name'] ??
              ''
      ).toString().trim(),

      price: _toDouble(
        json['MRP'] ??
            json['mrp'] ??
            json['price'],
      ),

      sortOrder: _toInt(
        json['sort_order'],
      ),

      isDeleted: _toBool(
        json['is_deleted'],
      ),

      createdAt: _toDateTime(
        json['CreateDate'] ??
            json['created_at'],
      ),

      updatedAt: _toDateTime(
        json['UpdateDate'] ??
            json['updated_at'],
      ),
    );
  }

  // ====================================================
  // MODEL TO LOCAL JSON
  // ====================================================

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'uuid': uuid,
      'server_id': serverId,
      'item_no': itemNo,
      'name': name,
      'price': price,
      'sort_order': sortOrder,
      'is_deleted': isDeleted,
      'created_at': createdAt?.toIso8601String(),
      'updated_at': updatedAt?.toIso8601String(),
    };
  }

  // ====================================================
  // ADD ITEM API REQUEST
  // ====================================================

  Map<String, dynamic> toAddItemJson({
    required int locationId,
  }) {
    if (locationId <= 0) {
      throw ArgumentError('Invalid LocationId.');
    }

    _validateItem();

    return {
      'itemNo': itemNo.trim(),
      'name': name.trim(),
      'mrp': price,
      'locationId': locationId,
    };
  }

  // ====================================================
  // EDIT ITEM API REQUEST
  // ====================================================

  Map<String, dynamic> toEditItemJson({
    required int userById,
  }) {
    if (!isSynced) {
      throw StateError('Server ItemId is missing.');
    }

    if (userById <= 0) {
      throw ArgumentError('Invalid UserById.');
    }

    _validateItem();

    return {
      'itemId': serverId,
      'itemNo': itemNo.trim(),
      'name': name.trim(),
      'mrp': price,
      'userById': userById,
    };
  }

  // ====================================================
  // LEGACY API PAYLOAD
  // Retained for existing code compatibility.
  // ====================================================

  Map<String, dynamic> toApiJson() {
    return {
      'uuid': uuid,
      'name': name,
      'price': price,
      'sort_order': sortOrder,
    };
  }

  // ====================================================
  // ITEM VALIDATION
  // ====================================================

  void _validateItem() {
    if (itemNo.trim().isEmpty) {
      throw ArgumentError('Item No is required.');
    }

    if (name.trim().isEmpty) {
      throw ArgumentError('Item name is required.');
    }

    if (!price.isFinite || price <= 0) {
      throw ArgumentError(
        'MRP must be greater than zero.',
      );
    }
  }

  // ====================================================
  // COPY WITH
  // ====================================================

  POSProduct copyWith({
    int? id,
    String? itemNo,
    String? uuid,
    int? serverId,
    String? name,
    double? price,
    int? sortOrder,
    bool? isDeleted,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return POSProduct(
      id: id ?? this.id,
      itemNo: itemNo ?? this.itemNo,
      uuid: uuid ?? this.uuid,
      serverId: serverId ?? this.serverId,
      name: name ?? this.name,
      price: price ?? this.price,
      sortOrder: sortOrder ?? this.sortOrder,
      isDeleted: isDeleted ?? this.isDeleted,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  // ====================================================
  // SAFE JSON CONVERSIONS
  // ====================================================

  static int _toInt(dynamic value) {
    return _toNullableInt(value) ?? 0;
  }

  static int? _toNullableInt(dynamic value) {
    if (value == null) return null;

    if (value is int) return value;

    return int.tryParse(value.toString());
  }

  static double _toDouble(dynamic value) {
    if (value is num) return value.toDouble();

    return double.tryParse(
      value?.toString() ?? '',
    ) ?? 0.0;
  }

  static bool _toBool(dynamic value) {
    return value == true ||
        value == 1 ||
        value == '1' ||
        value?.toString().toLowerCase() == 'true';
  }

  static DateTime? _toDateTime(dynamic value) {
    if (value is DateTime) return value;

    if (value == null) return null;

    return DateTime.tryParse(value.toString());
  }

  @override
  String toString() {
    return 'POSProduct('
        'id: $id, '
        'itemNo: $itemNo, '
        'uuid: $uuid, '
        'serverId: $serverId, '
        'name: $name, '
        'price: $price)';
  }
}
