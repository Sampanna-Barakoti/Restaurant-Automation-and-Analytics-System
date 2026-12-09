// Runs only against a live backend:
//   flutter test test/live_api_test.dart --dart-define=LIVE_API_URL=http://localhost:8765/api/v1 \
//     --dart-define=LIVE_EMAIL=... --dart-define=LIVE_PASSWORD=...
// No testWidgets here on purpose: the widget binding would replace real HTTP with a mock.
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_app/core/api/api_client.dart';
import 'package:restaurant_app/features/admin/data/users_api.dart';
import 'package:restaurant_app/features/auth/data/auth_repository.dart';
import 'package:restaurant_app/features/tables/data/tables_api.dart';
import 'package:restaurant_app/shared/models/user.dart';

import 'fakes.dart';

const _url = String.fromEnvironment('LIVE_API_URL');
const _email = String.fromEnvironment('LIVE_EMAIL');
const _password = String.fromEnvironment('LIVE_PASSWORD');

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

  test('tables and users APIs parse real responses', () async {
    final api = ApiClient(tokens: MemoryTokenStorage(), baseUrl: _url);
    await AuthRepository(api).login(_email, _password);
    final tables = TablesApi(api), users = UsersApi(api);

    final staff = await users.list();
    expect(staff.any((u) => u.email == _email && u.isActive), isTrue);

    final number = 9000 + DateTime.now().millisecondsSinceEpoch % 999;
    var t = await tables.create(number: number, capacity: 2);
    expect(t.status, TableStatus.available);
    expect(t.qrUrl, contains('/#/t/'));

    await expectLater(tables.create(number: number, capacity: 2),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 409)));

    t = await tables.setStatus(t.id, TableStatus.cleaning);
    expect(t.status, TableStatus.cleaning);

    await tables.openVisit(t.id);
    t = (await tables.list()).firstWhere((x) => x.id == t.id);
    expect(t.status, TableStatus.occupied);
    expect(t.hasOpenVisit, isTrue);

    await tables.closeEmptyVisit(t.id);
    final oldUrl = t.qrUrl;
    t = await tables.regenerateQr(t.id);
    expect(t.qrUrl, isNot(oldUrl));
    t = await tables.update(t.id, {'is_active': false});
    expect(t.isActive, isFalse);
  }, skip: skip);
}
