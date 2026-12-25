import '../../../core/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../../core/utils/money.dart';
import '../../../shared/widgets/feedback.dart';
import '../../../shared/widgets/menu_widgets.dart';
import '../../../shared/widgets/state_views.dart';
import '../../orders/data/order.dart';
import '../bloc/customer_cubit.dart';

/// The customer's orders for this visit, with live progress (refreshed periodically).
class CustomerOrdersPage extends StatelessWidget {
  const CustomerOrdersPage({super.key});

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<CustomerCubit>();
    return BlocBuilder<CustomerCubit, CustomerState>(
      builder: (context, state) => RefreshIndicator(
        onRefresh: cubit.refresh,
        child: state.orders.isEmpty
            ? ListView(children: const [
                SizedBox(height: 120),
                EmptyView(icon: Icons.receipt_long_outlined, message: 'No orders yet. Browse the menu to order.'),
              ])
            : ListView.separated(
                padding: const EdgeInsets.all(16),
                itemCount: state.orders.length,
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (_, i) => _OrderCard(order: state.orders[i]),
              ),
      ),
    );
  }
}

class _OrderCard extends StatelessWidget {
  const _OrderCard({required this.order});
  final Order order;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final o = order;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Order #${o.id}', style: theme.textTheme.titleMedium),
                Text(DateFormat.jm().format(o.createdAt), style: theme.textTheme.bodySmall),
              ]),
            ),
            const SizedBox(width: 8),
            Flexible(child: _StatusChip(status: o.status)),
          ]),
          const SizedBox(height: 12),
          if (!o.status.isClosed || o.status == OrderStatus.completed) _Progress(status: o.status),
          if (o.statusReason != null && (o.status == OrderStatus.rejected || o.status == OrderStatus.cancelled))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text('Reason: ${o.statusReason}', style: TextStyle(color: theme.colorScheme.error)),
            ),
          for (final l in o.items)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(padding: const EdgeInsets.only(top: 2), child: VegBadge(isVeg: l.isVegetarian, size: 12)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('${l.quantity} × ${l.name}'
                      '${l.specialInstructions != null ? '\n   ${l.specialInstructions}' : ''}'),
                ),
                Text(Money.format(l.lineTotalPaisa)),
              ]),
            ),
          const Divider(),
          Row(children: [
            Expanded(child: Text('Subtotal', style: theme.textTheme.titleSmall)),
            Text(Money.format(o.subtotalPaisa), style: theme.textTheme.titleSmall),
          ]),
          if (o.status == OrderStatus.pending)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () async {
                  final yes = await confirm(context,
                      title: 'Cancel order #${o.id}?',
                      message: 'You can cancel until a waiter confirms the order.',
                      action: 'Cancel order');
                  if (yes && context.mounted) {
                    await runAction(context, () => context.read<CustomerCubit>().cancel(o.id),
                        success: 'Order cancelled');
                  }
                },
                child: const Text('Cancel order'),
              ),
            ),
        ]),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.status});
  final OrderStatus status;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (bg, fg) = switch (status) {
      OrderStatus.rejected || OrderStatus.cancelled => (scheme.errorContainer, scheme.onErrorContainer),
      OrderStatus.ready => (AppColors.okSurface, AppColors.ok),
      _ => (scheme.secondaryContainer, scheme.onSecondaryContainer),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(16)),
      child: Text(status.customerLabel, style: TextStyle(color: fg, fontWeight: FontWeight.w600, fontSize: 12)),
    );
  }
}

/// Five-step progress: confirmation -> kitchen -> cooking -> ready -> served.
class _Progress extends StatelessWidget {
  const _Progress({required this.status});
  final OrderStatus status;

  static const _labels = ['Confirm', 'Kitchen', 'Cooking', 'Ready', 'Served'];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reached = status == OrderStatus.completed ? OrderStatus.flow.length - 1 : OrderStatus.flow.indexOf(status);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Semantics(
        label: 'Order progress: ${status.customerLabel}',
        child: Row(children: [
          for (var i = 0; i < _labels.length; i++)
            Expanded(
              child: Column(children: [
                Container(
                  height: 8,
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  decoration: BoxDecoration(
                    color: i <= reached ? scheme.primary : scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(height: 4),
                Text(_labels[i],
                    style: TextStyle(
                        fontSize: 11,
                        color: i <= reached ? scheme.onSurface : scheme.onSurfaceVariant,
                        fontWeight: i == reached ? FontWeight.w600 : FontWeight.normal)),
              ]),
            ),
        ]),
      ),
    );
  }
}
