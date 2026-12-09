import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/api/api_client.dart';
import '../../../core/utils/money.dart';
import '../../../core/utils/quantity.dart';
import '../../../shared/models/load_status.dart';
import '../../../shared/widgets/feedback.dart';
import '../../../shared/widgets/state_views.dart';
import '../bloc/recipe_cubit.dart';
import '../data/inventory_api.dart';

/// Opens the recipe editor for a dish as a full-screen dialog.
Future<void> openRecipeEditor(BuildContext context, {required int menuItemId, required String dishName}) {
  return Navigator.of(context).push(MaterialPageRoute<void>(
    fullscreenDialog: true,
    builder: (_) => BlocProvider(
      create: (_) => RecipeCubit(InventoryApi(context.read<ApiClient>()), menuItemId)..load(),
      child: RecipeEditor(dishName: dishName),
    ),
  ));
}

String _rs(double v) => Money.format((v * 100).round());

class RecipeEditor extends StatefulWidget {
  const RecipeEditor({super.key, required this.dishName});
  final String dishName;

  @override
  State<RecipeEditor> createState() => _RecipeEditorState();
}

class _RecipeEditorState extends State<RecipeEditor> {
  final _form = GlobalKey<FormState>();
  bool _saving = false;

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    await runAction(context, context.read<RecipeCubit>().save, success: 'Recipe saved');
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<RecipeCubit>();
    return Scaffold(
      appBar: AppBar(
        title: Text('Recipe · ${widget.dishName}'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton(onPressed: _saving ? null : _save, child: Text(_saving ? 'Saving…' : 'Save')),
          ),
        ],
      ),
      body: BlocBuilder<RecipeCubit, RecipeState>(
        builder: (context, state) {
          if (state.status == LoadStatus.loading) return const LoadingView(message: 'Loading recipe…');
          if (state.status == LoadStatus.failure) return ErrorView(message: state.error!, onRetry: cubit.load);
          return Form(
            key: _form,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _CostSummary(state: state),
                const SizedBox(height: 16),
                Text('Ingredients per 1 portion', style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                if (state.ingredients.isEmpty)
                  const EmptyView(
                    icon: Icons.kitchen_outlined,
                    message: 'No ingredients yet. Add them in the Ingredients section first.',
                  )
                else ...[
                  if (state.lines.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Text('This dish has no recipe yet, so its stock usage and cost cannot be tracked.',
                          textAlign: TextAlign.center),
                    ),
                  for (var i = 0; i < state.lines.length; i++)
                    _LineRow(key: ValueKey(state.lines[i].id), index: i, state: state),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: cubit.addLine,
                      icon: const Icon(Icons.add),
                      label: const Text('Add ingredient'),
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _CostSummary extends StatelessWidget {
  const _CostSummary({required this.state});
  final RecipeState state;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final price = state.recipe!.pricePaisa / 100;
    final cost = state.totalCost;
    final profit = cost == null ? null : price - cost;
    final margin = profit == null || price == 0 ? null : profit / price * 100;

    Widget figure(String label, String value, {Color? color}) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: theme.textTheme.bodySmall),
            const SizedBox(height: 4),
            Text(value, style: theme.textTheme.titleLarge?.copyWith(color: color, fontWeight: FontWeight.w600)),
          ]),
        );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            figure('Selling price', _rs(price)),
            figure('Estimated ingredient cost', cost == null ? '—' : _rs(cost)),
            figure('Estimated gross margin', margin == null ? '—' : '${margin.toStringAsFixed(1)}%',
                color: margin != null && margin < 0 ? theme.colorScheme.error : null),
          ]),
          if (cost == null && state.lines.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('Cost is shown once every ingredient has a recorded purchase price.',
                style: theme.textTheme.bodySmall),
          ],
          const SizedBox(height: 4),
          Text('Estimates use each ingredient\'s latest purchase price. Gross margin excludes labour and overheads.',
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ]),
      ),
    );
  }
}

class _LineRow extends StatelessWidget {
  const _LineRow({super.key, required this.index, required this.state});
  final int index;
  final RecipeState state;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<RecipeCubit>();
    final line = state.lines[index];
    final usedElsewhere = {
      for (var i = 0; i < state.lines.length; i++)
        if (i != index && state.lines[i].ingredientId != null) state.lines[i].ingredientId!,
    };
    final units = state.unitsFor(line.ingredientId);
    final cost = state.lineCost(line);
    final ing = state.ingredient(line.ingredientId);

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          flex: 4,
          child: DropdownButtonFormField<int>(
            initialValue: line.ingredientId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Ingredient'),
            items: [
              for (final i in state.ingredients)
                if (!usedElsewhere.contains(i.id)) DropdownMenuItem(value: i.id, child: Text(i.name)),
            ],
            onChanged: (v) => cubit.setIngredient(index, v!),
            validator: (v) => v == null ? 'Choose' : null,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 2,
          child: TextFormField(
            initialValue: line.quantity,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Qty'),
            onChanged: (v) => cubit.setQuantity(index, v),
            validator: (v) => isValidQty(v ?? '') ? null : 'Above 0, max 3 decimals',
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 2,
          child: DropdownButtonFormField<String>(
            key: ValueKey('unit-${line.ingredientId}'), // reset when the ingredient changes
            initialValue: units.any((u) => u.code == line.unitCode) ? line.unitCode : null,
            decoration: const InputDecoration(labelText: 'Unit'),
            items: [for (final u in units) DropdownMenuItem(value: u.code, child: Text(u.code))],
            onChanged: (v) => cubit.setUnit(index, v!),
            validator: (v) => v == null ? 'Choose' : null,
          ),
        ),
        SizedBox(
          width: 110,
          child: Padding(
            padding: const EdgeInsets.only(top: 16, left: 8),
            child: Text(
              cost != null ? _rs(cost) : (ing != null && ing.latestUnitCost == null ? 'No price' : ''),
              textAlign: TextAlign.right,
            ),
          ),
        ),
        IconButton(
          tooltip: 'Remove',
          padding: const EdgeInsets.only(top: 8),
          onPressed: () => cubit.removeLine(index),
          icon: const Icon(Icons.delete_outline),
        ),
      ]),
    );
  }
}
