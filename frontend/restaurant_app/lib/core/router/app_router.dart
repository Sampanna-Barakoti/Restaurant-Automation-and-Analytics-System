import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../features/auth/bloc/auth_bloc.dart';
import '../../features/auth/view/login_screen.dart';
import '../../shared/models/user.dart';
import '../../shared/widgets/staff_home.dart';
import '../../shared/widgets/state_views.dart';

/// Role-aware routing. This only shapes navigation; the backend enforces every permission.
GoRouter buildRouter(AuthBloc auth) {
  return GoRouter(
    initialLocation: '/splash',
    refreshListenable: _StreamListenable(auth.stream),
    redirect: (context, state) => authRedirect(auth.state, state.matchedLocation),
    routes: [
      GoRoute(
          path: '/splash',
          builder: (_, _) => const Scaffold(body: LoadingView(message: 'Starting…'))),
      GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
      for (final role in UserRole.values)
        GoRoute(path: role.homePath, builder: (_, _) => StaffHomeScreen(role: role)),
    ],
  );
}

/// Pure function so it can be unit-tested without widgets.
String? authRedirect(AuthState auth, String location) {
  return switch (auth) {
    AuthUnknown() => location == '/splash' ? null : '/splash',
    Unauthenticated() => location == '/login' ? null : '/login',
    // Staff may only be inside their own role's area.
    Authenticated(:final user) =>
      location.startsWith(user.role.homePath) ? null : user.role.homePath,
  };
}

class _StreamListenable extends ChangeNotifier {
  _StreamListenable(Stream<dynamic> stream) {
    _sub = stream.listen((_) => notifyListeners());
  }
  late final StreamSubscription<dynamic> _sub;

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }
}
