import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../../core/utils/money.dart';
import '../../../shared/models/load_status.dart';
import '../../../shared/widgets/feedback.dart';
import '../../../shared/widgets/menu_widgets.dart';
import '../../../shared/widgets/state_views.dart';
import '../../menu/data/menu_api.dart';
import '../../tables/data/tables_api.dart';
import '../bloc/orders_cubit.dart';
import '../data/order.dart';
import 'order_editor.dart';

/// Waiter board: orders waiting for confirmation first, then everything in progress.
class OrdersScreen extends StatelessWidget {
  const OrdersScreen({super.key, required this.tablesApi, this.menuApi});
  final TablesApi tablesApi;
  final MenuApi? menuApi; // injectable for tests

  Future<void> _newOrder(BuildContext context) async {
    final cubit = context.read<OrdersCubit>();
    List<DiningTable> tables = const [];
    final ok = await runAction(context, () async => tables = await tablesApi.list());
    if (!ok || !context.mounted) return;
    final table = await showDialog<DiningTable>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('Order for which table?'),
        children: [
          for (final t in tables.where((t) => t.status != TableStatus.outOfService))
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, t),
              child: Text('Table ${t.number}  ·  ${t.status.label}'),
            ),
        ],
      ),
    );
    if (table == null || !context.mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => OrderEditorPage(
        title: 'New order · Table ${table.number}',
        menuApi: menuApi,
        suggest: cubit.suggest,
        onSubmit: (cart) => cubit.place(table.id, cart.toApiLines(),
            note: cart.note.trim().isEmpty ? null : cart.note.trim()),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _newOrder(context),
        icon: const Icon(Icons.add),
        label: const Text('New order'),
      ),
      body: BlocConsumer<OrdersCubit, OrdersState>(
        listenWhen: (a, b) => b.notice != null && a.notice != b.notice,
        listener: (context, state) =>
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(state.notice!))),
        builder: (context, state) {
          final cubit = context.read<OrdersCubit>();
          if (state.status == LoadStatus.loading) return const LoadingView();
          if (state.status == LoadStatus.failure) return ErrorView(message: state.error!, onRetry: cubit.load);
          return RefreshIndicator(
            onRefresh: cubit.load,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
              children: [
                _Section('Needs confirmation', state.pending.length),
                if (state.pending.isEmpty) const _Hint('No new orders.'),
                for (final o in state.pending) _WaiterOrderCard(order: o, menuApi: menuApi),
                const SizedBox(height: 16),
                _Section('In progress', state.inProgress.length),
                if (state.inProgress.isEmpty) const _Hint('Nothing cooking right now.'),
                for (final o in state.inProgress) _WaiterOrderCard(order: o, menuApi: menuApi),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.title, this.count);
  final String title;
  final int count;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text('$title ($count)', style: Theme.of(context).textTheme.titleMedium),
      );
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Text(text, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
      );
}

Future<String?> _askReason(BuildContext context, {required String title, required String action}) {
  final ctrl = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        maxLength: 300,
        decoration: const InputDecoration(labelText: 'Reason (the customer sees this)'),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Back')),
        ListenableBuilder(
          listenable: ctrl,
          builder: (_, _) => FilledButton(
            onPressed: ctrl.text.trim().isEmpty ? null : () => Navigator.pop(c, ctrl.text.trim()),
            child: Text(action),
          ),
        ),
      ],
    ),
  );
}

class _WaiterOrderCard extends StatelessWidget {
  const _WaiterOrderCard({required this.order, this.menuApi});
  final Order order;
  final MenuApi? menuApi;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cubit = context.read<OrdersCubit>();
    final o = order;
    final canEdit = o.status == OrderStatus.pending || o.status == OrderStatus.accepted;

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              child: Text('Table ${o.tableNumber} · #${o.id}', style: theme.textTheme.titleMedium),
            ),
            Text(DateFormat.jm().format(o.createdAt), style: theme.textTheme.bodySmall),
          ]),
          const SizedBox(height: 4),
          Text(
            '${o.status.customerLabel}${o.source == 'waiter' ? ' · placed by staff' : ''}',
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.primary),
          ),
          const SizedBox(height: 8),
          for (final l in o.items)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(padding: const EdgeInsets.only(top: 3), child: VegBadge(isVeg: l.isVegetarian, size: 12)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('${l.quantity} × ${l.name}'
                      '${l.specialInstructions != null ? '\n   “${l.specialInstructions}”' : ''}'),
                ),
              ]),
            ),
          if (o.specialInstructions != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('Note: ${o.specialInstructions}', style: const TextStyle(fontStyle: FontStyle.italic)),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(Money.format(o.subtotalPaisa), style: theme.textTheme.titleSmall),
          ),
          const SizedBox(height: 8),
          Wrap(alignment: WrapAlignment.end, spacing: 8, runSpacing: 8, children: [
            if (canEdit)
              TextButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => OrderEditorPage(
                    title: 'Edit order #${o.id} · Table ${o.tableNumber}',
                    editing: o,
                    menuApi: menuApi,
                    suggest: cubit.suggest,
                    onSubmit: (cart) => cubit.editItems(o.id, cart.toApiLines()),
                  ),
                )),
                child: const Text('Edit'),
              ),
            if (o.status == OrderStatus.pending) ...[
              OutlinedButton(
                onPressed: () async {
                  final reason = await _askReason(context, title: 'Reject order #${o.id}?', action: 'Reject');
                  if (reason != null && context.mounted) {
                    await runAction(context, () => cubit.reject(o.id, reason), success: 'Order rejected');
                  }
                },
                child: const Text('Reject'),
              ),
              FilledButton(
                onPressed: () => runAction(context, () => cubit.accept(o.id), success: 'Sent to the kitchen'),
                child: const Text('Accept'),
              ),
            ],
            if (o.status == OrderStatus.accepted)
              OutlinedButton(
                onPressed: () async {
                  final reason = await _askReason(context, title: 'Cancel order #${o.id}?', action: 'Cancel order');
                  if (reason != null && context.mounted) {
                    await runAction(context, () => cubit.cancel(o.id, reason), success: 'Order cancelled');
                  }
                },
                child: const Text('Cancel order'),
              ),
            if (o.status == OrderStatus.ready)
              FilledButton(
                onPressed: () => runAction(context, () => cubit.served(o.id), success: 'Marked as served'),
                child: const Text('Mark served'),
              ),
          ]),
        ]),
      ),
    );
  }
}
