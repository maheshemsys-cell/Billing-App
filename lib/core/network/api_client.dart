import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'api_config.dart';
import 'api_exception.dart';

class ApiClient {
  ApiClient._();

  static final ApiClient instance = ApiClient._();

  final http.Client _client = http.Client();

  final FlutterSecureStorage _secureStorage =
  const FlutterSecureStorage();

  static const String _tokenKey = 'access_token';

  // ====================================================
  // ONLINE / OFFLINE CONTROL
  // ====================================================

  bool _networkEnabled = false;

  bool get isNetworkEnabled => _networkEnabled;

  void setNetworkEnabled(bool enabled) {
    _networkEnabled = enabled;
  }

  // ====================================================
  // GLOBAL NETWORK EVENTS
  // ====================================================

  final StreamController<ApiException> _errorController =
  StreamController<ApiException>.broadcast();

  final StreamController<Duration> _slowNetworkController =
  StreamController<Duration>.broadcast();

  Stream<ApiException> get networkErrors =>
      _errorController.stream;

  Stream<Duration> get slowNetworkEvents =>
      _slowNetworkController.stream;

  // ====================================================
  // AUTH TOKEN MANAGEMENT
  // ====================================================

  Future<void> saveToken(String token) async {
    await _secureStorage.write(
      key: _tokenKey,
      value: token,
    );
  }

  Future<String?> getToken() async {
    return _secureStorage.read(key: _tokenKey);
  }

  Future<void> clearToken() async {
    await _secureStorage.delete(key: _tokenKey);
  }

  // ====================================================
  // GET REQUEST
  // ====================================================

  Future<dynamic> get(
      String endpoint, {
        Map<String, dynamic>? queryParameters,
        Map<String, String>? headers,
        bool requiresAuth = false,
        bool isBackground = false,
      }) {
    return _request(
      method: 'GET',
      endpoint: endpoint,
      queryParameters: queryParameters,
      headers: headers,
      requiresAuth: requiresAuth,
      isBackground: isBackground,
    );
  }

  // ====================================================
  // POST REQUEST
  // ====================================================

  Future<dynamic> post(
      String endpoint, {
        dynamic body,
        Map<String, dynamic>? queryParameters,
        Map<String, String>? headers,
        bool requiresAuth = false,
        bool isBackground = false,
        String? idempotencyKey,
      }) {
    return _request(
      method: 'POST',
      endpoint: endpoint,
      body: body,
      queryParameters: queryParameters,
      headers: headers,
      requiresAuth: requiresAuth,
      isBackground: isBackground,
      idempotencyKey: idempotencyKey,
    );
  }

  // ====================================================
  // PUT REQUEST
  // ====================================================

  Future<dynamic> put(
      String endpoint, {
        dynamic body,
        Map<String, dynamic>? queryParameters,
        Map<String, String>? headers,
        bool requiresAuth = false,
        bool isBackground = false,
        String? idempotencyKey,
      }) {
    return _request(
      method: 'PUT',
      endpoint: endpoint,
      body: body,
      queryParameters: queryParameters,
      headers: headers,
      requiresAuth: requiresAuth,
      isBackground: isBackground,
      idempotencyKey: idempotencyKey,
    );
  }

  // ====================================================
  // PATCH REQUEST
  // ====================================================

  Future<dynamic> patch(
      String endpoint, {
        dynamic body,
        Map<String, dynamic>? queryParameters,
        Map<String, String>? headers,
        bool requiresAuth = false,
        bool isBackground = false,
        String? idempotencyKey,
      }) {
    return _request(
      method: 'PATCH',
      endpoint: endpoint,
      body: body,
      queryParameters: queryParameters,
      headers: headers,
      requiresAuth: requiresAuth,
      isBackground: isBackground,
      idempotencyKey: idempotencyKey,
    );
  }

  // ====================================================
  // DELETE REQUEST
  // ====================================================

  Future<dynamic> delete(
      String endpoint, {
        dynamic body,
        Map<String, dynamic>? queryParameters,
        Map<String, String>? headers,
        bool requiresAuth = false,
        bool isBackground = false,
        String? idempotencyKey,
      }) {
    return _request(
      method: 'DELETE',
      endpoint: endpoint,
      body: body,
      queryParameters: queryParameters,
      headers: headers,
      requiresAuth: requiresAuth,
      isBackground: isBackground,
      idempotencyKey: idempotencyKey,
    );
  }

  // ====================================================
  // COMMON REQUEST HANDLER
  // ====================================================

  Future<dynamic> _request({
    required String method,
    required String endpoint,
    dynamic body,
    Map<String, dynamic>? queryParameters,
    Map<String, String>? headers,
    bool requiresAuth = false,
    bool isBackground = false,
    String? idempotencyKey,
  }) async {
    // Block API calls in offline mode.
    if (!_networkEnabled) {
      throw const ApiException(
        message: 'Application is in offline mode.',
        type: ApiErrorType.offline,
      );
    }

    final stopwatch = Stopwatch()..start();

    Timer? slowNetworkTimer;

    try {
      final uri = ApiConfig.buildUri(
        endpoint,
        queryParameters: queryParameters,
      );

      final requestHeaders = <String, String>{
        ...ApiConfig.defaultHeaders,
        ...?headers,
      };

      // Attach authentication token.
      if (requiresAuth) {
        final token = await getToken();

        if (token == null || token.trim().isEmpty) {
          throw const ApiException(
            message: 'Authentication required.',
            type: ApiErrorType.unauthorized,
          );
        }

        requestHeaders['Authorization'] = 'Bearer $token';
      }

      // Prevent duplicate server operations.
      if (idempotencyKey != null &&
          idempotencyKey.isNotEmpty) {
        requestHeaders['Idempotency-Key'] =
            idempotencyKey;
      }

      final request = http.Request(method, uri);

      request.headers.addAll(requestHeaders);

      if (body != null) {
        request.body = jsonEncode(body);
      }

      // Recheck mode after asynchronous token access.
      if (!_networkEnabled) {
        throw const ApiException(
          message: 'Application is in offline mode.',
          type: ApiErrorType.offline,
        );
      }

      _logRequest(method, endpoint, uri, requestHeaders, body);

      // Notify slow network without blocking the UI.
      slowNetworkTimer = Timer(
        ApiConfig.slowNetworkThreshold,
            () {
          if (!isBackground && _networkEnabled) {
            _slowNetworkController.add(
              stopwatch.elapsed,
            );
          }
        },
      );

      // Timeout covers request and response body.
      final response = await _sendRequest(request)
          .timeout(ApiConfig.requestTimeout);

      _logResponse(method, uri, response, stopwatch.elapsedMilliseconds);

      return _handleResponse(response);
    } on ApiException catch (error) {
      _notifyError(
        error,
        isBackground: isBackground,
      );

      rethrow;
    } on TimeoutException {
      const error = ApiException(
        message: 'Server response timed out.',
        type: ApiErrorType.timeout,
      );

      _notifyError(
        error,
        isBackground: isBackground,
      );

      throw error;
    } on HandshakeException catch (error) {
      _log('TLS handshake failed: $error');
      _log('TLS OS error: ${error.osError}');
      const apiError = ApiException(
        message: 'Secure connection failed. Check the server TLS certificate.',
        type: ApiErrorType.network,
      );
      _notifyError(apiError, isBackground: isBackground);
      throw apiError;
    } on SocketException {
      const error = ApiException(
        message: 'Unable to connect to the server.',
        type: ApiErrorType.network,
      );

      _notifyError(
        error,
        isBackground: isBackground,
      );

      throw error;
    } on http.ClientException {
      const error = ApiException(
        message: 'Network connection failed.',
        type: ApiErrorType.network,
      );

      _notifyError(
        error,
        isBackground: isBackground,
      );

      throw error;
    } on FormatException {
      throw const ApiException(
        message: 'Invalid server response.',
        type: ApiErrorType.invalidResponse,
      );
    } catch (error) {
      _log('Unexpected request error: ${error.runtimeType}');

      throw const ApiException(
        message: 'Something went wrong.',
        type: ApiErrorType.unknown,
      );
    } finally {
      slowNetworkTimer?.cancel();
      stopwatch.stop();
    }
  }

  // ====================================================
  // SEND REQUEST
  // ====================================================

  Future<http.Response> _sendRequest(
      http.Request request,
      ) async {
    final streamedResponse = await _client.send(request);

    return http.Response.fromStream(streamedResponse);
  }

  // ====================================================
  // RESPONSE HANDLER
  // ====================================================

  dynamic _handleResponse(http.Response response) {
    final statusCode = response.statusCode;

    final responseBody =
    utf8.decode(response.bodyBytes).trim();

    dynamic data;

    if (responseBody.isNotEmpty) {
      try {
        data = jsonDecode(responseBody);
      } on FormatException {
        data = responseBody;
      }
    }

    // Successful response
    if (statusCode >= 200 && statusCode < 300) {
      if (data is String) {
        throw ApiException(
          message: 'Expected a JSON response.',
          type: ApiErrorType.invalidResponse,
          statusCode: statusCode,
        );
      }

      return data;
    }

    final message = _extractMessage(data);

    // Unauthorized
    if (statusCode == 401) {
      throw ApiException(
        message: message ?? 'Session expired or unauthorized.',
        type: ApiErrorType.unauthorized,
        statusCode: statusCode,
        data: data,
      );
    }

    // Forbidden
    if (statusCode == 403) {
      throw ApiException(
        message: message ?? 'Access denied.',
        type: ApiErrorType.forbidden,
        statusCode: statusCode,
        data: data,
      );
    }

    // Not found
    if (statusCode == 404) {
      throw ApiException(
        message: message ?? 'Requested resource not found.',
        type: ApiErrorType.notFound,
        statusCode: statusCode,
        data: data,
      );
    }

    // Conflict
    if (statusCode == 409) {
      throw ApiException(
        message: message ?? 'Record conflict.',
        type: ApiErrorType.conflict,
        statusCode: statusCode,
        data: data,
      );
    }

    // Validation
    if (statusCode == 400 || statusCode == 422) {
      throw ApiException(
        message: message ?? 'Invalid request data.',
        type: ApiErrorType.validation,
        statusCode: statusCode,
        data: data,
      );
    }

    // Request timeout
    if (statusCode == 408) {
      throw ApiException(
        message: message ?? 'Request timed out.',
        type: ApiErrorType.timeout,
        statusCode: statusCode,
        data: data,
      );
    }

    // Too many requests
    if (statusCode == 429) {
      throw ApiException(
        message: message ?? 'Too many requests.',
        type: ApiErrorType.rateLimited,
        statusCode: statusCode,
        data: data,
      );
    }

    // Server error
    if (statusCode >= 500) {
      throw ApiException(
        message: message ?? 'Server is temporarily unavailable.',
        type: ApiErrorType.server,
        statusCode: statusCode,
        data: data,
      );
    }

    throw ApiException(
      message: message ?? 'Request failed.',
      type: ApiErrorType.unknown,
      statusCode: statusCode,
      data: data,
    );
  }

  // ====================================================
  // EXTRACT SERVER ERROR MESSAGE
  // ====================================================

  String? _extractMessage(dynamic data) {
    if (data is Map) {
      final message = data['Message'] ?? data['message'] ?? data['error'];

      if (message is String &&
          message.trim().isNotEmpty) {
        return message;
      }
    }

    return null;
  }

  // ====================================================
  // NETWORK ERROR NOTIFICATION
  // ====================================================

  void _notifyError(
      ApiException error, {
        required bool isBackground,
      }) {
    _log(
      'Request failed: ${error.type.name} '
          'Status: ${error.statusCode}',
    );

    // Background sync errors are handled by SyncService.
    // Do not interrupt the billing screen with popups.
    if (isBackground) return;

    if (error.isNetworkError ||
        error.type == ApiErrorType.server ||
        error.isUnauthorized) {
      _errorController.add(error);
    }
  }

  // ====================================================
  // DEBUG LOGS
  // ====================================================

  bool _sensitive(String key) {
    final k = key.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    return k.contains('password') || k.contains('token') ||
        k.contains('secret') || k.contains('apikey') ||
        k.contains('authorization') || k.contains('cookie') ||
        k.contains('credential') || k == 'pin' || k == 'otp';
  }

  dynamic _redact(dynamic value) {
    if (value is Map) {
      return <String, dynamic>{
        for (final entry in value.entries)
          entry.key.toString(): _sensitive(entry.key.toString())
              ? '***' : _redact(entry.value),
      };
    }
    if (value is List) return value.map(_redact).toList();
    return value;
  }

  String _pretty(dynamic value) =>
      const JsonEncoder.withIndent('  ').convert(_redact(value));

  String _safeUrl(Uri uri) {
    final params = <String, dynamic>{
      for (final entry in uri.queryParametersAll.entries)
        entry.key: _sensitive(entry.key) ? ['***'] : entry.value,
    };
    final safe = uri.replace(userInfo: '', fragment: '');
    return (uri.hasQuery ? safe.replace(queryParameters: params) : safe).toString();
  }

  void _logRequest(String method, String endpoint, Uri uri,
      Map<String, String> headers, dynamic body) {
    if (!kDebugMode || !ApiConfig.enableApiLogs) return;
    _log('================ API REQUEST ================');
    _log('Method: $method');
    _log('Base URL: ${_safeUrl(Uri.parse(ApiConfig.baseUrl))}');
    _log('Endpoint: ${_safeUrl(Uri.parse(endpoint))}');
    _log('Full URL: ${_safeUrl(uri)}');
    _log('Headers: ${_pretty(headers)}');
    _log('Request Body: ${body == null ? "None" : _pretty(body)}');
    _log('=============================================');
  }

  void _logResponse(String method, Uri uri, http.Response response, int ms) {
    if (!kDebugMode || !ApiConfig.enableApiLogs) return;
    _log('================ API RESPONSE ===============');
    _log('$method ${_safeUrl(uri)}');
    _log('Status Code: ${response.statusCode}');
    _log('Time: $ms ms');
    _log('Headers: ${_pretty(response.headers)}');
    try {
      final raw = utf8.decode(response.bodyBytes).trim();
      _log('Response Body: ${raw.isEmpty ? "None" : _pretty(jsonDecode(raw))}');
    } catch (_) {
      _log('Response Body: [Non-JSON body omitted for security]');
    }
    _log('=============================================');
  }

  void _log(String message) {
    if (kDebugMode && ApiConfig.enableApiLogs) {
      debugPrint('[API] $message');
    }
  }
}
