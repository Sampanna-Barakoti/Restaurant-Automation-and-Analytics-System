import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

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
        return RefreshIndicator(
          onRefresh: menu.load,
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                sliver: SliverToBoxAdapter(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    TextField(
                      decoration: const InputDecoration(
                          hintText: 'Search the menu', prefixIcon: Icon(Icons.search), isDense: true),
                      onChanged: menu.search,
                    ),
                    const SizedBox(height: 12),
                    SegmentedButton<VegFilter>(
                      segments: const [
                        ButtonSegment(value: VegFilter.all, label: Text('All')),
                        ButtonSegment(value: VegFilter.veg, label: Text('Veg'), icon: VegBadge(isVeg: true, size: 14)),
                        ButtonSegment(
                            value: VegFilter.nonVeg, label: Text('Non-veg'), icon: VegBadge(isVeg: false, size: 14)),
                      ],
                      selected: {state.veg},
                      onSelectionChanged: (s) => menu.filterVeg(s.first),
                    ),
                  ]),
                ),
              ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 56,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: const Text('All'),
                          selected: state.categoryId == null,
                          onSelected: (_) => menu.filterCategory(null),
                        ),
                      ),
                      for (final c in state.categories)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(c.name),
                            selected: state.categoryId == c.id,
                            onSelected: (_) => menu.filterCategory(c.id),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              if (items.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: EmptyView(
                    icon: Icons.no_meals_outlined,
                    message: state.items.isEmpty ? 'The menu is not available yet.' : 'Nothing matches your search.',
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  sliver: SliverList.separated(
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const Divider(height: 24),
                    itemBuilder: (_, i) => DishTile(item: items[i]),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class DishTile extends StatelessWidget {
  const DishTile({super.key, required this.item});
  final MenuItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final qty = context.select((CartCubit c) => c.state.quantityOf(item.id));
    return Opacity(
      opacity: item.isAvailable ? 1 : 0.5,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              VegBadge(isVeg: item.isVegetarian),
              const SizedBox(width: 8),
              Expanded(child: Text(item.name, style: theme.textTheme.titleMedium)),
            ]),
            const SizedBox(height: 4),
            Text(Money.format(item.pricePaisa), style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
            if (item.description != null) ...[
              const SizedBox(height: 4),
              Text(item.description!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ],
          ]),
        ),
        const SizedBox(width: 12),
        Column(children: [
          MenuImage(url: item.fullImageUrl, width: 96, height: 80),
          const SizedBox(height: 8),
          SizedBox(
            width: 112,
            child: !item.isAvailable
                ? const Text('Sold out', textAlign: TextAlign.center)
                : qty == 0
                    ? OutlinedButton(
                        onPressed: () => context.read<CartCubit>().add(item),
                        child: Text('Add', semanticsLabel: 'Add ${item.name}'),
                      )
                    : QuantityStepper(
                        quantity: qty,
                        label: item.name,
                        onChanged: (q) => context.read<CartCubit>().setQuantity(item, q),
                      ),
          ),
        ]),
      ]),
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
        Text('$quantity', style: const TextStyle(fontWeight: FontWeight.w700)),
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
