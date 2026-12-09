import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_app/core/utils/quantity.dart';
import 'package:restaurant_app/features/inventory/bloc/ingredients_cubit.dart';
import 'package:restaurant_app/features/inventory/data/inventory_api.dart';
import 'package:restaurant_app/features/inventory/view/ingredients_screen.dart';
import 'package:restaurant_app/features/purchasing/data/purchasing_api.dart';
import 'package:restaurant_app/features/purchasing/view/purchases_screen.dart';

import 'inventory_test.dart' show FakeInventoryApi;
import 'tables_and_staff_test.dart' show pumpWithAuth;

class FakePurchasingApi implements PurchasingApi {
  final created = <Map<String, dynamic>>[];
  final calls = <String>[];
  var store = <Purchase>[];

  @override
  Future<List<Supplier>> suppliers({bool includeInactive = false}) async =>
      const [Supplier(id: 1, name: 'Valley Meats')];
  @override
  Future<List<Purchase>> purchases() async => store;

  @override
  Future<Purchase> create(int supplierId, List<Map<String, dynamic>> lines, {String? notes}) async {
    created.add({'supplier_id': supplierId, 'items': lines});
    final p = Purchase(id: 7, supplierName: 'Valley Meats', status: PurchaseStatus.draft, orderDate: DateTime(2026, 12, 9),
        items: const [], totalPaisa: 150000);
    store = [p];
    return p;
  }

  Purchase _with(int id, PurchaseStatus s) {
    final p = store.firstWhere((x) => x.id == id);
    final n = Purchase(id: p.id, supplierName: p.supplierName, status: s, orderDate: p.orderDate, items: p.items,
        totalPaisa: p.totalPaisa);
    store = [n];
    return n;
  }

  @override
  Future<Purchase> receive(int id) async => (calls..add('receive $id'), _with(id, PurchaseStatus.received)).$2;
  @override
  Future<Purchase> setStatus(int id, PurchaseStatus status) async =>
      (calls..add('${status.name} $id'), _with(id, status)).$2;
  @override
  Future<Supplier> saveSupplier({int? id, required Map<String, dynamic> data}) => throw UnimplementedError();
}

void main() {
  test('unit costs read the way people buy', () {
    expect(unitCostLabel('0.6000', 'g'), 'Rs. 600.00 per kg');
    expect(unitCostLabel('0.0800', 'ml'), 'Rs. 80.00 per l');
    expect(unitCostLabel('12.5000', 'pcs'), 'Rs. 12.50 per pcs');
  });

  testWidgets('stock list shows alerts; adjusting stock from the detail page', (tester) async {
    final api = FakeInventoryApi()
      ..alertsResult = StockAlerts(
        lowStock: const [(id: 1, name: 'Burger bun', stock: '4.000', unit: 'pcs')],
        expiring: [
          StockBatch(id: 1, ingredientId: 2, ingredientName: 'Cheese', baseUnit: 'g', receivedQty: '500.000',
              remainingQty: '500.000', unitCost: '1.5000', receivedAt: DateTime(2026, 12, 1),
              expiryDate: DateTime.now().add(const Duration(days: 1))),
        ],
      );
    await pumpWithAuth(tester, BlocProvider(create: (_) => IngredientsCubit(api)..load(), child: const IngredientsScreen()));
    expect(find.textContaining('Low stock: Burger bun (4 pcs)'), findsOneWidget);
    expect(find.textContaining('1 expiring within 3 days: Cheese'), findsOneWidget);
    expect(find.textContaining('Rs. 1500.00 per kg'), findsOneWidget); // cheese, per kg

    await tester.tap(find.text('Cheese'));
    await tester.pumpAndSettle();
    expect(find.text('500 g in stock'), findsOneWidget);
    await tester.tap(find.text('Adjust stock'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Quantity'), '200');
    await tester.enterText(find.widgetWithText(TextField, 'Note (optional)'), 'Count');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(api.adjustments, ['2 -200 g stock_count Count']); // "Missing" is the default
    expect(find.text('300 g in stock'), findsOneWidget);
  });

  testWidgets('new purchase: supplier, line in kg, saved as draft, then received', (tester) async {
    final purchasing = FakePurchasingApi();
    await pumpWithAuth(tester, PurchasesScreen(api: purchasing, inventory: FakeInventoryApi()));
    await tester.tap(find.text('New purchase'));
    await tester.pumpAndSettle();

    final save = find.widgetWithText(FilledButton, 'Save as draft');
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await tester.tap(find.widgetWithText(DropdownButtonFormField<Supplier>, 'Supplier'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Valley Meats').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(DropdownButtonFormField<Ingredient>, 'Ingredient'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cheese').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Quantity'), '2.5');
    await tester.enterText(find.widgetWithText(TextField, 'Price per kg'), '600');
    await tester.pumpAndSettle();
    expect(find.textContaining('Total Rs. 1,500.00'), findsOneWidget);
    await tester.tap(save);
    await tester.pumpAndSettle();

    expect(purchasing.created.single['items'], [
      {'ingredient_id': 2, 'quantity': '2.5', 'unit_code': 'kg', 'unit_cost': '600'},
    ]);
    expect(find.textContaining('#7 · Valley Meats'), findsOneWidget);
    await tester.tap(find.textContaining('#7 · Valley Meats'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Receive into stock'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Receive'));
    await tester.pumpAndSettle();
    expect(purchasing.calls, ['receive 7']);
    expect(find.textContaining('Received'), findsWidgets);
  });
}
