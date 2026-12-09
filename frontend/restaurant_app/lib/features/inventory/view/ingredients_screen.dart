import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/utils/money.dart';
import '../../../core/utils/quantity.dart';
import '../../../shared/models/load_status.dart';
import '../../../shared/widgets/feedback.dart';
import '../../../shared/widgets/state_views.dart';
import '../bloc/ingredients_cubit.dart';
import '../data/inventory_api.dart';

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
          if (state.status == LoadStatus.loading) return const LoadingView(message: 'Loading ingredients…');
          if (state.status == LoadStatus.failure && state.ingredients.isEmpty) {
            return ErrorView(message: state.error!, onRetry: cubit.load);
          }
          final items = state.visible;
          return Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
                SizedBox(
                  width: 280,
                  child: TextField(
                    decoration: const InputDecoration(
                        hintText: 'Search ingredients', prefixIcon: Icon(Icons.search), isDense: true),
                    onChanged: cubit.search,
                  ),
                ),
                FilterChip(
                  avatar: Icon(Icons.warning_amber, color: Theme.of(context).colorScheme.error, size: 18),
                  label: Text('Low stock (${state.lowCount})'),
                  selected: state.lowOnly,
                  onSelected: cubit.showLowOnly,
                ),
              ]),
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
                          onTap: () => _openForm(context, ingredient: items[i]),
                        ),
                      ),
                    ),
            ),
          ]);
        },
      ),
    );
  }

  void _openForm(BuildContext context, {Ingredient? ingredient}) => showDialog<void>(
        context: context,
        builder: (_) => BlocProvider.value(
            value: context.read<IngredientsCubit>(), child: _IngredientForm(ingredient: ingredient)),
      );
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
          leading: Icon(low ? Icons.warning_amber : Icons.inventory_2_outlined,
              color: low ? theme.colorScheme.error : theme.colorScheme.onSurfaceVariant),
          title: Text(i.isActive ? i.name : '${i.name} (inactive)'),
          subtitle: Text(
            'Minimum ${formatQty(i.minStockLevel)} ${i.baseUnit} · '
            '${cost == null ? 'No purchases yet' : '${Money.format(Money.parsePaisa(cost))} per ${i.baseUnit} (latest)'}',
          ),
          trailing: Text(
            '${formatQty(i.currentStock)} ${i.baseUnit}',
            style: theme.textTheme.titleMedium?.copyWith(
                color: low ? theme.colorScheme.error : null, fontWeight: FontWeight.w600),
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
  static const _baseUnits = {'g': 'grams (g)', 'ml': 'millilitres (ml)', 'pcs': 'pieces (pcs)'};

  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.ingredient?.name ?? '');
  late final _min = TextEditingController(text: formatQty(widget.ingredient?.minStockLevel ?? '0'));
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
    final ok = await runAction(context,
        () => context.read<IngredientsCubit>().save(id: widget.ingredient?.id, data: data),
        success: 'Ingredient saved');
    if (!mounted) return;
    ok ? Navigator.pop(context) : setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(_isNew ? 'Add ingredient' : 'Edit ${widget.ingredient!.name}'),
      content: SizedBox(
        width: 400,
        child: Form(
          key: _form,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextFormField(
              controller: _name,
              autofocus: _isNew,
              decoration: const InputDecoration(labelText: 'Name'),
              validator: (v) => (v ?? '').trim().isEmpty ? 'Enter a name' : null,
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
              items: [for (final e in _baseUnits.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
              onChanged: _isNew ? (v) => setState(() => _unit = v!) : null,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _min,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: 'Minimum stock level ($_unit)',
                helperText: 'A low-stock alert shows at or below this level. 0 = no alert.',
              ),
              validator: (v) => isValidQty(v ?? '', allowZero: true) ? null : 'Enter 0 or more (max 3 decimals)',
            ),
            if (!_isNew)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Active'),
                subtitle: const Text('Inactive ingredients cannot be added to recipes'),
                value: _active,
                onChanged: (v) => setState(() => _active = v),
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
