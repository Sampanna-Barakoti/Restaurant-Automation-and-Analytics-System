import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/api/api_client.dart';
import '../../menu/data/menu_api.dart';
import '../../purchasing/data/purchasing_api.dart';
import '../../purchasing/view/purchases_screen.dart';
import '../../purchasing/view/suppliers_screen.dart';
import '../../waste/data/waste_api.dart';
import '../../waste/view/waste_screen.dart';
import '../bloc/ingredients_cubit.dart';
import '../data/inventory_api.dart';
import 'ingredients_screen.dart';

/// Admin Inventory: stock (ingredients, batches, ledger), purchases, suppliers and waste.
class InventoryScreen extends StatelessWidget {
  const InventoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final api = context.read<ApiClient>();
    final inventory = InventoryApi(api), purchasing = PurchasingApi(api);
    return DefaultTabController(
      length: 4,
      child: Column(children: [
        const TabBar(tabs: [Tab(text: 'Stock'), Tab(text: 'Purchases'), Tab(text: 'Suppliers'), Tab(text: 'Waste')]),
        Expanded(
          child: TabBarView(children: [
            BlocProvider(create: (_) => IngredientsCubit(inventory)..load(), child: const IngredientsScreen()),
            PurchasesScreen(api: purchasing, inventory: inventory),
            SuppliersScreen(api: purchasing),
            WasteScreen(api: WasteApi(api), inventory: inventory, menu: MenuApi(api)),
          ]),
        ),
      ]),
    );
  }
}
