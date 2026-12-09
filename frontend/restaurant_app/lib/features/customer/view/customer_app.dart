import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/live_updates.dart';
import '../../../shared/models/load_status.dart';
import '../../../shared/widgets/state_views.dart';
import '../../menu/bloc/menu_cubit.dart';
import '../../menu/data/menu_api.dart';
import '../bloc/cart_cubit.dart';
import '../bloc/customer_cubit.dart';
import '../data/customer_api.dart';
import 'cart_page.dart';
import 'customer_menu_page.dart';
import 'customer_orders_page.dart';

/// Entry point for the table QR link (`/t/<qr_token>`). No login: the QR token identifies the table.
class CustomerApp extends StatelessWidget {
  const CustomerApp({
    super.key,
    required this.qrToken,
    this.customerApi,
    this.menuApi,
    this.live,
  });

  final String qrToken;
  final CustomerApi? customerApi; // injectable for tests
  final MenuApi? menuApi;
  final LiveUpdates? live;

  @override
  Widget build(BuildContext context) {
    final api = context.read<ApiClient>();
    return MultiBlocProvider(
      providers: [
        BlocProvider(
          create: (_) {
            final customer = customerApi ?? CustomerApi(api);
            // No socket in tests unless one is injected.
            final updates =
                live ??
                (customerApi == null
                    ? LiveUpdates.customer(api, () async => customer.token)
                    : null);
            return CustomerCubit(customer, qrToken, live: updates)..start();
          },
        ),
        BlocProvider(create: (_) => MenuCubit(menuApi ?? MenuApi(api))..load()),
        BlocProvider(create: (_) => CartCubit()),
      ],
      child: BlocBuilder<CustomerCubit, CustomerState>(
        buildWhen: (a, b) =>
            a.status != b.status ||
            a.visit?.sessionId != b.visit?.sessionId ||
            a.ended != b.ended,
        builder: (context, state) => state.ended
            ? Scaffold(
                body: EmptyView(
                  icon: Icons.check_circle_outline,
                  message: 'Thank you for dining with us! Your bill has been settled.',
                  action: FilledButton(
                    onPressed: context.read<CustomerCubit>().start,
                    child: const Text('Start a new order'),
                  ),
                ),
              )
            : switch (state.status) {
                LoadStatus.loading => const Scaffold(
                  body: LoadingView(message: 'Finding your table…'),
                ),
                LoadStatus.failure => Scaffold(
                  body: ErrorView(
                    message: state.error!,
                    onRetry: context.read<CustomerCubit>().start,
                  ),
                ),
                LoadStatus.ready => _CustomerHome(
                  tableNumber: state.visit!.tableNumber,
                ),
              },
      ),
    );
  }
}

class _CustomerHome extends StatefulWidget {
  const _CustomerHome({required this.tableNumber});
  final int tableNumber;

  @override
  State<_CustomerHome> createState() => _CustomerHomeState();
}

class _CustomerHomeState extends State<_CustomerHome> {
  int _tab = 0;

  Future<void> _openCart() async {
    final placed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => MultiBlocProvider(
          providers: [
            BlocProvider.value(value: context.read<CartCubit>()),
            BlocProvider.value(value: context.read<CustomerCubit>()),
            BlocProvider.value(value: context.read<MenuCubit>()),
          ],
          child: CartPage(
            suggest: context.read<CustomerCubit>().suggest,
            onSubmit: (cart) => context.read<CustomerCubit>().place(
              cart.toApiLines(),
              note: cart.note.trim().isEmpty ? null : cart.note.trim(),
            ),
          ),
        ),
      ),
    );
    if (placed == true && mounted) setState(() => _tab = 1);
  }

  @override
  Widget build(BuildContext context) {
    final active = context.select((CustomerCubit c) => c.state.activeOrders);
    final cart = context.watch<CartCubit>().state;

    return Scaffold(
      appBar: AppBar(
        title: Text('Table ${widget.tableNumber}'),
        actions: [
          IconButton(
            tooltip: 'Cart',
            onPressed: cart.count == 0 ? null : _openCart,
            icon: Badge(
              isLabelVisible: cart.count > 0,
              label: Text('${cart.count}'),
              child: const Icon(Icons.shopping_bag_outlined),
            ),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: IndexedStack(
            index: _tab,
            children: const [CustomerMenuPage(), CustomerOrdersPage()],
          ),
        ),
      ),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_tab == 0 && cart.count > 0) CartBar(onPressed: _openCart),
          NavigationBar(
            selectedIndex: _tab,
            onDestinationSelected: (i) => setState(() => _tab = i),
            destinations: [
              const NavigationDestination(
                icon: Icon(Icons.restaurant_menu),
                label: 'Menu',
              ),
              NavigationDestination(
                icon: Badge(
                  isLabelVisible: active > 0,
                  label: Text('$active'),
                  child: const Icon(Icons.receipt_long),
                ),
                label: 'My orders',
              ),
            ],
          ),
        ],
      ),
    );
  }
}
