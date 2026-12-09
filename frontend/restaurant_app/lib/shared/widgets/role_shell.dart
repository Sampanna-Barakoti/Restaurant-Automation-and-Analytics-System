import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../features/auth/bloc/auth_bloc.dart';
import '../models/user.dart';
import 'demo_banner.dart';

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
    final body = Column(children: [const DemoBanner(), Expanded(child: this.body)]);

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
      bottomNavigationBar: hasNav && !wide ? _bottomBar(context) : null,
    );
  }

  /// Phones fit about five tabs; past that the first four stay and the rest go under "More".
  static const _maxTabs = 5;

  Widget _bottomBar(BuildContext context) {
    final overflow = destinations.length > _maxTabs;
    final shown = overflow ? destinations.take(_maxTabs - 1).toList() : destinations;
    return NavigationBar(
      selectedIndex: math.min(selectedIndex, shown.length),
      onDestinationSelected: (i) async {
        if (i < shown.length) return onDestinationSelected?.call(i);
        final picked = await showModalBottomSheet<int>(
          context: context,
          builder: (sheet) => SafeArea(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (var j = shown.length; j < destinations.length; j++)
                ListTile(
                  leading: Icon(destinations[j].icon),
                  title: Text(destinations[j].label),
                  selected: j == selectedIndex,
                  onTap: () => Navigator.pop(sheet, j),
                ),
            ]),
          ),
        );
        if (picked != null) onDestinationSelected?.call(picked);
      },
      destinations: [
        for (final d in shown) NavigationDestination(icon: Icon(d.icon), label: d.label),
        if (overflow) const NavigationDestination(icon: Icon(Icons.more_horiz), label: 'More'),
      ],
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
