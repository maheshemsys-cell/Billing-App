
import 'package:flutter/foundation.dart';

class ApiConfig {
  ApiConfig._();

  // DEVELOPMENT LOGIN
  // Only available in debug builds.

  static const bool isDevelopmentMode = kDebugMode &&
      bool.fromEnvironment(
        'DEV_LOGIN',
        defaultValue: false,
      );

  // GLOBAL BASE URL

  static const String baseUrl =
      'https://samarthapi.autonetdms.co.in/api/SamarthJuiceCenter';

  // API TIMEOUT

  static const Duration requestTimeout =
  Duration(seconds: 20);

  static const Duration slowNetworkThreshold =
  Duration(seconds: 5);

  // Real SaveItemSaleBill / GetItemSaleBill endpoints configured.
  // Disable temporarily if a rollout or API contract change requires pausing sync.
  static const bool billingApiReady = true;

  // Factory endpoints and acknowledgment contract are placeholders.
  static const bool factoryApiReady = false;

  // Orders may use the existing GetItem master (cached in SQLite).
  // Confirm that CreateOrder.product_id accepts GetItem.ItemId before going live.
  // Set false if the factory has a separate product-ID namespace.
  static const bool factoryUsesBillingItemIds = true;

  // BACKGROUND SYNC CONFIGURATION

  static const Duration syncInterval =
  Duration(seconds: 10);

  static const Duration retryDelay =
  Duration(seconds: 30);

  static const int maxRetryAttempts = 3;

  static const int syncBatchSize = 20;

  // DEFAULT HEADERS

  static const Map<String, String> defaultHeaders = {
    'Content-Type': 'application/json',
    'Accept': 'application/json',
  };

  // LIVE ITEM API HEADERS

  static const Map<String, String> itemHeaders = {
    'Accept': '*/*',
    'Content-Type': 'application/json-patch+json',
  };

  // DEBUG CONFIGURATION

  static const bool enableApiLogs = kDebugMode;

  /// GetItem must always be scoped to the active business location.
  static Map<String, dynamic> itemLocationQuery(int? locationId) {
    if (locationId == null || locationId <= 0) {
      throw StateError('Invalid LocationId for GetItem.');
    }
    return {'locationId': locationId};
  }

  // BUILD API URI

  static Uri buildUri(
      String endpoint, {
        Map<String, dynamic>? queryParameters,
      }) {
    final base = baseUrl.replaceFirst(
      RegExp(r'/+$'),
      '',
    );

    final path = endpoint.startsWith('/')
        ? endpoint
        : '/$endpoint';

    final uri = Uri.parse('$base$path');

    if (queryParameters == null ||
        queryParameters.isEmpty) {
      return uri;
    }

    return uri.replace(
      queryParameters: {
        for (final entry in queryParameters.entries)
          if (entry.value != null)
            entry.key: entry.value.toString(),
      },
    );
  }
}
