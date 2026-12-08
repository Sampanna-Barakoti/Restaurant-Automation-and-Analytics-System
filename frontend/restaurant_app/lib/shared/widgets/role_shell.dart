import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../features/auth/bloc/auth_bloc.dart';
import '../models/user.dart';

class ShellDestination {
  const ShellDestination(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// Common frame for staff dashboards: app bar with the signed-in user and sign-out.
/// Navigation appears once a role has 2+ working sections: a side rail on wide
/// screens (tablet / desktop / kitchen display), a bottom bar on phones.
class RoleShell extends StatelessWidget {
  const RoleShell({
    super.key,
    required this.title,
    required this.body,
    this.destinations = const [],
    this.selectedIndex = 0,
    this.onDestinationSelected,
  });

  final String title;
  final Widget body;
  final List<ShellDestination> destinations;
  final int selectedIndex;
  final ValueChanged<int>? onDestinationSelected;

  static const wideBreakpoint = 840.0;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AuthBloc>().state;
    final user = state is Authenticated ? state.user : null;
    final wide = MediaQuery.sizeOf(context).width >= wideBreakpoint;
    final hasNav = destinations.length >= 2;

    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          if (user != null) _UserMenu(user: user),
          const SizedBox(width: 8),
        ],
      ),
      body: hasNav && wide
          ? Row(children: [
              NavigationRail(
                selectedIndex: selectedIndex,
                onDestinationSelected: onDestinationSelected,
                labelType: NavigationRailLabelType.all,
                destinations: [
                  for (final d in destinations)
                    NavigationRailDestination(icon: Icon(d.icon), label: Text(d.label)),
                ],
              ),
              const VerticalDivider(width: 1),
              Expanded(child: body),
            ])
          : body,
      bottomNavigationBar: hasNav && !wide
          ? NavigationBar(
              selectedIndex: selectedIndex,
              onDestinationSelected: onDestinationSelected,
              destinations: [
                for (final d in destinations) NavigationDestination(icon: Icon(d.icon), label: d.label),
              ],
            )
          : null,
    );
  }
}

class _UserMenu extends StatelessWidget {
  const _UserMenu({required this.user});
  final User user;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<void>(
      tooltip: 'Account',
      itemBuilder: (_) => [
        PopupMenuItem(
          enabled: false,
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(user.fullName),
            subtitle: Text('${user.email}\n${user.role.label}'),
          ),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          onTap: () => context.read<AuthBloc>().add(const AuthLogoutRequested()),
          child: const ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(Icons.logout),
            title: Text('Sign out'),
          ),
        ),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: CircleAvatar(
          child: Text(user.fullName.isEmpty ? '?' : user.fullName[0].toUpperCase()),
        ),
      ),
    );
  }
}
