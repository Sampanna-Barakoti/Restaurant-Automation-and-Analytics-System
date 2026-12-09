import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import 'core/api/api_client.dart';
import 'core/api/token_storage.dart';
import 'core/router/app_router.dart';
import 'core/theme/app_theme.dart';
import 'features/auth/bloc/auth_bloc.dart';
import 'features/auth/data/auth_repository.dart';

void main() {
  final api = ApiClient(tokens: TokenStorage());
  runApp(RestaurantApp(api: api, authRepository: AuthRepository(api)));
}

class RestaurantApp extends StatefulWidget {
  const RestaurantApp({super.key, required this.api, required this.authRepository});

  final ApiClient api;
  final AuthRepository authRepository;

  @override
  State<RestaurantApp> createState() => _RestaurantAppState();
}

class _RestaurantAppState extends State<RestaurantApp> {
  late final AuthBloc _auth = AuthBloc(widget.authRepository)..add(const AuthStarted());
  late final GoRouter _router = buildRouter(_auth);

  @override
  void dispose() {
    _router.dispose();
    _auth.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiRepositoryProvider(
      providers: [
        RepositoryProvider.value(value: widget.api),
        RepositoryProvider.value(value: widget.authRepository),
      ],
      child: BlocProvider.value(
        value: _auth,
        child: MaterialApp.router(
          title: 'Restaurant Automation',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.light(),
          routerConfig: _router,
        ),
      ),
    );
  }
}
