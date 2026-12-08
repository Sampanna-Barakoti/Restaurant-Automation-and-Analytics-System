import 'dart:async';

import 'package:restaurant_app/core/api/api_client.dart';
import 'package:restaurant_app/features/auth/data/auth_repository.dart';
import 'package:restaurant_app/shared/models/user.dart';

const waiter = User(id: 2, fullName: 'Sita Sharma', email: 'sita@example.com', role: UserRole.waiter);

class FakeAuthRepository implements AuthRepository {
  FakeAuthRepository({this.session, this.loginResult = waiter});

  User? session;
  final User loginResult;
  final expired = StreamController<void>.broadcast();

  @override
  Stream<void> get sessionExpired => expired.stream;

  @override
  Future<User?> restoreSession() async => session;

  @override
  Future<User> login(String email, String password) async {
    if (password != 'right-password') throw ApiException('Incorrect email or password', statusCode: 401);
    return session = loginResult;
  }

  @override
  Future<void> logout() async => session = null;
}
