import '../core/database/app_database.dart' as db;
import '../core/sync/sync_status.dart';

import 'pos_product.dart';

// ======================================================
// PAYMENT STATUS
// ======================================================

class BillPaymentStatus {
  BillPaymentStatus._();

  static const String paid = 'paid';
  static const String unpaid = 'unpaid';
  static const String unsettled = 'unsettled';
}

// ======================================================
// BILL LINE MODEL
// ======================================================

class POSBillLine {
  const POSBillLine(
      this.product,
      this.qty, {
        this.id,
        this.billId,
        this.savedTotal,
        this.itemVariant = '',
      });

  final POSProduct product;
  final int qty;

  final int? id;
  final int? billId;

  final double? savedTotal;
  final String itemVariant;

  // ====================================================
  // GETTERS
  // ====================================================

  int get productId => product.id;

  String get productName => product.name;

  String get displayProductName => itemVariant.trim().isEmpty
      ? product.name
      : '${product.name} (${itemVariant.trim()})';

  double get price => product.price;

  double get rate => product.price;

  int get quantity => qty;

  double get total =>
      savedTotal ?? (product.price * qty);

  // ====================================================
  // DRIFT DATABASE TO MODEL
  // ====================================================

  factory POSBillLine.fromDatabase(
      db.BillItem item,
      ) {
    return POSBillLine(
      POSProduct(
        id: item.productId,
        name: item.productName,
        price: item.price,
      ),
      item.quantity,
      id: item.id,
      billId: item.billId,
      savedTotal: item.total,
    );
  }

  // ====================================================
  // SERVER JSON TO MODEL
  // ====================================================

  factory POSBillLine.fromJson(
    Map<String, dynamic> json, {
    String legacyVariant = '',
  }) {
    final productData = json['product'];

    final productMap =
    productData is Map<String, dynamic>
        ? productData
        : <String, dynamic>{};

    final price = _toDouble(
      json['price'] ??
          json['rate'] ??
          productMap['price'],
    );

    final quantity = _toInt(
      json['quantity'] ?? json['qty'],
    );

    return POSBillLine(
      POSProduct(
        id: _toInt(json['local_product_id'] ??
            (json.containsKey('server_product_id') ? json['product_id'] : null)),
        uuid: json['product_uuid']?.toString() ??
            productMap['uuid']?.toString() ??
            '',
        serverId: _toNullableInt(
          json.containsKey('server_product_id')
              ? json['server_product_id']
              : json['product_id'] ?? productMap['server_id'] ?? productMap['id'],
        ),
        itemNo: json['item_no']?.toString() ?? productMap['item_no']?.toString() ?? '',
        name: json['product_name']?.toString() ??
            productMap['name']?.toString() ??
            json['name']?.toString() ??
            '',
        price: price,
      ),
      quantity,
      itemVariant: (json['itemVariant'] ?? json['ItemVariant'] ?? legacyVariant).toString(),
      savedTotal: json['total'] == null
          ? null
          : _toDouble(json['total']),
    );
  }

  // ====================================================
  // LOCAL JSON
  // ====================================================

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'bill_id': billId,
      'product_id': product.id,
      'product_uuid': product.uuid,
      'server_product_id': product.serverId,
      'product_name': product.name,
      'item_no': product.itemNo,
      'itemVariant': itemVariant,
      'price': product.price,
      'quantity': qty,
      'total': total,
    };
  }

  POSBillLine copyWith({
    POSProduct? product,
    int? qty,
    int? id,
    int? billId,
    String? itemVariant,
  }) {
    return POSBillLine(
      product ?? this.product,
      qty ?? this.qty,
      id: id ?? this.id,
      billId: billId ?? this.billId,
      itemVariant: itemVariant ?? this.itemVariant,
      savedTotal: product == null && qty == null
          ? savedTotal
          : null,
    );
  }
}

// ======================================================
// MAIN BILL MODEL
// ======================================================

class POSBill {
  static const List<String> tasteOptions = [
    '(2/3)', '(2/4)', 'Extra Sugar', 'No Ice', 'No ice cream',
    'no pulp', 'no sugar', 'no tuti-futi', 'one/two(1/2)',
    'parcel', 'plain', 'regular', 'with ice cream',
  ];

  // Server CreateDate is authoritative for downloaded/acknowledged bills.
  DateTime get displayOutTime => serverCreateDate ?? outTime ?? date;

  const POSBill({
    required this.number,
    required this.table,
    required this.customer,
    required this.payment,
    required this.date,
    required this.lines,
    required this.subtotal,
    required this.tax,
    required this.total,
    required this.taxRate,
    this.id,
    this.uuid = '',
    this.serverId,
    this.paymentStatus,
    this.syncStatus = 'pending',
    this.createdAt,
    this.cashAmount,
    this.onlineAmount,
    this.inTime,
    this.outTime,
    this.paymentModeId,
    this.itemVariant = '',
    this.userById,
    this.locationId,
    this.locationName,
    this.userName,
    this.serverCreateDate,
  });

  // ====================================================
  // EXISTING BILL PROPERTIES
  // ====================================================

  final int number;

  final String table;
  final String customer;
  final String payment;
  final int? paymentModeId;
  // Legacy bill-level variant retained only for old local snapshots.
  // New billing stores ItemVariant on each POSBillLine.
  final String itemVariant;
  final int? userById;
  final int? locationId;
  final String? locationName;
  final String? userName;
  final DateTime? serverCreateDate;
  // Null means a legacy or non-split payment has no stored breakdown.
  final double? cashAmount;
  final double? onlineAmount;
  final DateTime? inTime;
  final DateTime? outTime;

  static const String mixedPayment = 'online/cash';
  static bool isMixedMethod(String payment) =>
      payment.trim().toLowerCase() == mixedPayment;
  bool get isMixedPayment => isMixedMethod(payment);
  bool get hasPaymentSplit => cashAmount != null && onlineAmount != null;

  // Compare currency at the same two-decimal precision as the receipt.
  bool get hasValidPaymentSplit {
    if (!hasPaymentSplit || !total.isFinite ||
        !cashAmount!.isFinite || !onlineAmount!.isFinite ||
        cashAmount! <= 0 || onlineAmount! <= 0) return false;
    final cashPaise = (cashAmount! * 100).round();
    final onlinePaise = (onlineAmount! * 100).round();
    return cashPaise > 0 && onlinePaise > 0 &&
        (cashAmount! * 100 - cashPaise).abs() < 0.000001 &&
        (onlineAmount! * 100 - onlinePaise).abs() < 0.000001 &&
        cashPaise + onlinePaise == (total * 100).round();
  }

  final DateTime date;

  final List<POSBillLine> lines;

  final double subtotal;
  final double tax;
  final double total;
  final double taxRate;

  // ====================================================
  // NEW DATABASE / API PROPERTIES
  // ====================================================

  final int? id;
  final String uuid;
  final int? serverId;

  final String? paymentStatus;
  final String syncStatus;

  final DateTime? createdAt;

  // ====================================================
  // BILL GETTERS
  // ====================================================

  int get totalQty => lines.fold<int>(
    0,
        (sum, line) => sum + line.qty,
  );

  int get itemCount => lines.length;

  double get grandTotal => total;

  // The server assigns isBillId only after the POST commits. Preserve number
  // as the immutable local invoice/KOT reference, never as a server identity.
  bool get hasServerBillId => (serverId ?? 0) > 0;
  String get invoiceNumber => (hasServerBillId ? serverId! : number).toString();
  String get invoiceLabel => hasServerBillId ? 'INV-$invoiceNumber' : 'LOCAL-$number';
  bool get hasSeparateLocalReference => hasServerBillId && serverId != number &&
      uuid.isNotEmpty && !uuid.startsWith('remote-bill-');

  String get tableName => table;

  String get customerName => customer;
  // Older records use Guest as an automatic placeholder.
  bool get hasCustomerName => customer.trim().isNotEmpty &&
      customer.trim().toLowerCase() != 'guest';

  String get paymentMethod => payment;

  DateTime get billDate => date;

  List<POSBillLine> get items => lines;

  // ====================================================
  // PAYMENT STATUS
  // ====================================================

  String get effectivePaymentStatus {
    final status = paymentStatus
        ?.trim()
        .toLowerCase();

    if (status != null && status.isNotEmpty) {
      return status;
    }

    final method = payment.trim().toLowerCase();

    if (method == 'unsettled' ||
        method == 'unpaid' ||
        method == 'pending') {
      return BillPaymentStatus.unsettled;
    }

    return BillPaymentStatus.paid;
  }

  bool get isPaid =>
      effectivePaymentStatus ==
          BillPaymentStatus.paid;

  bool get isUnsettled =>
      effectivePaymentStatus ==
          BillPaymentStatus.unsettled ||
          effectivePaymentStatus ==
              BillPaymentStatus.unpaid ||
          effectivePaymentStatus == 'pending';

  // ====================================================
  // SYNC STATUS
  // ====================================================

  bool get isSynced =>
      syncStatus == SyncStatus.synced.value;

  bool get isPending =>
      syncStatus == SyncStatus.pending.value;

  bool get isSyncing =>
      syncStatus == SyncStatus.inProgress.value;

  bool get isFailed =>
      syncStatus == SyncStatus.failed.value;

  // ====================================================
  // DRIFT DATABASE TO MODEL
  // ====================================================

  factory POSBill.fromDatabase(
      db.Bill bill,
      List<db.BillItem> billItems, {Map<String,dynamic>? metadata}) {
    return POSBill(
      id: bill.id,
      paymentModeId: _toNullableInt(metadata?['paymentModeId']),
      userById: _toNullableInt(metadata?['userById']),
      locationId: _toNullableInt(metadata?['locationId']),
      locationName: metadata?['locationName']?.toString(),
      userName: metadata?['userName']?.toString(),
      serverCreateDate: _toDateTime(metadata?['serverCreateDate']),
      itemVariant: metadata?['itemVariant']?.toString() ?? '',
      uuid: bill.uuid,
      serverId: bill.serverId,
      number: bill.number,
      table: bill.billTableName,
      customer: bill.customer,
      payment: bill.payment,
      cashAmount: bill.cashAmount,
      onlineAmount: bill.onlineAmount,
      inTime: bill.inTime,
      outTime: bill.outTime,
      paymentStatus: bill.paymentStatus,
      date: bill.billDate,
      lines: List.unmodifiable(
        billItems.map(
              (item) {
            final line = POSBillLine.fromDatabase(item);
            final entries = metadata?['items'];
            final index = billItems.indexOf(item);
            if (entries is List && index < entries.length && entries[index] is Map) {
              final m = entries[index] as Map;
              return POSBillLine(line.product.copyWith(serverId: _toNullableInt(m['itemId']), itemNo: m['itemNo']?.toString() ?? ''),line.qty,id:line.id,billId:line.billId,savedTotal:line.savedTotal,
                itemVariant: (m['itemVariant'] ?? metadata?['itemVariant'] ?? '').toString());
            }
            return line.copyWith(itemVariant: metadata?['itemVariant']?.toString() ?? '');
          },
        ),
      ),
      subtotal: bill.subtotal,
      tax: bill.tax,
      total: bill.total,
      taxRate: bill.taxRate,
      syncStatus: bill.syncStatus,
      createdAt: bill.createdAt,
    );
  }

  // ====================================================
  // SERVER JSON TO MODEL
  // ====================================================

  factory POSBill.fromJson(
      Map<String, dynamic> json, {
        int? localId,
      }) {
    if (json.containsKey('isBillId')) {
      final raw = json['Items'];
      if (raw is! List || raw.isEmpty) throw const FormatException('Missing bill items.');
      final lines = raw.map((row) {
        if (row is! Map) throw const FormatException('Invalid bill item.');
        final id = _toInt(row['ItemId']), qty = _toInt(row['Quantity']);
        final mrp = _toNullableDouble(row['MRP']);
        if(id<=0 || qty<=0 || mrp==null || !mrp.isFinite || mrp<0) throw const FormatException('Invalid item values.');
        return POSBillLine(POSProduct(id: 0, serverId:id, itemNo: '${row['ItemNo']??''}', name:'${row['ItemName']??''}',price:mrp),qty,
          itemVariant: (row['ItemVariant'] ?? json['ItemVariant'] ?? '').toString());
      }).toList();
      final stamp = '${json['CreateDate']}'.trim();

      final hasTimezone = RegExp(
        r'(Z|[+-]\d{2}:\d{2})$',
        caseSensitive: false,
      ).hasMatch(stamp);

      final date = DateTime.tryParse(
        hasTimezone ? stamp : '${stamp}Z',
      )?.toLocal();
      final gst=_toNullableDouble(json['GSTAmount']), total=_toNullableDouble(json['TotalAmount']), rate=_toNullableDouble(json['GSTRate']);
      final id=_toInt(json['isBillId']);
      final mode=_toInt(json['PaymentModeId']);
      if(id<=0 || mode<=0 || date==null || gst==null || total==null || rate==null || [gst,total,rate].any((v)=>!v.isFinite || v<0)) throw const FormatException('Invalid bill response.');
      final name='${json['PaymentModeName']??''}'.trim();
      if(name.isEmpty) throw const FormatException('Missing payment name.');
      return POSBill(id:localId,serverId:id,number:id,uuid:'remote-bill-${json['LocationId']}-$id',table:'${json['TokenNo']??''}',customer:'${json['CustomerName']??''}',payment:name,paymentModeId:mode,userById:_toNullableInt(json['UserById']),locationId:_toNullableInt(json['LocationId']),locationName:json['LocationName']?.toString(),userName:json['UserName']?.toString(),serverCreateDate:date.toLocal(),paymentStatus:'unknown',itemVariant:'${json['ItemVariant']??''}',date:date.toLocal(),outTime:date.toLocal(),lines:List.unmodifiable(lines),subtotal:lines.fold<double>(0,(a,l)=>a+l.total),tax:gst,total:total,taxRate:rate/100,syncStatus:SyncStatus.synced.value,createdAt:date.toLocal());
    }
    final rawItems = json['items'] ?? json['lines'];

    final items = <POSBillLine>[];

    if (rawItems is List) {
      for (final item in rawItems) {
        if (item is! Map<String, dynamic>) {
          throw const FormatException('Invalid bill item received from server.');
        }
        items.add(POSBillLine.fromJson(item, legacyVariant: json['itemVariant']?.toString() ?? ''));
      }
    }

    final billDate = _toDateTime(
      json['bill_date'] ?? json['date'],
    );

    if (billDate == null) {
      throw const FormatException(
        'Invalid bill date received from server.',
      );
    }

    final localSnapshot = json.containsKey('server_id');
    return POSBill(
      id: localId ?? (localSnapshot ? _toNullableInt(json['id']) : null),
      uuid: json['uuid']?.toString() ?? '',
      // Never interpret a SQLite row ID as an assigned server bill ID.
      serverId: _toNullableInt(localSnapshot ? json['server_id'] : json['id']),
      number: _toInt(
        json['number'] ?? json['invoice_number'],
      ),
      table: json['table_name']?.toString() ??
          json['table']?.toString() ??
          '',
      customer:
      json['customer']?.toString() ?? 'Guest',
      paymentModeId: _toNullableInt(json['paymentModeId']),
      itemVariant: json['itemVariant']?.toString() ?? '',
      userById: _toNullableInt(json['userById']),
      locationId: _toNullableInt(json['locationId']),
      locationName: json['locationName']?.toString(),
      userName: json['userName']?.toString(),
      serverCreateDate: _toDateTime(json['serverCreateDate']),
      payment: json['payment']?.toString() ??
          json['payment_method']?.toString() ??
          'Cash',
      cashAmount: _toNullableDouble(json['cash_amount']),
      onlineAmount: _toNullableDouble(json['online_amount']),
      inTime: _toDateTime(json['in_time']),
      outTime: _toDateTime(json['out_time']),
      paymentStatus:
      json['payment_status']?.toString(),
      date: billDate,
      lines: List.unmodifiable(items),
      subtotal: _toDouble(json['subtotal']),
      tax: _toDouble(json['tax']),
      total: _toDouble(
        json['total'] ?? json['grand_total'],
      ),
      taxRate: _toDouble(json['tax_rate']),
      syncStatus: SyncStatus.synced.value,
      createdAt: _toDateTime(json['created_at']),
    );
  }

  // ====================================================
  // LOCAL JSON
  // ====================================================

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'uuid': uuid,
      'server_id': serverId,
      'number': number,
      'table_name': table,
      'customer': customer,
      'payment': payment,
      'paymentModeId': paymentModeId,
      'itemVariant': itemVariant,
      'userById': userById,
      'locationId': locationId,
      'locationName': locationName,
      'userName': userName,
      'serverCreateDate': serverCreateDate?.toIso8601String(),
      'cash_amount': cashAmount,
      'online_amount': onlineAmount,
      'in_time': inTime?.toIso8601String(),
      'out_time': outTime?.toIso8601String(),
      'payment_status': effectivePaymentStatus,
      'bill_date': date.toIso8601String(),
      'subtotal': subtotal,
      'tax': tax,
      'total': total,
      'tax_rate': taxRate,
      'sync_status': syncStatus,
      'created_at': createdAt?.toIso8601String(),
      'items': lines.map(
            (line) => line.toJson(),
      ).toList(),
    };
  }

  // ====================================================
  // COPY WITH
  // ====================================================

  POSBill copyWith({
    int? id,
    String? uuid,
    int? serverId,
    int? paymentModeId,
    String? itemVariant,
    int? userById,
    int? locationId,
    String? locationName,
    String? userName,
    DateTime? serverCreateDate,
    int? number,
    String? table,
    String? customer,
    String? payment,
    String? paymentStatus,
    double? cashAmount,
    double? onlineAmount,
    DateTime? inTime,
    DateTime? outTime,
    DateTime? date,
    List<POSBillLine>? lines,
    double? subtotal,
    double? tax,
    double? total,
    double? taxRate,
    String? syncStatus,
    DateTime? createdAt,
  }) {
    return POSBill(
      id: id ?? this.id,
      uuid: uuid ?? this.uuid,
      serverId: serverId ?? this.serverId,
      paymentModeId: paymentModeId ?? this.paymentModeId,
      itemVariant: itemVariant ?? this.itemVariant,
      userById: userById ?? this.userById,
      locationId: locationId ?? this.locationId,
      locationName: locationName ?? this.locationName,
      userName: userName ?? this.userName,
      serverCreateDate: serverCreateDate ?? this.serverCreateDate,
      number: number ?? this.number,
      table: table ?? this.table,
      customer: customer ?? this.customer,
      payment: payment ?? this.payment,
      cashAmount: cashAmount ?? (payment == null || payment == this.payment ? this.cashAmount : null),
      onlineAmount: onlineAmount ?? (payment == null || payment == this.payment ? this.onlineAmount : null),
      inTime: inTime ?? this.inTime,
      outTime: outTime ?? this.outTime,
      paymentStatus: paymentStatus ??
          (payment == null || payment == this.payment
              ? this.paymentStatus
              : null),
      date: date ?? this.date,
      lines: List.unmodifiable(
        lines ?? this.lines,
      ),
      subtotal: subtotal ?? this.subtotal,
      tax: tax ?? this.tax,
      total: total ?? this.total,
      taxRate: taxRate ?? this.taxRate,
      syncStatus: syncStatus ?? this.syncStatus,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  @override
  String toString() {
    return 'POSBill('
        'number: $number, '
        'table: $table, '
        'total: $total, '
        'payment: $payment, '
        'syncStatus: $syncStatus)';
  }
}

// ======================================================
// SAFE JSON CONVERSION HELPERS
// ======================================================

int _toInt(dynamic value) {
  return _toNullableInt(value) ?? 0;
}

int? _toNullableInt(dynamic value) => parseBillWholeNumber(value);

/// Accept integer-valued API numbers (2, 2.0, '2', '2.0') without
/// truncating genuinely fractional quantities or rounding identifiers.
/// Parse the integer digits directly to avoid floating-point precision loss.
int? parseBillWholeNumber(dynamic value) {
  if (value is int) return value;
  if (value is! double && value is! String) return null;
  final text = value.toString().trim();
  final match = RegExp(r'^([+-]?[0-9]+)(?:\.0+)?$').firstMatch(text);
  return match == null ? null : int.tryParse(match.group(1)!);
}

double _toDouble(dynamic value) {
  if (value is num) return value.toDouble();

  return double.tryParse(
    value?.toString() ?? '',
  ) ??
      0.0;
}

DateTime? _toDateTime(dynamic value) {
  if (value is DateTime) return value;

  if (value == null) return null;

  return DateTime.tryParse(value.toString());
}

double? _toNullableDouble(dynamic value) {
  if (value is num) return value.toDouble();
  return value == null ? null : double.tryParse(value.toString());
}
