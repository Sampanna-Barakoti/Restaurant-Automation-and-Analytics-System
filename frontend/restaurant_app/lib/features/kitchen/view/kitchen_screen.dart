import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../../shared/models/load_status.dart';
import '../../../shared/widgets/feedback.dart';
import '../../../shared/widgets/menu_widgets.dart';
import '../../../shared/widgets/state_views.dart';
import '../../orders/bloc/orders_cubit.dart';
import '../../orders/data/order.dart';

/// Kitchen display: New → Cooking → Ready. Side-by-side columns on a wide screen, stacked on a phone.
class KitchenScreen extends StatelessWidget {
  const KitchenScreen({super.key});

  static const _columns = [
    (status: OrderStatus.accepted, title: 'New', action: 'Start cooking'),
    (status: OrderStatus.preparing, title: 'Cooking', action: 'Ready'),
    (status: OrderStatus.ready, title: 'Ready for pickup', action: null),
  ];

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<OrdersCubit, OrdersState>(
      builder: (context, state) {
        final cubit = context.read<OrdersCubit>();
        if (state.status == LoadStatus.loading) return const LoadingView();
        if (state.status == LoadStatus.failure) return ErrorView(message: state.error!, onRetry: cubit.load);

        List<Widget> column(({OrderStatus status, String title, String? action}) c) {
          final orders = state.orders.where((o) => o.status == c.status).toList();
          return [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
              child: Text('${c.title} (${orders.length})', style: Theme.of(context).textTheme.titleLarge),
            ),
            if (orders.isEmpty)
              const Padding(padding: EdgeInsets.all(8), child: Text('—')),
            for (final o in orders) _Ticket(order: o, action: c.action),
          ];
        }

        return LayoutBuilder(builder: (context, box) {
          if (box.maxWidth >= 840) {
            return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final c in _columns)
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: cubit.load,
                    child: ListView(padding: const EdgeInsets.all(8), children: column(c)),
                  ),
                ),
            ]);
          }
          return RefreshIndicator(
            onRefresh: cubit.load,
            child: ListView(
              padding: const EdgeInsets.all(12),
              children: [for (final c in _columns) ...column(c)],
            ),
          );
        });
      },
    );
  }
}

class _Ticket extends StatelessWidget {
  const _Ticket({required this.order, required this.action});
  final Order order;
  final String? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cubit = context.read<OrdersCubit>();
    final o = order;
    return Card(
      margin: const EdgeInsets.all(4),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text('Table ${o.tableNumber}', style: theme.textTheme.headlineSmall)),
            Text('#${o.id} · ${DateFormat.jm().format(o.createdAt)}', style: theme.textTheme.bodySmall),
          ]),
          const Divider(),
          for (final l in o.items)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${l.quantity}×', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                const SizedBox(width: 8),
                Padding(padding: const EdgeInsets.only(top: 4), child: VegBadge(isVeg: l.isVegetarian, size: 12)),
                const SizedBox(width: 6),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(l.name, style: theme.textTheme.titleMedium),
                    if (l.specialInstructions != null)
                      Text(l.specialInstructions!,
                          style: TextStyle(color: theme.colorScheme.error, fontWeight: FontWeight.w600)),
                  ]),
                ),
              ]),
            ),
          if (o.specialInstructions != null)
            Container(
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.all(8),
              color: theme.colorScheme.errorContainer,
              child: Text('Note: ${o.specialInstructions}', style: TextStyle(color: theme.colorScheme.onErrorContainer)),
            ),
          if (action != null) ...[
            const SizedBox(height: 12),
            FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
              onPressed: () => runAction(
                context,
                () => o.status == OrderStatus.accepted ? cubit.startCooking(o.id) : cubit.ready(o.id),
              ),
              child: Text(action!),
            ),
          ],
        ]),
      ),
    );
  }
}
