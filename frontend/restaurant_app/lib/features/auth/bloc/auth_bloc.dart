import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../shared/models/user.dart';
import '../data/auth_repository.dart';

// ---- Events ----------------------------------------------------------------

sealed class AuthEvent {
  const AuthEvent();
}

class AuthStarted extends AuthEvent {
  const AuthStarted();
}

class AuthLoginRequested extends AuthEvent {
  const AuthLoginRequested(this.email, this.password);
  final String email;
  final String password;
}

class AuthLogoutRequested extends AuthEvent {
  const AuthLogoutRequested();
}

class _AuthSessionExpired extends AuthEvent {
  const _AuthSessionExpired();
}

// ---- States ----------------------------------------------------------------

sealed class AuthState extends Equatable {
  const AuthState();
  @override
  List<Object?> get props => [];
}

/// Session not checked yet (app start).
class AuthUnknown extends AuthState {
  const AuthUnknown();
}

class Authenticated extends AuthState {
  const Authenticated(this.user);
  final User user;
  @override
  List<Object?> get props => [user];
}

class Unauthenticated extends AuthState {
  const Unauthenticated({this.submitting = false, this.error});
  final bool submitting;
  final String? error;
  @override
  List<Object?> get props => [submitting, error];
}

// ---- Bloc ------------------------------------------------------------------

class AuthBloc extends Bloc<AuthEvent, AuthState> {
  AuthBloc(this._repo) : super(const AuthUnknown()) {
    on<AuthStarted>(_onStarted);
    on<AuthLoginRequested>(_onLogin);
    on<AuthLogoutRequested>(_onLogout);
    on<_AuthSessionExpired>((_, emit) =>
        emit(const Unauthenticated(error: 'Your session has expired. Please sign in again.')));
    _expiredSub = _repo.sessionExpired.listen((_) => add(const _AuthSessionExpired()));
  }

  final AuthRepository _repo;
  late final StreamSubscription<void> _expiredSub;

  Future<void> _onStarted(AuthStarted event, Emitter<AuthState> emit) async {
    try {
      final user = await _repo.restoreSession();
      emit(user == null ? const Unauthenticated() : Authenticated(user));
    } catch (e) {
      emit(Unauthenticated(error: e.toString()));
    }
  }

  Future<void> _onLogin(AuthLoginRequested event, Emitter<AuthState> emit) async {
    emit(const Unauthenticated(submitting: true));
    try {
      emit(Authenticated(await _repo.login(event.email, event.password)));
    } catch (e) {
      emit(Unauthenticated(error: e.toString()));
    }
  }

  Future<void> _onLogout(AuthLogoutRequested event, Emitter<AuthState> emit) async {
    await _repo.logout();
    emit(const Unauthenticated());
  }

  @override
  Future<void> close() {
    _expiredSub.cancel();
    return super.close();
  }
}
