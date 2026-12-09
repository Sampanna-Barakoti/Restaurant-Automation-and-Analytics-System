import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/api/api_client.dart';
import '../../../shared/models/load_status.dart';
import '../../customer/bloc/cart_cubit.dart';
import '../../customer/view/cart_page.dart';
import '../../customer/view/customer_menu_page.dart';
import '../../menu/bloc/menu_cubit.dart';
import '../../menu/data/menu_api.dart';
import '../../recommendations/data/suggestion.dart';
import '../data/order.dart';

/// Waiter picks dishes for a table (new order) or changes an order before cooking.
/// Reuses the customer menu and cart. Returns true when the order was sent.
class OrderEditorPage extends StatelessWidget {
  const OrderEditorPage({
    super.key,
    required this.title,
    required this.onSubmit,
    this.editing,
    this.menuApi,
    this.suggest,
  });

  final String title;
  final Future<void> Function(CartState cart) onSubmit;
  final Order? editing;
  final MenuApi? menuApi; // injectable for tests
  final SuggestFn? suggest;

  @override
  Widget build(BuildContext context) {
    return MultiBlocProvider(
      providers: [
        BlocProvider(create: (c) => MenuCubit(menuApi ?? MenuApi(c.read<ApiClient>()))..load()),
        BlocProvider(create: (_) => CartCubit()),
      ],
      child: BlocListener<MenuCubit, MenuState>(
        // Editing: fill the cart from the order once the menu is known.
        listenWhen: (a, b) => editing != null && a.status != LoadStatus.ready && b.status == LoadStatus.ready,
        listener: (context, menu) {
          final cart = context.read<CartCubit>();
          if (cart.state.lines.isNotEmpty) return;
          final byId = {for (final i in menu.items) i.id: i};
          for (final l in editing!.items) {
            final item = byId[l.menuItemId];
            if (item == null) continue;
            cart.setQuantity(item, l.quantity);
            if (l.specialInstructions != null) cart.setLineNote(item.id, l.specialInstructions!);
          }
        },
        child: Builder(builder: (context) {
          final count = context.select((CartCubit c) => c.state.count);
          return Scaffold(
            appBar: AppBar(title: Text(title)),
            body: Center(
              child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760), child: const CustomerMenuPage()),
            ),
            bottomNavigationBar: count == 0
                ? null
                : SafeArea(child: CartBar(onPressed: () => _review(context))),
          );
        }),
      ),
    );
  }

  Future<void> _review(BuildContext context) async {
    final sent = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => MultiBlocProvider(
        providers: [
          BlocProvider.value(value: context.read<CartCubit>()),
          BlocProvider.value(value: context.read<MenuCubit>()),
        ],
        child: CartPage(
          title: title,
          onSubmit: onSubmit,
          suggest: suggest,
          submitLabel: editing == null ? 'Send to kitchen' : 'Save changes',
          confirmMessage: editing == null
              ? 'This order goes straight to the kitchen.'
              : 'The kitchen will see the updated order.',
          successMessage: editing == null ? 'Order sent to the kitchen' : 'Order #${editing!.id} updated',
          showOrderNote: editing == null,
        ),
      ),
    ));
    if (sent == true && context.mounted) Navigator.of(context).pop(true);
  }
}
