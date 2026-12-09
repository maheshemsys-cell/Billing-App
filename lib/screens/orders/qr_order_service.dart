import 'dart:convert';
import 'package:qr_flutter/qr_flutter.dart';
import '../../core/network/api_config.dart';
import '../../core/network/api_endpoints.dart';
import '../../models/factory_order.dart';

/// Pure offline encoding. No network requests, credentials or secrets.
class QrOrderService {
  static const maxUrlBytes = 1800;
  static String buildUrl(FactoryOrder order) {
    final endpoint = ApiConfig.buildUri(ApiEndpoints.getItem);
    if (endpoint.scheme != 'https' || endpoint.host.isEmpty ||
        endpoint.userInfo.isNotEmpty || endpoint.hasQuery || endpoint.hasFragment) {
      throw StateError('Factory Create Order requires a valid HTTPS API URL.');
    }
    if ((order.userId ?? 0) <= 0) {
      throw StateError('Employee ID missing. Sign in online once with a valid employee account, then use Offline mode.');
    }
    final missingIds = order.items.where((i) => (i.product.serverId ?? 0) <= 0).map((i) => i.product.name).toSet();
    if (missingIds.isNotEmpty) {
      throw StateError('Server ItemId missing: ${missingIds.join(', ')}. Refresh the product master online and select the product again.');
    }
    final unverified = order.items.where((i) => !i.product.factoryVerified).map((i) => i.product.name).toSet();
    if (unverified.isNotEmpty) {
      throw StateError('Factory product mapping required: ${unverified.join(', ')}. Refresh the correct product catalog online.');
    }
    final payload = base64Url.encode(utf8.encode(jsonEncode(order.toApiJson()))).replaceAll('=', '');
    // Use the very same endpoint and request body as the desktop POST.
    // Browser GET must only show the authenticated review page, never insert.
    final url = endpoint.replace(queryParameters: {
      'locationId': ApiConfig.itemLocationQuery(order.locationId)['locationId'].toString(),
      'payload': payload,
    }).toString();
    if (utf8.encode(url).length > maxUrlBytes) {
      throw StateError('Order too large for a reliable QR scan. Reduce the order or instructions before generating QR, or submit in Online mode.');
    }
    final validation = QrValidator.validate(data: url, errorCorrectionLevel: QrErrorCorrectLevel.M);
    if (validation.status != QrValidationStatus.valid) throw StateError('Order could not be encoded as QR. Reduce the order or submit in Online mode.');
    return url;
  }
}
