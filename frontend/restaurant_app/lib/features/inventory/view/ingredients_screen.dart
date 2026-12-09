import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/utils/quantity.dart';
import '../../../shared/models/load_status.dart';
import '../../../shared/widgets/feedback.dart';
import '../../../shared/widgets/state_views.dart';
import '../bloc/ingredients_cubit.dart';
import '../data/inventory_api.dart';
import '../../../core/api/api_client.dart';
import '../../waste/data/waste_api.dart';
import 'ingredient_detail_page.dart';

/// Admin ingredient catalogue. Stock levels are read-only here: they change only through
/// the stock ledger (purchases, consumption, waste, adjustments).
class IngredientsScreen extends StatelessWidget {
  const IngredientsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<IngredientsCubit>();
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openForm(context),
        icon: const Icon(Icons.add),
        label: const Text('Add ingredient'),
      ),
      body: BlocBuilder<IngredientsCubit, IngredientsState>(
        builder: (context, state) {
          if (state.status == LoadStatus.loading) {
            return const LoadingView(message: 'Loading ingredients…');
          }
          if (state.status == LoadStatus.failure && state.ingredients.isEmpty) {
            return ErrorView(message: state.error!, onRetry: cubit.load);
          }
          final items = state.visible;
          return Column(
            children: [
              _AlertsBanner(api: cubit.api, refreshKey: state.ingredients),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: 280,
                      child: TextField(
                        decoration: const InputDecoration(
                          hintText: 'Search ingredients',
                          prefixIcon: Icon(Icons.search),
                          isDense: true,
                        ),
                        onChanged: cubit.search,
                      ),
                    ),
                    FilterChip(
                      avatar: Icon(
                        Icons.warning_amber,
                        color: Theme.of(context).colorScheme.error,
                        size: 18,
                      ),
                      label: Text('Low stock (${state.lowCount})'),
                      selected: state.lowOnly,
                      onSelected: cubit.showLowOnly,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: items.isEmpty
                    ? EmptyView(
                        icon: Icons.kitchen_outlined,
                        message: state.ingredients.isEmpty
                            ? 'No ingredients yet. Add the ingredients your recipes use.'
                            : 'No ingredients match.',
                      )
                    : RefreshIndicator(
                        onRefresh: cubit.load,
                        child: ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                          itemCount: items.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (context, i) => _IngredientTile(
                            ingredient: items[i],
                            onTap: () => _openDetail(context, items[i]),
                          ),
                        ),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _openDetail(BuildContext context, Ingredient ingredient) async {
    final cubit = context.read<IngredientsCubit>();
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (page) => IngredientDetailPage(
          api: cubit.api,
          waste: WasteApi(context.read<ApiClient>()),
          ingredient: ingredient,
          onEdit: () => _openForm(page, ingredient: ingredient, cubit: cubit),
        ),
      ),
    );
    await cubit.load(); // stock may have been adjusted
  }

  void _openForm(
    BuildContext context, {
    Ingredient? ingredient,
    IngredientsCubit? cubit,
  }) => showDialog<void>(
    context: context,
    builder: (_) => BlocProvider.value(
      value: cubit ?? context.read<IngredientsCubit>(),
      child: _IngredientForm(ingredient: ingredient),
    ),
  );
}

/// Low-stock and expiry warnings above the stock list. Reloads whenever the list does.
class _AlertsBanner extends StatefulWidget {
  const _AlertsBanner({required this.api, required this.refreshKey});
  final InventoryApi api;
  final Object refreshKey;

  @override
  State<_AlertsBanner> createState() => _AlertsBannerState();
}

class _AlertsBannerState extends State<_AlertsBanner> {
  StockAlerts? _alerts;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(_AlertsBanner old) {
    super.didUpdateWidget(old);
    if (old.refreshKey != widget.refreshKey) _load();
  }

  Future<void> _load() async {
    try {
      final a = await widget.api.alerts();
      if (mounted) setState(() => _alerts = a);
    } catch (_) {
      // Alerts are a convenience; the list itself still shows low stock.
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = _alerts;
    if (a == null || a.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final today = DateTime.now();
    final expired = a.expiring
        .where((b) => (b.daysLeft(today) ?? 1) < 0)
        .length;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: DefaultTextStyle.merge(
        style: TextStyle(color: scheme.onErrorContainer),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (a.lowStock.isNotEmpty)
              Text(
                'Low stock: ${a.lowStock.map((i) => '${i.name} (${formatQty(i.stock)} ${i.unit})').join(', ')}',
              ),
            if (a.expiring.isNotEmpty)
              Text(
                '${expired > 0 ? '$expired batch(es) expired, ' : ''}'
                '${a.expiring.length - expired} expiring within 3 days: '
                '${a.expiring.map((b) => b.ingredientName).toSet().join(', ')}',
              ),
          ],
        ),
      ),
    );
  }
}

class _IngredientTile extends StatelessWidget {
  const _IngredientTile({required this.ingredient, required this.onTap});
  final Ingredient ingredient;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final i = ingredient;
    final low = i.isLowStock && i.isActive;
    final cost = i.latestUnitCost;
    return Opacity(
      opacity: i.isActive ? 1 : 0.55,
      child: Card(
        child: ListTile(
          onTap: onTap,
          leading: Icon(
            low ? Icons.warning_amber : Icons.inventory_2_outlined,
            color: low
                ? theme.colorScheme.error
                : theme.colorScheme.onSurfaceVariant,
          ),
          title: Text(i.isActive ? i.name : '${i.name} (inactive)'),
          subtitle: Text(
            'Minimum ${formatQty(i.minStockLevel)} ${i.baseUnit} · '
            '${cost == null ? 'No purchases yet' : '${unitCostLabel(cost, i.baseUnit)} (latest)'}',
          ),
          trailing: Text(
            '${formatQty(i.currentStock)} ${i.baseUnit}',
            style: theme.textTheme.titleMedium?.copyWith(
              color: low ? theme.colorScheme.error : null,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

class _IngredientForm extends StatefulWidget {
  const _IngredientForm({this.ingredient});
  final Ingredient? ingredient;

  @override
  State<_IngredientForm> createState() => _IngredientFormState();
}

class _IngredientFormState extends State<_IngredientForm> {
  static const _baseUnits = {
    'g': 'grams (g)',
    'ml': 'millilitres (ml)',
    'pcs': 'pieces (pcs)',
  };

  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.ingredient?.name ?? '');
  late final _min = TextEditingController(
    text: formatQty(widget.ingredient?.minStockLevel ?? '0'),
  );
  late String _unit = widget.ingredient?.baseUnit ?? 'g';
  late bool _active = widget.ingredient?.isActive ?? true;
  bool _saving = false;

  bool get _isNew => widget.ingredient == null;

  @override
  void dispose() {
    _name.dispose();
    _min.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    final data = {
      'name': _name.text.trim(),
      'min_stock_level': _min.text.trim(),
      if (_isNew) 'base_unit': _unit,
      if (!_isNew) 'is_active': _active,
    };
    final ok = await runAction(
      context,
      () => context.read<IngredientsCubit>().save(
        id: widget.ingredient?.id,
        data: data,
      ),
      success: 'Ingredient saved',
    );
    if (!mounted) return;
    ok ? Navigator.pop(context) : setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        _isNew ? 'Add ingredient' : 'Edit ${widget.ingredient!.name}',
      ),
      content: SizedBox(
        width: 400,
        child: Form(
          key: _form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _name,
                autofocus: _isNew,
                decoration: const InputDecoration(labelText: 'Name'),
                validator: (v) =>
                    (v ?? '').trim().isEmpty ? 'Enter a name' : null,
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: _unit,
                decoration: InputDecoration(
                  labelText: 'Stock is measured in',
                  helperText: _isNew
                      ? 'Recipes can still use kg, litres or dozens; they are converted.'
                      : 'Cannot be changed after creation.',
                ),
                items: [
                  for (final e in _baseUnits.entries)
                    DropdownMenuItem(value: e.key, child: Text(e.value)),
                ],
                onChanged: _isNew ? (v) => setState(() => _unit = v!) : null,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _min,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: 'Minimum stock level ($_unit)',
                  helperText: 'A low-stock alert shows at or below this level. 0 = no alert.',
                ),
                validator: (v) => isValidQty(v ?? '', allowZero: true)
                    ? null
                    : 'Enter 0 or more (max 3 decimals)',
              ),
              if (!_isNew)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Active'),
                  subtitle: const Text(
                    'Inactive ingredients cannot be added to recipes',
                  ),
                  value: _active,
                  onChanged: (v) => setState(() => _active = v),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving…' : 'Save'),
        ),
      ],
    );
  }
}
