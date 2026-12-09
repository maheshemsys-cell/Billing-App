import '../../models/pos_bill.dart';

/// Samarth billing API contract. Bill UUID remains local; createDate is the original Out Time.
class BillApiContract {
  static int integer(dynamic v) => parseBillWholeNumber(v) ?? 0;
  static double amount(dynamic v) {
    final n = double.tryParse('$v');
    if (n == null || !n.isFinite || n < 0) throw const FormatException('Invalid API amount.');
    return n;
  }
  static dynamic data(dynamic response) {
    if (response is! Map || response['APIStatus']?.toString() != '0') {
      throw FormatException(response is Map ? '${response['Message'] ?? 'API rejected request'}' : 'Invalid API response.');
    }
    return response['Data'];
  }
  static List<Map<String,dynamic>> records(dynamic response) {
    final rows = data(response);
    if (rows is! List) throw const FormatException('Expected API list.');
    return rows.map((r) {
      if (r is! Map) throw const FormatException('Invalid API record.');
      return Map<String,dynamic>.from(r);
    }).toList();
  }
  // GetBill accepts date-only business calendar days, not UTC timestamps.
  static DateTime today() {
    final now = DateTime.now().toUtc().add(const Duration(hours:5,minutes:30));
    return DateTime(now.year,now.month,now.day);
  }
  static Map<String,dynamic> listBody(int location, DateTime? from, DateTime? to,
      {int paymentModeId = 0}) {
    final f = from ?? today(), t = to ?? f;
    final start = DateTime(f.year, f.month, f.day);
    final end = DateTime(t.year, t.month, t.day);
    if (end.isBefore(start) || location <= 0 || paymentModeId < 0) {
      throw const FormatException('Invalid bill filter.');
    }
    return {'locationId': location, 'fromDate': dateOnly(start),
      'toDate': dateOnly(end), 'paymentModeId': paymentModeId};
  }
  static String dateOnly(DateTime day) =>
      '${day.year.toString().padLeft(4, '0')}-${day.month.toString().padLeft(2, '0')}-${day.day.toString().padLeft(2, '0')}';

  // Normalize both new and previous-version queued payloads. The original
  // saved Out Time is authoritative; never substitute the current sync time.
  static Map<String, dynamic> queuedSaveBody(Map<String, dynamic> payload,
      {required int location, required DateTime outTime}) {
    const fields = ['locationId', 'userById', 'paymentModeId', 'gstRate',
      'tokenNo', 'customerName', 'items'];
    final raw = payload['items'];
    if (!fields.every(payload.containsKey) || location <= 0 ||
        integer(payload['locationId']) != location ||
        integer(payload['userById']) <= 0 || integer(payload['paymentModeId']) <= 0 ||
        raw is! List || raw.isEmpty) {
      throw const FormatException('Legacy or invalid bill payload. Manual review required; not submitted.');
    }
    final stamp = payload['createDate'] ?? payload['createdDate'];
    final date = stamp == null ? outTime : DateTime.tryParse('$stamp');
    if (date == null || date.toUtc().difference(outTime.toUtc()).inMilliseconds.abs() >= 1000) {
      throw const FormatException('Saved bill date is incompatible with local Out Time. Manual review required.');
    }
    final items = <Map<String, dynamic>>[];
    for (final item in raw) {
      if (item is! Map || integer(item['itemId']) <= 0 ||
          integer(item['quantity']) <= 0 || '${item['itemNo'] ?? ''}'.trim().isEmpty ||
          '${item['name'] ?? ''}'.trim().isEmpty) {
        throw const FormatException('Invalid saved item mapping. Manual review required.');
      }
      items.add({'itemId': integer(item['itemId']), 'itemNo': '${item['itemNo']}',
        'name': '${item['name']}',
        'itemVariant': (item['itemVariant'] ?? payload['itemVariant'] ?? '').toString(),
        'mrp': amount(item['mrp']),
        'quantity': integer(item['quantity'])});
    }
    return {'locationId': location, 'userById': integer(payload['userById']),
      'paymentModeId': integer(payload['paymentModeId']), 'gstRate': amount(payload['gstRate']),
      'tokenNo': '${payload['tokenNo'] ?? ''}',
      'customerName': '${payload['customerName'] ?? ''}',
      'createDate': date.toUtc().toIso8601String(), 'items': items};
  }
  static DateTime parseDate(dynamic value) {
    final s = '$value';
    // List response omits the timezone. Assume India business time.
    final parsed = DateTime.tryParse(RegExp(r'(Z|[+-]\d\d:\d\d)$',caseSensitive:false).hasMatch(s) ? s : '${s}+05:30');
    if (parsed == null) throw const FormatException('Invalid CreateDate.');
    return parsed.toLocal();
  }
  static POSBill parse(Map<String,dynamic> row, int location) {
    if (integer(row['LocationId']) != location || integer(row['isBillId']) <= 0 || integer(row['PaymentModeId']) <= 0) {
      throw const FormatException('Invalid server bill identity.');
    }
    return POSBill.fromJson(row);
  }
  static Map<String,dynamic> saveBody(POSBill bill, int location, int employee) {
    if (location <= 0 || employee <= 0 || (bill.paymentModeId ?? 0) <= 0 || bill.isMixedPayment) {
      throw StateError('Select a valid single payment mode before saving.');
    }
    return {'locationId':location,'userById':employee,'paymentModeId':bill.paymentModeId,
      'gstRate':bill.taxRate*100,'createDate':(bill.outTime ?? bill.date).toUtc().toIso8601String(),'tokenNo':bill.table,'customerName':bill.customer,
      'items': [for(final l in bill.lines) {'itemId':l.product.serverId,'itemNo':l.product.itemNo,'name':l.product.name,'itemVariant':l.itemVariant,'mrp':l.price,'quantity':l.qty}]};
  }
}
