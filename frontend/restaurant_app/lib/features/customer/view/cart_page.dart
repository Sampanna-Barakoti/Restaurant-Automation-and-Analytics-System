import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/utils/money.dart';
import '../../../shared/widgets/feedback.dart';
import '../../../shared/widgets/menu_widgets.dart';
import '../../menu/bloc/menu_cubit.dart';
import '../bloc/cart_cubit.dart';
import 'customer_menu_page.dart';

/// Sticky bar under the menu: item count, running total, open cart.
class CartBar extends StatelessWidget {
  const CartBar({super.key, required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final cart = context.watch<CartCubit>().state;
    return SafeArea(
      top: false,
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: FilledButton(
          onPressed: onPressed,
          child: Row(children: [
            Text('${cart.count} item${cart.count == 1 ? '' : 's'}'),
            const SizedBox(width: 12),
            Expanded(
              child: Text('View order · ${Money.format(cart.totalPaisa)}',
                  textAlign: TextAlign.end, overflow: TextOverflow.ellipsis),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Cart review. "Place order" shows a confirmation summary before anything is sent.
/// Shared by the customer app and the waiter's order editor through [onSubmit].
class CartPage extends StatefulWidget {
  const CartPage({
    super.key,
    required this.onSubmit,
    this.title = 'Your order',
    this.submitLabel = 'Place order',
    this.confirmMessage = 'A waiter will confirm your order before it goes to the kitchen.',
    this.successMessage = 'Order sent! A waiter will confirm it shortly.',
    this.showOrderNote = true,
  });

  /// Sends the cart. Throws ApiException on failure (shown as a snackbar, cart kept).
  final Future<void> Function(CartState cart) onSubmit;
  final String title, submitLabel, confirmMessage, successMessage;
  final bool showOrderNote;

  @override
  State<CartPage> createState() => _CartPageState();
}

class _CartPageState extends State<CartPage> {
  bool _placing = false;

  Future<void> _confirmAndPlace() async {
    final cart = context.read<CartCubit>().state;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Confirm your order'),
        content: SizedBox(
          width: 360,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final l in cart.lines)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(children: [
                  Expanded(child: Text('${l.quantity} × ${l.item.name}')),
                  Text(Money.format(l.totalPaisa)),
                ]),
              ),
            const Divider(),
            Row(children: [
              const Expanded(child: Text('Subtotal', style: TextStyle(fontWeight: FontWeight.w700))),
              Text(Money.format(cart.totalPaisa), style: const TextStyle(fontWeight: FontWeight.w700)),
            ]),
            const SizedBox(height: 12),
            Text(widget.confirmMessage),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep editing')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Confirm order')),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() => _placing = true);
    final cartCubit = context.read<CartCubit>();
    final placed = await runAction(context, () => widget.onSubmit(cart), success: widget.successMessage);
    if (!mounted) return;
    if (placed) {
      cartCubit.clear();
      Navigator.pop(context, true);
    } else {
      setState(() => _placing = false);
      context.read<MenuCubit>().load(); // e.g. something sold out meanwhile
    }
  }

  @override
  Widget build(BuildContext context) {
    final cart = context.watch<CartCubit>().state;
    final cubit = context.read<CartCubit>();
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: cart.lines.isEmpty
          ? const Center(child: Text('Your cart is empty.'))
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    for (final l in cart.lines)
                      Card(
                        margin: const EdgeInsets.only(bottom: 12),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            Row(children: [
                              VegBadge(isVeg: l.item.isVegetarian),
                              const SizedBox(width: 8),
                              Expanded(child: Text(l.item.name, style: theme.textTheme.titleMedium)),
                              Text(Money.format(l.totalPaisa), style: theme.textTheme.titleMedium),
                            ]),
                            const SizedBox(height: 8),
                            Row(children: [
                              SizedBox(
                                width: 132,
                                child: QuantityStepper(
                                  quantity: l.quantity,
                                  label: l.item.name,
                                  onChanged: (q) => cubit.setQuantity(l.item, q),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: TextFormField(
                                  initialValue: l.note,
                                  maxLength: 300,
                                  decoration: const InputDecoration(
                                      hintText: 'Note (e.g. less spicy)', isDense: true, counterText: ''),
                                  onChanged: (v) => cubit.setLineNote(l.item.id, v),
                                ),
                              ),
                            ]),
                          ]),
                        ),
                      ),
                    if (widget.showOrderNote)
                      TextFormField(
                        initialValue: cart.note,
                        maxLength: 500,
                        maxLines: 2,
                        decoration: const InputDecoration(labelText: 'Note for the whole order (optional)'),
                        onChanged: cubit.setNote,
                      ),
                    const SizedBox(height: 8),
                    Row(children: [
                      Expanded(child: Text('Subtotal', style: theme.textTheme.titleLarge)),
                      Text(Money.format(cart.totalPaisa), style: theme.textTheme.titleLarge),
                    ]),
                    const SizedBox(height: 4),
                    Text('Service charge and VAT are added to the final bill.', style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
            ),
      bottomNavigationBar: cart.lines.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: FilledButton(
                  onPressed: _placing ? null : _confirmAndPlace,
                  child: Text(_placing ? 'Sending…' : widget.submitLabel),
                ),
              ),
            ),
    );
  }
}
