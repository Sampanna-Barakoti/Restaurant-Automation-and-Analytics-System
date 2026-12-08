import 'package:dio/dio.dart';

import '../../../core/api/api_client.dart';
import '../../../shared/models/user.dart';

class AuthRepository {
  AuthRepository(this._api);

  final ApiClient _api;

  Stream<void> get sessionExpired => _api.sessionExpired;

  /// Throws [ApiException] with a user-facing message on failure.
  Future<User> login(String email, String password) async {
    try {
      final res = await _api.dio.post<Map<String, dynamic>>(
        '/auth/login',
        data: {'username': email.trim(), 'password': password},
        options: ApiClient.public.copyWith(contentType: Headers.formUrlEncodedContentType),
      );
      await _api.tokens.save(
        access: res.data!['access_token'] as String,
        refresh: res.data!['refresh_token'] as String,
      );
      return await _me();
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  /// The signed-in user from stored tokens, or null when there is no valid session.
  /// Network failures are rethrown so the app can tell "offline" from "logged out".
  Future<User?> restoreSession() async {
    if (await _api.tokens.accessToken == null) return null;
    try {
      return await _me();
    } catch (e) {
      final error = ApiException.from(e);
      if (error.statusCode == 401) return null;
      throw error;
    }
  }

  /// JWTs are stateless: logging out means forgetting them on this device.
  Future<void> logout() => _api.tokens.clear();

  Future<User> _me() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/auth/me');
    return User.fromJson(res.data!);
  }
}
