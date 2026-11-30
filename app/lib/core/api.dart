import 'package:dio/dio.dart';

/// Error surfaced to the UI. [message] is always safe to show to the user.
class ApiException implements Exception {
  ApiException(this.message, {this.status});
  final String message;
  final int? status;
  @override
  String toString() => message;
}

/// Thin wrapper over Dio for the CureQ Express API (`<server>/api/...`).
///
/// Mirrors the web client (`frontend/src/utils/api.ts`): Bearer token auth,
/// `{ error: "..." }` error bodies, and retry-with-backoff on network
/// failures / 5xx for idempotent reads.
class ApiClient {
  ApiClient({required String baseUrl, this.onUnauthorized}) {
    _dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 12),
        receiveTimeout: const Duration(seconds: 30),
        headers: {'Accept': 'application/json'},
      ),
    );
    this.baseUrl = baseUrl;
  }

  late final Dio _dio;
  String _baseUrl = '';
  String? token;
  void Function()? onUnauthorized;

  String get baseUrl => _baseUrl;
  set baseUrl(String value) {
    _baseUrl = normalizeBaseUrl(value);
    _dio.options.baseUrl = '$_baseUrl/api';
  }

  /// Strips trailing slashes and a pasted `/api` suffix.
  static String normalizeBaseUrl(String url) {
    var u = url.trim();
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    if (u.endsWith('/api')) u = u.substring(0, u.length - 4);
    if (u.isNotEmpty && !u.startsWith('http://') && !u.startsWith('https://')) {
      u = 'http://$u';
    }
    return u;
  }

  Future<dynamic> get(String path, {Map<String, dynamic>? query}) =>
      _send('GET', path, query: query, retries: 2);
  Future<dynamic> post(String path, {Object? body}) =>
      _send('POST', path, body: body);
  Future<dynamic> put(String path, {Object? body}) =>
      _send('PUT', path, body: body);
  Future<dynamic> patch(String path, {Object? body}) =>
      _send('PATCH', path, body: body);
  Future<dynamic> delete(String path) => _send('DELETE', path);

  Future<dynamic> _send(
    String method,
    String path, {
    Map<String, dynamic>? query,
    Object? body,
    int retries = 0,
  }) async {
    var attempt = 0;
    while (true) {
      try {
        final res = await _dio.request<dynamic>(
          path,
          data: body,
          queryParameters: query,
          options: Options(
            method: method,
            headers: token == null ? null : {'Authorization': 'Bearer $token'},
          ),
        );
        return res.data;
      } on DioException catch (e) {
        final status = e.response?.statusCode;
        final transient = status == null || status >= 500;
        if (transient && attempt < retries) {
          await Future<void>.delayed(
            Duration(milliseconds: 400 * (1 << attempt)),
          );
          attempt++;
          continue;
        }
        if (status == 401 || status == 403) {
          final msg = _extract(e.response?.data) ?? '';
          if (msg.toLowerCase().contains('session') ||
              msg.toLowerCase().contains('authentication')) {
            onUnauthorized?.call();
          }
        }
        throw ApiException(_describe(e), status: status);
      }
    }
  }

  static String? _extract(dynamic data) {
    if (data is Map && data['error'] is String) return data['error'] as String;
    if (data is Map && data['message'] is String) {
      return data['message'] as String;
    }
    return null;
  }

  static String _describe(DioException e) {
    final fromServer = _extract(e.response?.data);
    if (fromServer != null) return fromServer;
    if (e.response?.statusCode == 429) {
      return 'Too many requests. The server is rate-limiting this device — please wait a few minutes.';
    }
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.sendTimeout:
        return 'The server took too long to respond.';
      case DioExceptionType.connectionError:
        return 'Cannot reach the server. Check the server address and your connection.';
      default:
        final s = e.response?.statusCode;
        return s != null ? 'Request failed (HTTP $s).' : 'Network error.';
    }
  }
}
