import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../shared/models/load_status.dart';
import '../../../shared/widgets/feedback.dart';
import '../../../shared/widgets/menu_widgets.dart';
import '../../../shared/widgets/state_views.dart';
import '../../menu/bloc/menu_cubit.dart';

/// Kitchen marks dishes sold out / available. Large touch targets for a tablet on the pass.
class AvailabilityScreen extends StatelessWidget {
  const AvailabilityScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<MenuCubit>();
    return Scaffold(
      body: BlocBuilder<MenuCubit, MenuState>(
        builder: (context, state) {
          if (state.status == LoadStatus.loading) {
            return const LoadingView(message: 'Loading menu…');
          }
          if (state.status == LoadStatus.failure && state.items.isEmpty) {
            return ErrorView(message: state.error!, onRetry: cubit.load);
          }
          final items = state.visibleItems;
          final soldOut = state.items.where((i) => !i.isAvailable).length;
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        decoration: const InputDecoration(
                          hintText: 'Search dishes',
                          prefixIcon: Icon(Icons.search),
                        ),
                        onChanged: cubit.search,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Text(
                      '$soldOut sold out',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: items.isEmpty
                    ? EmptyView(
                        icon: Icons.menu_book_outlined,
                        message: state.items.isEmpty
                            ? 'The menu is empty.'
                            : 'No dishes match your search.',
                      )
                    : RefreshIndicator(
                        onRefresh: cubit.load,
                        child: ListView.builder(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                          itemCount: items.length,
                          itemBuilder: (context, i) {
                            final item = items[i];
                            return Card(
                              margin: const EdgeInsets.only(bottom: 8),
                              child: SwitchListTile(
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 4,
                                ),
                                secondary: VegBadge(
                                  isVeg: item.isVegetarian,
                                  size: 20,
                                ),
                                title: Text(
                                  item.name,
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium,
                                ),
                                subtitle: Text(
                                  '${state.category(item.categoryId)?.name ?? ''} · '
                                  '${item.isAvailable ? 'Available' : 'Sold out'}',
                                ),
                                value: item.isAvailable,
                                onChanged: (v) => runAction(
                                  context,
                                  () => cubit.setAvailability(item, v),
                                  success:
                                      '${item.name} ${v ? 'is available' : 'marked sold out'}',
                                ),
                              ),
                            );
                          },
                        ),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}
