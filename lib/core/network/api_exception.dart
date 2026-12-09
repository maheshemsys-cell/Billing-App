enum ApiErrorType {
  offline,
  network,
  timeout,
  unauthorized,
  forbidden,
  notFound,
  conflict,
  validation,
  rateLimited,
  server,
  invalidResponse,
  unknown,
}

class ApiException implements Exception {
  const ApiException({
    required this.message,
    required this.type,
    this.statusCode,
    this.data,
  });

  final String message;
  final ApiErrorType type;
  final int? statusCode;
  final dynamic data;

  // Network related errors
  bool get isNetworkError =>
      type == ApiErrorType.network ||
          type == ApiErrorType.timeout;

  // Errors eligible for background retry
  bool get isRetryable =>
      type == ApiErrorType.network ||
          type == ApiErrorType.timeout ||
          type == ApiErrorType.rateLimited ||
          type == ApiErrorType.server;

  bool get isUnauthorized =>
      type == ApiErrorType.unauthorized;

  bool get isOffline =>
      type == ApiErrorType.offline;

  @override
  String toString() {
    return 'ApiException('
        'type: $type, '
        'statusCode: $statusCode, '
        'message: $message)';
  }
}