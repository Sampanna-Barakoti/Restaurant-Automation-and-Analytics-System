// Runs only against a live backend:
//   flutter test test/live_api_test.dart --dart-define=LIVE_API_URL=http://localhost:8765/api/v1 \
//     --dart-define=LIVE_EMAIL=... --dart-define=LIVE_PASSWORD=...
// No testWidgets here on purpose: the widget binding would replace real HTTP with a mock.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_app/core/api/api_client.dart';
import 'package:restaurant_app/core/api/token_storage.dart';
import 'package:restaurant_app/features/auth/data/auth_repository.dart';
import 'package:restaurant_app/shared/models/user.dart';

const _url = String.fromEnvironment('LIVE_API_URL');
const _email = String.fromEnvironment('LIVE_EMAIL');
const _password = String.fromEnvironment('LIVE_PASSWORD');

class MemoryTokenStorage extends TokenStorage {
  String? access, refresh;
  @override
  Future<String?> get accessToken async => access;
  @override
  Future<String?> get refreshToken async => refresh;
  @override
  Future<void> save({required String access, required String refresh}) async {
    this.access = access;
    this.refresh = refresh;
  }

  @override
  Future<void> clear() async => access = refresh = null;
}

void main() {
  final skip = _url.isEmpty ? 'LIVE_API_URL not set' : null;

  test('login, automatic token refresh, and session expiry against the real API', () async {
    final tokens = MemoryTokenStorage();
    final api = ApiClient(tokens: tokens, baseUrl: _url);
    final repo = AuthRepository(api);
    var expiredEvents = 0;
    api.sessionExpired.listen((_) => expiredEvents++);

    await expectLater(repo.login(_email, 'definitely-wrong'),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 401)));

    final user = await repo.login(_email, _password);
    expect(user.role, UserRole.admin);

    // Broken access token -> interceptor refreshes with the refresh token and retries transparently.
    tokens.access = 'broken';
    expect(await repo.restoreSession(), user);
    expect(tokens.access, isNot('broken'));
    expect(expiredEvents, 0);

    // Both tokens invalid -> session expired event, tokens cleared, user signed out.
    tokens.access = 'broken';
    tokens.refresh = 'broken';
    expect(await repo.restoreSession(), isNull);
    await Future<void>.delayed(Duration.zero);
    expect(expiredEvents, 1);
    expect(tokens.access, isNull);
  }, skip: skip);
}
