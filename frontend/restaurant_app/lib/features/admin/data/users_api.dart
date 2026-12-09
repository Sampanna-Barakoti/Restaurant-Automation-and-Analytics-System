import '../../../core/api/api_client.dart';
import '../../../shared/models/user.dart';

class UsersApi {
  UsersApi(this._api);
  final ApiClient _api;

  Future<List<User>> list({UserRole? role}) async {
    try {
      final res = await _api.dio.get<List<dynamic>>('/users',
          queryParameters: {if (role != null) 'role': role.name});
      return res.data!.map((j) => User.fromJson(j as Map<String, dynamic>)).toList();
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<User> create({
    required String fullName,
    required String email,
    required String password,
    required UserRole role,
    String? phone,
  }) async {
    try {
      final res = await _api.dio.post<Map<String, dynamic>>('/users', data: {
        'full_name': fullName,
        'email': email,
        'password': password,
        'role': role.name,
        'phone': phone,
      });
      return User.fromJson(res.data!);
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  /// Send only changed keys: full_name, phone, role, password, is_active.
  Future<User> update(int id, Map<String, dynamic> changes) async {
    try {
      final res = await _api.dio.patch<Map<String, dynamic>>('/users/$id', data: changes);
      return User.fromJson(res.data!);
    } catch (e) {
      throw ApiException.from(e);
    }
  }
}
