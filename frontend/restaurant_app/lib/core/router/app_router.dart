import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../features/admin/bloc/users_cubit.dart';
import '../../features/analytics/data/analytics_api.dart';
import '../../features/analytics/data/insights_api.dart';
import '../../features/analytics/view/analytics_home.dart';
import '../../features/admin/data/users_api.dart';
import '../../features/admin/view/settings_screen.dart';
import '../../features/admin/view/staff_screen.dart';
import '../../features/auth/bloc/auth_bloc.dart';
import '../../features/auth/view/login_screen.dart';
import '../../features/billing/data/billing_api.dart';
import '../../features/billing/view/bills_screen.dart';
import '../../features/customer/view/customer_app.dart';
import '../../features/offers/data/offers_api.dart';
import '../../features/offers/view/offers_admin_screen.dart';
import '../../features/inventory/data/inventory_api.dart';
import '../../features/inventory/view/inventory_screen.dart';
import '../../features/kitchen/view/availability_screen.dart';
import '../../features/kitchen/view/kitchen_screen.dart';
import '../../features/menu/bloc/menu_cubit.dart';
import '../../features/menu/data/menu_api.dart';
import '../../features/menu/view/menu_admin_screen.dart';
import '../../features/orders/bloc/orders_cubit.dart';
import '../../features/orders/data/orders_api.dart';
import '../../features/orders/view/orders_screen.dart';
import '../../features/tables/bloc/tables_cubit.dart';
import '../../features/waste/data/waste_api.dart';
import '../../features/waste/view/waste_screen.dart';
import '../../features/tables/data/tables_api.dart';
import '../../features/tables/view/tables_screen.dart';
import '../../shared/models/user.dart';
import '../../shared/widgets/role_shell.dart';
import '../../shared/widgets/state_views.dart';
import '../api/api_client.dart';
import '../api/live_updates.dart';

/// Admin sections, in navigation order. Add a section here as each admin module is built.
const _adminSections = [
  (path: '/admin/tables', dest: ShellDestination('Tables', Icons.table_restaurant_outlined)),
  (path: '/admin/menu', dest: ShellDestination('Menu', Icons.restaurant_menu)),
  (path: '/admin/offers', dest: ShellDestination('Offers', Icons.local_offer_outlined)),
  (path: '/admin/inventory', dest: ShellDestination('Inventory', Icons.kitchen_outlined)),
  (path: '/admin/analytics', dest: ShellDestination('Analytics', Icons.insights_outlined)),
  (path: '/admin/bills', dest: ShellDestination('Bills', Icons.receipt_long)),
  (path: '/admin/staff', dest: ShellDestination('Staff', Icons.people_outline)),
  (path: '/admin/settings', dest: ShellDestination('Settings', Icons.settings_outlined)),
];

const _waiterSections = [
  (path: '/waiter/orders', dest: ShellDestination('Orders', Icons.receipt_long)),
  (path: '/waiter/tables', dest: ShellDestination('Tables', Icons.table_restaurant_outlined)),
];

const _kitchenSections = [
  (path: '/kitchen/orders', dest: ShellDestination('Orders', Icons.soup_kitchen_outlined)),
  (path: '/kitchen/menu', dest: ShellDestination('Menu availability', Icons.no_meals_outlined)),
  (path: '/kitchen/waste', dest: ShellDestination('Waste', Icons.delete_sweep_outlined)),
];

/// Active orders with live server push (waiter board and kitchen display).
OrdersCubit _liveOrders(BuildContext c) {
  final api = c.read<ApiClient>();
  return OrdersCubit(OrdersApi(api), live: LiveUpdates.staff(api))..load();
}

Widget _tablesBoard(BuildContext context, {required bool canManage}) => BlocProvider(
      create: (c) => TablesCubit(TablesApi(c.read<ApiClient>()))..load(),
      child: TablesScreen(canManage: canManage),
    );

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

      // Customer (public: the table QR code links here)
      GoRoute(path: '/t/:token', builder: (_, s) => CustomerApp(qrToken: s.pathParameters['token']!)),

      // Admin
      GoRoute(path: '/admin', redirect: (_, _) => _adminSections.first.path),
      ShellRoute(
        builder: (context, state, child) {
          final index = _adminSections.indexWhere((s) => state.matchedLocation.startsWith(s.path));
          return RoleShell(
            title: UserRole.admin.label,
            destinations: [for (final s in _adminSections) s.dest],
            selectedIndex: index < 0 ? 0 : index,
            onDestinationSelected: (i) => context.go(_adminSections[i].path),
            body: child,
          );
        },
        routes: [
          GoRoute(path: '/admin/tables', builder: (c, _) => _tablesBoard(c, canManage: true)),
          GoRoute(
            path: '/admin/menu',
            builder: (c, _) => BlocProvider(
              create: (c) => MenuCubit(MenuApi(c.read<ApiClient>()), includeInactive: true)..load(),
              child: const MenuAdminScreen(),
            ),
          ),
          GoRoute(path: '/admin/offers', builder: (c, _) => OffersAdminScreen(api: OffersApi(c.read<ApiClient>()))),
          GoRoute(path: '/admin/inventory', builder: (_, _) => const InventoryScreen()),
          GoRoute(
            path: '/admin/analytics',
            builder: (c, _) => AnalyticsHome(
              api: AnalyticsApi(c.read<ApiClient>()),
              menu: MenuApi(c.read<ApiClient>()),
              insights: InsightsApi(c.read<ApiClient>()),
            ),
          ),
          GoRoute(path: '/admin/bills', builder: (c, _) => BillsScreen(api: BillingApi(c.read<ApiClient>()))),
          GoRoute(path: '/admin/settings', builder: (c, _) => SettingsScreen(api: BillingApi(c.read<ApiClient>()))),
          GoRoute(
            path: '/admin/staff',
            builder: (c, _) => BlocProvider(
              create: (c) => UsersCubit(UsersApi(c.read<ApiClient>()))..load(),
              child: const StaffScreen(),
            ),
          ),
        ],
      ),

      // Waiter
      GoRoute(path: '/waiter', redirect: (_, _) => _waiterSections.first.path),
      ShellRoute(
        builder: (context, state, child) {
          final index = _waiterSections.indexWhere((s) => state.matchedLocation.startsWith(s.path));
          return RoleShell(
            title: UserRole.waiter.label,
            destinations: [for (final s in _waiterSections) s.dest],
            selectedIndex: index < 0 ? 0 : index,
            onDestinationSelected: (i) => context.go(_waiterSections[i].path),
            body: child,
          );
        },
        routes: [
          GoRoute(
            path: '/waiter/orders',
            builder: (c, _) => BlocProvider(
              create: _liveOrders,
              child: OrdersScreen(tablesApi: TablesApi(c.read<ApiClient>())),
            ),
          ),
          GoRoute(path: '/waiter/tables', builder: (c, _) => _tablesBoard(c, canManage: false)),
        ],
      ),

      // Kitchen
      GoRoute(path: '/kitchen', redirect: (_, _) => _kitchenSections.first.path),
      ShellRoute(
        builder: (context, state, child) {
          final index = _kitchenSections.indexWhere((s) => state.matchedLocation.startsWith(s.path));
          return RoleShell(
            title: UserRole.kitchen.label,
            destinations: [for (final s in _kitchenSections) s.dest],
            selectedIndex: index < 0 ? 0 : index,
            onDestinationSelected: (i) => context.go(_kitchenSections[i].path),
            body: child,
          );
        },
        routes: [
          GoRoute(
            path: '/kitchen/orders',
            builder: (c, _) => BlocProvider(create: _liveOrders, child: const KitchenScreen()),
          ),
          GoRoute(
            path: '/kitchen/waste',
            builder: (c, _) {
              final api = c.read<ApiClient>();
              return WasteScreen(api: WasteApi(api), inventory: InventoryApi(api), menu: MenuApi(api), showSummary: false);
            },
          ),
          GoRoute(
            path: '/kitchen/menu',
            builder: (c, _) => BlocProvider(
              create: (c) => MenuCubit(MenuApi(c.read<ApiClient>()))..load(),
              child: const AvailabilityScreen(),
            ),
          ),
        ],
      ),
    ],
  );
}

/// Pure function so it can be unit-tested without widgets.
String? authRedirect(AuthState auth, String location) {
  if (location.startsWith('/t/')) return null; // customer pages need no staff login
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
