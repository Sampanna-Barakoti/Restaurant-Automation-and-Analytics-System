import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_app/core/utils/quantity.dart';
import 'package:restaurant_app/features/inventory/bloc/ingredients_cubit.dart';
import 'package:restaurant_app/features/inventory/bloc/recipe_cubit.dart';
import 'package:restaurant_app/features/inventory/data/inventory_api.dart';
import 'package:restaurant_app/features/inventory/view/ingredients_screen.dart';
import 'package:restaurant_app/features/inventory/view/recipe_editor.dart';

import 'tables_and_staff_test.dart' show pumpWithAuth;

const allUnits = [
  Unit(code: 'g', name: 'gram', dimension: 'mass', factorToBase: 1),
  Unit(code: 'kg', name: 'kilogram', dimension: 'mass', factorToBase: 1000),
  Unit(code: 'pcs', name: 'piece', dimension: 'count', factorToBase: 1),
  Unit(code: 'dozen', name: 'dozen', dimension: 'count', factorToBase: 12),
];
const bun = Ingredient(id: 1, name: 'Burger bun', baseUnit: 'pcs', currentStock: '0.000', minStockLevel: '10.000',
    isLowStock: true, latestUnitCost: '40.0000');
const cheese = Ingredient(id: 2, name: 'Cheese', baseUnit: 'g', currentStock: '500.000', minStockLevel: '0.000',
    latestUnitCost: '1.5000');
const lettuce = Ingredient(id: 3, name: 'Lettuce', baseUnit: 'g', currentStock: '0.000', minStockLevel: '0.000');

class FakeInventoryApi implements InventoryApi {
  final savedRecipes = <List<Map<String, dynamic>>>[];
  final savedIngredients = <Map<String, dynamic>>[];
  List<Ingredient> store = [bun, cheese, lettuce];

  @override
  Future<List<Unit>> units() async => allUnits;

  @override
  Future<List<Ingredient>> ingredients({bool includeInactive = false}) async => store;

  @override
  Future<Recipe> recipe(int menuItemId) async =>
      const Recipe(menuItemId: 5, menuItemName: 'Chicken Burger', pricePaisa: 40000, lines: [
        RecipeLine(ingredientId: 1, ingredientName: 'Burger bun', quantity: '1.000', unitCode: 'pcs',
            baseQuantity: '1.000', baseUnit: 'pcs', estimatedCostPaisa: 4000),
      ]);

  @override
  Future<Recipe> saveRecipe(int menuItemId, List<Map<String, dynamic>> lines) async {
    savedRecipes.add(lines);
    return const Recipe(menuItemId: 5, menuItemName: 'Chicken Burger', pricePaisa: 40000, lines: []);
  }

  final adjustments = <String>[];
  StockAlerts alertsResult = const StockAlerts(lowStock: [], expiring: []);
  List<StockBatch> batchStore = const [];

  @override
  Future<List<StockBatch>> batches(int ingredientId) async => batchStore;
  @override
  Future<List<StockMovement>> movements(int ingredientId) async => const [];
  @override
  Future<StockAlerts> alerts() async => alertsResult;
  @override
  Future<void> adjust(int ingredientId, String quantity, String unitCode, String reason, {String? note}) async {
    adjustments.add('$ingredientId $quantity $unitCode $reason $note');
    store = [
      for (final i in store)
        i.id == ingredientId
            ? Ingredient(id: i.id, name: i.name, baseUnit: i.baseUnit, minStockLevel: i.minStockLevel,
                currentStock: '${double.parse(i.currentStock) + double.parse(quantity) * (unitCode == 'kg' ? 1000 : 1)}')
            : i,
    ];
  }

  @override
  Future<Ingredient> saveIngredient({int? id, required Map<String, dynamic> data}) async {
    savedIngredients.add(data);
    final i = Ingredient(id: id ?? 9, name: data['name'] as String, baseUnit: data['base_unit'] as String? ?? 'g',
        currentStock: '0.000', minStockLevel: '${data['min_stock_level']}.000');
    store = [...store.where((x) => x.id != i.id), i];
    return i;
  }
}

void main() {
  test('formatQty and isValidQty', () {
    expect(formatQty('20.000'), '20');
    expect(formatQty('0.250'), '0.25');
    expect(formatQty('12'), '12');
    expect(isValidQty('0.025'), isTrue);
    expect(isValidQty('0'), isFalse);
    expect(isValidQty('0', allowZero: true), isTrue);
    expect(isValidQty('1.0005'), isFalse);
  });

  test('recipe estimate converts units and refuses to guess missing prices', () async {
    final cubit = RecipeCubit(FakeInventoryApi(), 5);
    await cubit.load();
    expect(cubit.state.totalCost, 40.0); // 1 bun x Rs 40

    cubit.addLine();
    cubit.setIngredient(1, cheese.id);
    expect(cubit.state.lines[1].unitCode, 'g'); // defaults to base unit
    expect(cubit.state.unitsFor(cheese.id).map((u) => u.code), ['g', 'kg']); // no pcs for cheese
    cubit.setQuantity(1, '0.02');
    cubit.setUnit(1, 'kg');
    expect(cubit.state.totalCost, closeTo(70.0, 1e-9)); // + 20 g x Rs 1.50

    cubit.addLine();
    cubit.setIngredient(2, lettuce.id);
    cubit.setQuantity(2, '15');
    expect(cubit.state.totalCost, isNull); // lettuce has no purchase price yet
  });

  testWidgets('recipe editor: removing a line keeps the other lines\' text, then saves', (tester) async {
    final api = FakeInventoryApi();
    await pumpWithAuth(tester,
        BlocProvider(create: (_) => RecipeCubit(api, 5)..load(), child: const RecipeEditor(dishName: 'Chicken Burger')));
    expect(find.text('Rs. 40.00'), findsWidgets);

    await tester.tap(find.text('Add ingredient'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<int>).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cheese').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Qty').last, '20');
    await tester.pumpAndSettle();
    expect(find.text('Rs. 70.00'), findsOneWidget); // live total
    expect(find.text('82.5%'), findsOneWidget);

    // Remove the bun row: the cheese row must keep "20".
    await tester.tap(find.byTooltip('Remove').first);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextFormField, '20'), findsOneWidget);

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(api.savedRecipes.single, [
      {'ingredient_id': 2, 'quantity': '20', 'unit_code': 'g'},
    ]);
  });

  testWidgets('recipe editor validates empty lines', (tester) async {
    final api = FakeInventoryApi();
    await pumpWithAuth(tester,
        BlocProvider(create: (_) => RecipeCubit(api, 5)..load(), child: const RecipeEditor(dishName: 'Chicken Burger')));
    await tester.tap(find.text('Add ingredient'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Choose'), findsWidgets);
    expect(find.text('Above 0, max 3 decimals'), findsOneWidget);
    expect(api.savedRecipes, isEmpty);
  });

  testWidgets('ingredients: low-stock filter and add form', (tester) async {
    final api = FakeInventoryApi();
    await pumpWithAuth(tester,
        BlocProvider(create: (_) => IngredientsCubit(api)..load(), child: const IngredientsScreen()));
    expect(find.text('Low stock (1)'), findsOneWidget);
    expect(find.text('500 g'), findsOneWidget);

    await tester.tap(find.text('Low stock (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Cheese'), findsNothing);
    expect(find.text('Burger bun'), findsOneWidget);
    await tester.tap(find.text('Low stock (1)'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Add ingredient'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Name'), 'Sauce');
    await tester.enterText(find.widgetWithText(TextFormField, 'Minimum stock level (g)'), '-5');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Enter 0 or more (max 3 decimals)'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextFormField, 'Minimum stock level (g)'), '200');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(api.savedIngredients.single, {'name': 'Sauce', 'min_stock_level': '200', 'base_unit': 'g'});
    expect(find.text('Sauce'), findsOneWidget);
  });
}
