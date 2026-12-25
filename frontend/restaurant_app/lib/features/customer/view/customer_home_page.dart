import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/theme/app_theme.dart';
import '../../../shared/models/load_status.dart';
import '../../menu/bloc/menu_cubit.dart';
import '../../offers/bloc/offers_cubit.dart';
import '../../offers/view/offer_card.dart';
import 'customer_menu_page.dart';

/// The landing page: current offers, categories and a taste of the menu.
class CustomerHomePage extends StatelessWidget {
  const CustomerHomePage({super.key, required this.onOpenMenu, required this.onOpenOffers});
  final VoidCallback onOpenMenu;
  final VoidCallback onOpenOffers;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final menu = context.watch<MenuCubit>().state;
    final offers = context.watch<OffersCubit>().state.offers;
    final dishes = menu.items.where((i) => i.isAvailable).take(8).toList();

    Widget heading(String text, {VoidCallback? onAll}) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 24, 16, 12),
          child: Row(children: [
            Expanded(child: Text(text, style: theme.textTheme.titleLarge)),
            if (onAll != null)
              TextButton(
                  onPressed: onAll,
                  child: const Text('See all', style: TextStyle(color: AppColors.orangeText))),
          ]),
        );

    return RefreshIndicator(
      onRefresh: () async {
        await Future.wait([context.read<MenuCubit>().load(), context.read<OffersCubit>().load()]);
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: TextField(
              readOnly: true,
              onTap: onOpenMenu,
              decoration: InputDecoration(
                hintText: 'Search the menu',
                prefixIcon: const Icon(Icons.search),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 14),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(28), borderSide: BorderSide.none),
              ),
            ),
          ),
          if (offers.isNotEmpty) ...[
            heading('Offers', onAll: onOpenOffers),
            SizedBox(
              height: 168,
              child: PageView.builder(
                controller: PageController(viewportFraction: offers.length == 1 ? 1 : 0.9),
                padEnds: false,
                itemCount: offers.length,
                itemBuilder: (_, i) => Padding(
                  padding: EdgeInsets.only(left: 16, right: i == offers.length - 1 ? 16 : 0),
                  child: GestureDetector(onTap: onOpenOffers, child: OfferCard(offer: offers[i])),
                ),
              ),
            ),
          ],
          if (menu.categories.isNotEmpty) ...[
            heading('Categories'),
            CategoryRow(state: menu, onPicked: onOpenMenu),
          ],
          if (menu.status == LoadStatus.ready && dishes.isNotEmpty) ...[
            heading('From the menu', onAll: onOpenMenu),
            SizedBox(
              height: 292,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: dishes.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (_, i) => SizedBox(width: 176, child: DishCard(item: dishes[i])),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
