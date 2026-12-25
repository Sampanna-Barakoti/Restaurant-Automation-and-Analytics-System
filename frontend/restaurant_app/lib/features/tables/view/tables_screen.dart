import '../../../core/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../core/api/api_client.dart';
import '../../../shared/models/load_status.dart';
import '../../../shared/models/user.dart';
import '../../../shared/widgets/feedback.dart';
import '../../../shared/widgets/state_views.dart';
import '../../admin/data/users_api.dart';
import '../../auth/bloc/auth_bloc.dart';
import '../../billing/data/billing_api.dart';
import '../../billing/view/bill_screen.dart';
import '../bloc/tables_cubit.dart';
import '../data/tables_api.dart';

Color statusColor(TableStatus s, ColorScheme scheme) => switch (s) {
      TableStatus.available => AppColors.ok,
      TableStatus.occupied => scheme.primary,
      TableStatus.reserved => AppColors.info,
      TableStatus.cleaning => AppColors.warn,
      TableStatus.outOfService => scheme.outline,
    };

/// Table board. Waiters operate tables; admins additionally create, edit and print QR codes.
class TablesScreen extends StatefulWidget {
  const TablesScreen({super.key, required this.canManage});
  final bool canManage;

  @override
  State<TablesScreen> createState() => _TablesScreenState();
}

class _TablesScreenState extends State<TablesScreen> {
  bool _mineOnly = false;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<TablesCubit>();
    final auth = context.watch<AuthBloc>().state;
    final me = auth is Authenticated ? auth.user : null;

    return Scaffold(
      floatingActionButton: widget.canManage
          ? FloatingActionButton.extended(
              onPressed: () => _showTableForm(context),
              icon: const Icon(Icons.add),
              label: const Text('Add table'),
            )
          : null,
      body: BlocBuilder<TablesCubit, TablesState>(
        builder: (context, state) {
          if (state.status == LoadStatus.loading && state.tables.isEmpty) {
            return const LoadingView(message: 'Loading tables…');
          }
          if (state.status == LoadStatus.failure && state.tables.isEmpty) {
            return ErrorView(message: state.error!, onRetry: cubit.load);
          }
          final tables = _mineOnly && me != null
              ? state.tables.where((t) => t.assignedWaiterId == me.id).toList()
              : state.tables;

          return RefreshIndicator(
            onRefresh: cubit.load,
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  sliver: SliverToBoxAdapter(child: _toolbar(context, state)),
                ),
                if (tables.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyView(
                      icon: Icons.table_restaurant_outlined,
                      message: _mineOnly
                          ? 'No tables are assigned to you.'
                          : widget.canManage
                              ? 'No tables yet. Add your first table.'
                              : 'No tables have been set up yet.',
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                    sliver: SliverGrid.builder(
                      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent: 220,
                        mainAxisExtent: 150,
                        crossAxisSpacing: 12,
                        mainAxisSpacing: 12,
                      ),
                      itemCount: tables.length,
                      itemBuilder: (_, i) => _TableCard(
                        table: tables[i],
                        mine: me != null && tables[i].assignedWaiterId == me.id,
                        onTap: () => _showActions(context, tables[i]),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _toolbar(BuildContext context, TablesState state) {
    final cubit = context.read<TablesCubit>();
    final scheme = Theme.of(context).colorScheme;
    final counts = <TableStatus, int>{};
    for (final t in state.tables.where((t) => t.isActive)) {
      counts[t.status] = (counts[t.status] ?? 0) + 1;
    }
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final s in TableStatus.values)
          if (counts[s] != null)
            Chip(
              avatar: CircleAvatar(backgroundColor: statusColor(s, scheme), radius: 6),
              label: Text('${s.label}: ${counts[s]}'),
            ),
        if (!widget.canManage)
          FilterChip(
            label: const Text('My tables'),
            selected: _mineOnly,
            onSelected: (v) => setState(() => _mineOnly = v),
          ),
        if (widget.canManage)
          FilterChip(
            label: const Text('Show inactive'),
            selected: cubit.includeInactive,
            onSelected: cubit.toggleInactive,
          ),
        IconButton(tooltip: 'Refresh', onPressed: cubit.load, icon: const Icon(Icons.refresh)),
      ],
    );
  }

  void _showActions(BuildContext context, DiningTable table) {
    final cubit = context.read<TablesCubit>();
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheet) {
        Future<void> act(Future<void> Function() f, String done) async {
          Navigator.pop(sheet);
          await runAction(context, f, success: done);
        }

        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              ListTile(
                title: Text('Table ${table.number}', style: Theme.of(context).textTheme.titleLarge),
                subtitle: Text('${table.status.label} · seats ${table.capacity}'
                    '${table.assignedWaiterName != null ? ' · ${table.assignedWaiterName}' : ''}'),
              ),
              const Divider(),
              if (table.isActive && !table.hasOpenVisit && table.status != TableStatus.outOfService)
                ListTile(
                  leading: const Icon(Icons.group_add_outlined),
                  title: const Text('Seat guests (open visit)'),
                  onTap: () => act(() => cubit.openVisit(table.id), 'Table ${table.number} is now occupied'),
                ),
              if (table.hasOpenVisit)
                ListTile(
                  leading: const Icon(Icons.receipt_long),
                  title: const Text('Bill'),
                  subtitle: const Text('Create the bill and take payment'),
                  onTap: () async {
                    Navigator.pop(sheet);
                    await Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => BillScreen(
                        api: BillingApi(context.read<ApiClient>()),
                        isAdmin: widget.canManage,
                        sessionId: table.openSessionId,
                      ),
                    ));
                    await cubit.load(); // paid bills free the table
                  },
                ),
              if (table.hasOpenVisit)
                ListTile(
                  leading: const Icon(Icons.logout),
                  title: const Text('Close visit'),
                  subtitle: const Text('Only for visits without orders; others close when the bill is settled'),
                  onTap: () => act(() => cubit.closeEmptyVisit(table.id), 'Visit closed'),
                ),
              if (table.isActive && !table.hasOpenVisit)
                for (final s in TableStatus.manual)
                  if (s != table.status)
                    ListTile(
                      leading: Icon(Icons.circle, color: statusColor(s, Theme.of(context).colorScheme), size: 16),
                      title: Text('Mark as ${s.label.toLowerCase()}'),
                      onTap: () => act(() => cubit.setStatus(table.id, s), 'Table ${table.number}: ${s.label}'),
                    ),
              ListTile(
                leading: const Icon(Icons.qr_code_2),
                title: const Text('Show QR code'),
                onTap: () {
                  Navigator.pop(sheet);
                  _showQr(context, table);
                },
              ),
              if (widget.canManage) ...[
                const Divider(),
                ListTile(
                  leading: const Icon(Icons.edit_outlined),
                  title: const Text('Edit table'),
                  onTap: () {
                    Navigator.pop(sheet);
                    _showTableForm(context, table: table);
                  },
                ),
                ListTile(
                  leading: Icon(table.isActive ? Icons.block : Icons.check_circle_outline),
                  title: Text(table.isActive ? 'Deactivate table' : 'Reactivate table'),
                  onTap: () => act(() => cubit.update(table.id, {'is_active': !table.isActive}),
                      table.isActive ? 'Table deactivated' : 'Table reactivated'),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  void _showQr(BuildContext context, DiningTable table) {
    final cubit = context.read<TablesCubit>();
    showDialog<void>(
      context: context,
      builder: (dialog) => BlocProvider.value(
        value: cubit,
        child: BlocBuilder<TablesCubit, TablesState>(
          builder: (context, state) {
            final t = state.tables.firstWhere((x) => x.id == table.id, orElse: () => table);
            return AlertDialog(
              title: Text('Table ${t.number}'),
              content: SizedBox(
                width: 280,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Container(
                    color: Colors.white,
                    padding: const EdgeInsets.all(12),
                    child: QrImageView(
                      data: t.qrUrl,
                      size: 240,
                      semanticsLabel: 'QR code for table ${t.number}',
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text('Scan to see the menu and order', style: Theme.of(context).textTheme.bodyMedium),
                  const SizedBox(height: 8),
                  SelectableText(t.qrUrl, style: Theme.of(context).textTheme.bodySmall, textAlign: TextAlign.center),
                ]),
              ),
              actions: [
                TextButton.icon(
                  icon: const Icon(Icons.copy),
                  label: const Text('Copy link'),
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: t.qrUrl));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Link copied')));
                    }
                  },
                ),
                if (widget.canManage)
                  TextButton.icon(
                    icon: const Icon(Icons.autorenew),
                    label: const Text('New code'),
                    onPressed: () async {
                      final ok = await confirm(context,
                          title: 'Replace QR code?',
                          message: 'The printed code for table ${t.number} will stop working. '
                              'Print and place the new code on the table.',
                          action: 'Replace');
                      if (ok && context.mounted) {
                        await runAction(context, () => cubit.regenerateQr(t.id), success: 'New QR code created');
                      }
                    },
                  ),
                FilledButton(onPressed: () => Navigator.pop(dialog), child: const Text('Done')),
              ],
            );
          },
        ),
      ),
    );
  }

  void _showTableForm(BuildContext context, {DiningTable? table}) {
    showDialog<void>(
      context: context,
      builder: (_) => BlocProvider.value(
        value: context.read<TablesCubit>(),
        child: _TableFormDialog(table: table, usersApi: UsersApi(context.read<ApiClient>())),
      ),
    );
  }
}

class _TableCard extends StatelessWidget {
  const _TableCard({required this.table, required this.mine, required this.onTap});
  final DiningTable table;
  final bool mine;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = statusColor(table.status, theme.colorScheme);
    return Opacity(
      opacity: table.isActive ? 1 : 0.5,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            decoration: BoxDecoration(border: Border(left: BorderSide(color: color, width: 8))),
            padding: const EdgeInsets.all(14),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Text('T${table.number}', style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w600)),
                const Spacer(),
                if (mine) Tooltip(message: 'Assigned to you', child: Icon(Icons.star, color: theme.colorScheme.primary)),
              ]),
              const Spacer(),
              Text(table.isActive ? table.status.label : 'Inactive',
                  style: theme.textTheme.titleSmall?.copyWith(color: color, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Row(children: [
                Icon(Icons.chair_outlined, size: 16, color: theme.colorScheme.onSurfaceVariant),
                Text(' ${table.capacity}', style: theme.textTheme.bodySmall),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(table.assignedWaiterName ?? 'Unassigned',
                      overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
                ),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}

class _TableFormDialog extends StatefulWidget {
  const _TableFormDialog({this.table, required this.usersApi});
  final DiningTable? table;
  final UsersApi usersApi;

  @override
  State<_TableFormDialog> createState() => _TableFormDialogState();
}

class _TableFormDialogState extends State<_TableFormDialog> {
  final _form = GlobalKey<FormState>();
  late final _number = TextEditingController(text: widget.table?.number.toString() ?? '');
  late final _capacity = TextEditingController(text: widget.table?.capacity.toString() ?? '4');
  late int? _waiterId = widget.table?.assignedWaiterId;
  late final Future<List<User>> _waiters = widget.usersApi.list(role: UserRole.waiter);
  bool _saving = false;

  @override
  void dispose() {
    _number.dispose();
    _capacity.dispose();
    super.dispose();
  }

  String? _positiveInt(String? v, int max) {
    final n = int.tryParse(v ?? '');
    if (n == null || n <= 0) return 'Enter a whole number above 0';
    if (n > max) return 'Must be $max or less';
    return null;
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    final cubit = context.read<TablesCubit>();
    final number = int.parse(_number.text), capacity = int.parse(_capacity.text);
    final t = widget.table;
    final ok = await runAction(
      context,
      () => t == null
          ? cubit.create(number: number, capacity: capacity, waiterId: _waiterId)
          : cubit.update(t.id, {'number': number, 'capacity': capacity, 'assigned_waiter_id': _waiterId}),
      success: t == null ? 'Table $number added' : 'Table $number updated',
    );
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.table == null ? 'Add table' : 'Edit table ${widget.table!.number}'),
      content: SizedBox(
        width: 360,
        child: Form(
          key: _form,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextFormField(
              controller: _number,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(labelText: 'Table number'),
              validator: (v) => _positiveInt(v, 9999),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _capacity,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(labelText: 'Seats'),
              validator: (v) => _positiveInt(v, 50),
            ),
            const SizedBox(height: 16),
            FutureBuilder<List<User>>(
              future: _waiters,
              builder: (context, snap) {
                if (snap.hasError) return Text('Could not load waiters: ${snap.error}');
                final waiters = (snap.data ?? const <User>[])
                    .where((w) => w.isActive || w.id == _waiterId)
                    .toList();
                return DropdownButtonFormField<int?>(
                  initialValue: waiters.any((w) => w.id == _waiterId) ? _waiterId : null,
                  decoration: InputDecoration(
                    labelText: 'Assigned waiter',
                    helperText: snap.connectionState == ConnectionState.waiting ? 'Loading waiters…' : null,
                  ),
                  items: [
                    const DropdownMenuItem(value: null, child: Text('Unassigned')),
                    for (final w in waiters) DropdownMenuItem(value: w.id, child: Text(w.fullName)),
                  ],
                  onChanged: (v) => setState(() => _waiterId = v),
                );
              },
            ),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _saving ? null : _save, child: Text(_saving ? 'Saving…' : 'Save')),
      ],
    );
  }
}
