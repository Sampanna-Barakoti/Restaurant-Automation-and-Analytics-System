import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_app/core/api/api_client.dart';
import 'package:restaurant_app/core/router/app_router.dart';
import 'package:restaurant_app/features/auth/bloc/auth_bloc.dart';
import 'package:restaurant_app/shared/models/user.dart';

import 'fakes.dart';

void main() {
  group('authRedirect', () {
    const kitchen = User(id: 3, fullName: 'K', email: 'k@example.com', role: UserRole.kitchen);

    test('unknown session waits on splash', () {
      expect(authRedirect(const AuthUnknown(), '/admin'), '/splash');
      expect(authRedirect(const AuthUnknown(), '/splash'), isNull);
    });
    test('signed-out users go to login', () {
      expect(authRedirect(const Unauthenticated(), '/waiter'), '/login');
      expect(authRedirect(const Unauthenticated(), '/login'), isNull);
    });
    test('staff are kept inside their own role area', () {
      expect(authRedirect(const Authenticated(kitchen), '/login'), '/kitchen');
      expect(authRedirect(const Authenticated(kitchen), '/admin'), '/kitchen');
      expect(authRedirect(const Authenticated(kitchen), '/kitchen'), isNull);
    });
  });

  group('AuthBloc', () {
    test('no stored session -> Unauthenticated', () async {
      final bloc = AuthBloc(FakeAuthRepository())..add(const AuthStarted());
      await expectLater(bloc.stream, emits(const Unauthenticated()));
    });

    test('stored session is restored', () async {
      final bloc = AuthBloc(FakeAuthRepository(session: waiter))..add(const AuthStarted());
      await expectLater(bloc.stream, emits(const Authenticated(waiter)));
    });

    test('login success and failure', () async {
      final bloc = AuthBloc(FakeAuthRepository());
      bloc.add(const AuthLoginRequested('sita@example.com', 'wrong'));
      await expectLater(bloc.stream, emitsInOrder([
        const Unauthenticated(submitting: true),
        const Unauthenticated(error: 'Incorrect email or password'),
      ]));
      bloc.add(const AuthLoginRequested('sita@example.com', 'right-password'));
      await expectLater(bloc.stream, emitsInOrder([
        const Unauthenticated(submitting: true),
        const Authenticated(waiter),
      ]));
    });

    test('expired session signs the user out with a message', () async {
      final repo = FakeAuthRepository(session: waiter);
      final bloc = AuthBloc(repo)..add(const AuthStarted());
      await expectLater(bloc.stream, emits(const Authenticated(waiter)));
      repo.expired.add(null);
      await expectLater(bloc.stream, emits(isA<Unauthenticated>().having((s) => s.error, 'error', contains('expired'))));
    });
  });

  group('ApiException', () {
    DioException withBody(Object body, int code) {
      final req = RequestOptions(path: '/x');
      return DioException(requestOptions: req, response: Response(requestOptions: req, data: body, statusCode: code));
    }

    test('reads FastAPI string detail', () {
      final e = ApiException.from(withBody({'detail': 'User not found'}, 404));
      expect(e.message, 'User not found');
      expect(e.statusCode, 404);
    });
    test('reads first validation error', () {
      final e = ApiException.from(withBody({'detail': [{'msg': 'field required'}]}, 422));
      expect(e.message, 'field required');
    });
    test('network failure has a readable message', () {
      final e = ApiException.from(DioException(requestOptions: RequestOptions(path: '/x')));
      expect(e.message, contains('Cannot reach the server'));
    });
  });
}
