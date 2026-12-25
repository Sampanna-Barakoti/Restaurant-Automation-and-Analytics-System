import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/money.dart';
import '../../../shared/models/load_status.dart';
import '../../../shared/widgets/menu_widgets.dart';
import '../../../shared/widgets/state_views.dart';
import '../../menu/bloc/menu_cubit.dart';
import '../../menu/data/menu_api.dart';
import '../bloc/cart_cubit.dart';

class CustomerMenuPage extends StatelessWidget {
  const CustomerMenuPage({super.key});

  @override
  Widget build(BuildContext context) {
    final menu = context.read<MenuCubit>();
    return BlocBuilder<MenuCubit, MenuState>(
      builder: (context, state) {
        if (state.status == LoadStatus.loading) return const LoadingView(message: 'Loading menu…');
        if (state.status == LoadStatus.failure && state.items.isEmpty) {
          return ErrorView(message: state.error!, onRetry: menu.load);
        }
        final items = state.visibleItems;
        // With "All" selected the dishes are grouped under their category; otherwise it is one grid.
        final groups = <MenuCategory, List<MenuItem>>{
          for (final c in state.categories)
            c: [for (final i in items) if (i.categoryId == c.id) i],
        }..removeWhere((_, v) => v.isEmpty);
        return RefreshIndicator(
          onRefresh: menu.load,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverToBoxAdapter(child: _SearchRow(state: state)),
              SliverToBoxAdapter(child: CategoryRow(state: state)),
              if (items.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: EmptyView(
                    icon: Icons.no_meals_outlined,
                    message: state.items.isEmpty ? 'The menu is not available yet' : 'Nothing matches your search',
                  ),
                )
              else
                for (final g in groups.entries) ...[
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                    sliver: SliverToBoxAdapter(
                      child: Row(children: [
                        Text(g.key.name, style: Theme.of(context).textTheme.titleLarge),
                        const SizedBox(width: 8),
                        Text('${g.value.length}',
                            style: Theme.of(context)
                                .textTheme
                                .bodyMedium
                                ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                      ]),
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverGrid.builder(
                      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent: 240,
                        mainAxisExtent: 292,
                        crossAxisSpacing: 12,
                        mainAxisSpacing: 12,
                      ),
                      itemCount: g.value.length,
                      itemBuilder: (_, i) => DishCard(item: g.value[i]),
                    ),
                  ),
                ],
              const SliverToBoxAdapter(child: SizedBox(height: 24)),
            ],
          ),
        );
      },
    );
  }
}

class _SearchRow extends StatelessWidget {
  const _SearchRow({required this.state});
  final MenuState state;

  @override
  Widget build(BuildContext context) {
    final menu = context.read<MenuCubit>();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(
          decoration: InputDecoration(
            hintText: 'Search',
            prefixIcon: const Icon(Icons.search),
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(vertical: 14),
            border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(28), borderSide: BorderSide.none),
            fillColor: Theme.of(context).colorScheme.surface,
          ),
          onChanged: menu.search,
        ),
        const SizedBox(height: 12),
        Row(children: [
          for (final (f, label) in const [
            (VegFilter.all, 'All'),
            (VegFilter.veg, 'Veg'),
            (VegFilter.nonVeg, 'Non-veg'),
          ])
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                avatar: f == VegFilter.all ? null : VegBadge(isVeg: f == VegFilter.veg, size: 14),
                label: Text(label),
                selected: state.veg == f,
                showCheckmark: false,
                shape: const StadiumBorder(),
                onSelected: (_) => menu.filterVeg(f),
              ),
            ),
        ]),
      ]),
    );
  }
}

/// Round category tiles: the first letter on a soft tile, the chosen one outlined in the accent.
class CategoryRow extends StatelessWidget {
  const CategoryRow({super.key, required this.state, this.onPicked});
  final MenuState state;

  /// Called after a category is chosen (the Home page uses it to open the Menu tab).
  final VoidCallback? onPicked;

  @override
  Widget build(BuildContext context) {
    final menu = context.read<MenuCubit>();
    Widget tile(String label, Widget glyph, bool selected, VoidCallback onTap) {
      final scheme = Theme.of(context).colorScheme;
      return Padding(
        padding: const EdgeInsets.only(right: 16),
        child: InkWell(
          borderRadius: BorderRadius.circular(32),
          onTap: onTap,
          child: SizedBox(
            width: 68,
            child: Column(children: [
              Container(
                width: 56,
                height: 56,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected ? scheme.primaryContainer : scheme.surface,
                  border: Border.all(color: selected ? scheme.primary : scheme.outlineVariant, width: selected ? 2 : 1),
                ),
                child: glyph,
              ),
              const SizedBox(height: 8),
              Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: selected ? AppColors.orangeText : scheme.onSurfaceVariant)),
            ]),
          ),
        ),
      );
    }

    final accent = Theme.of(context).colorScheme.primary;
    return SizedBox(
      height: 104,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 16, 0, 0),
        children: [
          tile('All', Icon(Icons.apps, color: accent), state.categoryId == null, () {
            menu.filterCategory(null);
            onPicked?.call();
          }),
          for (final c in state.categories)
            tile(
              c.name,
              Text(c.name.characters.first.toUpperCase(),
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w500, color: accent)),
              state.categoryId == c.id,
              () {
                menu.filterCategory(c.id);
                onPicked?.call();
              },
            ),
        ],
      ),
    );
  }
}

class DishCard extends StatelessWidget {
  const DishCard({super.key, required this.item});
  final MenuItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final qty = context.select((CartCubit c) => c.state.quantityOf(item.id));
    return Opacity(
      opacity: item.isAvailable ? 1 : 0.5,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // A fixed-size box: StackFit.expand makes the photo fill all of it, whatever the photo's own shape.
          SizedBox(
            height: 112,
            child: Stack(fit: StackFit.expand, children: [
              MenuImage(url: item.fullImageUrl, radius: 0),
              Positioned(
                left: 8,
                top: 8,
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(color: theme.colorScheme.surface, borderRadius: BorderRadius.circular(8)),
                  child: VegBadge(isVeg: item.isVegetarian, size: 14),
                ),
              ),
            ]),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(item.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium),
                const SizedBox(height: 4),
                Expanded(
                  child: Text(item.description ?? (item.prepTimeMinutes != null ? '${item.prepTimeMinutes} min' : ''),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                ),
                Row(children: [
                  Expanded(child: Text(Money.format(item.pricePaisa), style: theme.textTheme.titleMedium)),
                  if (!item.isAvailable)
                    Text('Sold out', style: theme.textTheme.labelMedium)
                  else if (qty == 0)
                    Semantics(
                      label: 'Add ${item.name}',
                      button: true,
                      container: true,
                      excludeSemantics: true,
                      onTap: () => context.read<CartCubit>().add(item),
                      child: IconButton.filled(
                        onPressed: () => context.read<CartCubit>().add(item),
                        icon: const Icon(Icons.add),
                      ),
                    ),
                ]),
                if (item.isAvailable && qty > 0) ...[
                  const SizedBox(height: 8),
                  QuantityStepper(
                    quantity: qty,
                    label: item.name,
                    onChanged: (q) => context.read<CartCubit>().setQuantity(item, q),
                  ),
                ],
              ]),
            ),
          ),
        ]),
      ),
    );
  }
}

class QuantityStepper extends StatelessWidget {
  const QuantityStepper({super.key, required this.quantity, required this.onChanged, required this.label});
  final int quantity;
  final ValueChanged<int> onChanged;
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(border: Border.all(color: scheme.primary), borderRadius: BorderRadius.circular(12)),
      child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: 'One less $label',
          onPressed: () => onChanged(quantity - 1),
          icon: Icon(quantity == 1 ? Icons.delete_outline : Icons.remove, size: 20),
        ),
        Text('$quantity', style: const TextStyle(fontWeight: FontWeight.w600)),
        IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: 'One more $label',
          onPressed: quantity >= CartCubit.maxPerItem ? null : () => onChanged(quantity + 1),
          icon: const Icon(Icons.add, size: 20),
        ),
      ]),
    );
  }
}
