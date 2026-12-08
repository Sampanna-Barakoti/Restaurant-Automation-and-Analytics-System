import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../features/auth/bloc/auth_bloc.dart';
import '../models/user.dart';
import 'role_shell.dart';

/// Landing screen for a staff role. Each role's real dashboard (orders, kitchen
/// queue, admin modules) replaces the body as those features are built in Phase 4.
class StaffHomeScreen extends StatelessWidget {
  const StaffHomeScreen({super.key, required this.role});
  final UserRole role;

  static const _descriptions = {
    UserRole.admin: 'Manage users, menu, inventory and reports.',
    UserRole.waiter: 'Take orders, accept customer orders and manage your tables.',
    UserRole.kitchen: 'See incoming orders and update their cooking status.',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final state = context.watch<AuthBloc>().state;
    final name = state is Authenticated ? state.user.fullName : '';

    return RoleShell(
      title: role.label,
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Welcome, $name', style: theme.textTheme.headlineSmall),
                const SizedBox(height: 8),
                Text(_descriptions[role]!, style: theme.textTheme.bodyLarge),
              ]),
            ),
          ),
        ],
      ),
    );
  }
}
