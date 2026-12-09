import 'dart:async';

import 'package:dio/dio.dart';

import '../constants/api_config.dart';
import 'token_storage.dart';

/// A failed API call, with a message that is safe to show to the user.
class ApiException implements Exception {
  ApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  factory ApiException.from(Object error) {
    if (error is ApiException) return error;
    if (error is! DioException) return ApiException('Something went wrong.');
    final response = error.response;
    if (response == null) {
      return ApiException('Cannot reach the server. Check your connection.');
    }
    return ApiException(_detail(response.data) ?? 'Request failed (${response.statusCode}).',
        statusCode: response.statusCode);
  }

  /// FastAPI returns {"detail": "text"} or {"detail": [{"msg": ...}, ...]} for validation errors.
  static String? _detail(Object? data) {
    if (data is! Map) return null;
    final detail = data['detail'];
    if (detail is String) return detail;
    if (detail is List && detail.isNotEmpty && detail.first is Map) {
      return (detail.first as Map)['msg']?.toString();
    }
    return null;
  }

  @override
  String toString() => message;
}

/// Dio configured for the backend: attaches the access token, refreshes it once
/// on 401, and reports an unrecoverable session through [sessionExpired].
class ApiClient {
  ApiClient({required this.tokens, String? baseUrl})
      : dio = Dio(_options(baseUrl ?? ApiConfig.apiUrl)) {
    dio.interceptors.add(_AuthInterceptor(this));
  }

  final Dio dio;
  final TokenStorage tokens;
  final _sessionExpired = StreamController<void>.broadcast();

  Stream<void> get sessionExpired => _sessionExpired.stream;

  static BaseOptions _options(String baseUrl) => BaseOptions(
        baseUrl: baseUrl,
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 20),
      );

  /// Marks a request as not needing (or not able to use) the bearer token.
  static Options get public => Options(extra: {'auth': false});
}

class _AuthInterceptor extends QueuedInterceptor {
  _AuthInterceptor(this.client);

  final ApiClient client;

  @override
  Future<void> onRequest(RequestOptions options, RequestInterceptorHandler handler) async {
    if (options.extra['auth'] != false) {
      final token = await client.tokens.accessToken;
      if (token != null) options.headers['Authorization'] = 'Bearer $token';
    }
    handler.next(options);
  }

  @override
  Future<void> onError(DioException err, ErrorInterceptorHandler handler) async {
    final request = err.requestOptions;
    final usedAuth = request.headers['Authorization'] as String?;
    // Only staff requests are refreshed; customer (QR visit) calls carry their own token and opt out.
    if (err.response?.statusCode != 401 ||
        usedAuth == null ||
        request.extra['auth'] == false ||
        request.extra['retried'] == true) {
      return handler.next(err);
    }

    // Errors are queued: if another request already refreshed, just retry with the new token.
    var current = await client.tokens.accessToken;
    if (current == null || 'Bearer $current' == usedAuth) {
      current = await _refresh();
    }
    if (current == null) {
      await client.tokens.clear();
      client._sessionExpired.add(null);
      return handler.next(err);
    }

    request
      ..headers['Authorization'] = 'Bearer $current'
      ..extra['retried'] = true;
    try {
      handler.resolve(await client.dio.fetch(request));
    } on DioException catch (e) {
      handler.next(e);
    }
  }

  /// Returns the new access token, or null when the refresh token is missing/rejected.
  Future<String?> _refresh() async {
    final refresh = await client.tokens.refreshToken;
    if (refresh == null) return null;
    try {
      // Separate Dio without this interceptor, so a failing refresh can't loop.
      final res = await Dio(client.dio.options)
          .post<Map<String, dynamic>>('/auth/refresh', data: {'refresh_token': refresh});
      final data = res.data!;
      await client.tokens.save(
          access: data['access_token'] as String, refresh: data['refresh_token'] as String);
      return data['access_token'] as String;
    } on DioException {
      return null;
    }
  }
}
