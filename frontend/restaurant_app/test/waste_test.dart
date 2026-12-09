import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_app/features/inventory/data/inventory_api.dart';
import 'package:restaurant_app/features/inventory/view/ingredient_detail_page.dart';
import 'package:restaurant_app/features/menu/data/menu_api.dart';
import 'package:restaurant_app/features/waste/data/waste_api.dart';
import 'package:restaurant_app/features/waste/view/waste_screen.dart';

import 'inventory_test.dart' show FakeInventoryApi, cheese;
import 'menu_test.dart' show FakeMenuApi;
import 'tables_and_staff_test.dart' show pumpWithAuth;

class FakeWasteApi implements WasteApi {
  final calls = <String>[];
  var store = <WasteEntry>[];

  WasteEntry _add(String name, bool food, String qty, String unit, WasteReason r) {
    final e = WasteEntry(id: store.length + 1, isFood: food, itemName: name, quantity: qty, unit: unit, reason: r,
        costPaisa: 21600, at: DateTime(2026, 12, 9, 14));
    store = [e, ...store];
    return e;
  }

  @override
  Future<WasteEntry> recordFood(int menuItemId, int portions, WasteReason reason, {String? note}) async {
    calls.add('food $menuItemId $portions ${reason.api} $note');
    return _add('Chicken Momo', true, '$portions.000', 'portions', reason);
  }

  @override
  Future<WasteEntry> recordIngredient(int ingredientId, String quantity, String unitCode, WasteReason reason,
      {int? batchId, String? note}) async {
    calls.add('ingredient $ingredientId $quantity $unitCode ${reason.api} batch=$batchId');
    return _add('Cheese', false, quantity, unitCode, reason);
  }

  @override
  Future<List<WasteEntry>> list({required DateTime from, required DateTime to}) async => store;

  @override
  Future<WasteSummary> summary({required DateTime from, required DateTime to}) async => WasteSummary(
        totalPaisa: store.length * 21600,
        records: store.length,
        foodPaisa: store.where((e) => e.isFood).length * 21600,
        ingredientPaisa: store.where((e) => !e.isFood).length * 21600,
        byReason: [for (final e in store) (reason: e.reason, records: 1, costPaisa: 21600)],
        topItems: [for (final e in store) (name: e.itemName, isFood: e.isFood, records: 1, costPaisa: 21600)],
      );
}

void main() {
  test('reason codes round-trip to the API', () {
    for (final r in WasteReason.values) {
      expect(WasteReason.parse(r.api), r);
    }
    expect(WasteReason.customerReturn.api, 'customer_return');
    expect(WasteReason.forFood, isNot(contains(WasteReason.cancelledAfterPrep)));
  });

  testWidgets('kitchen records a dropped dish', (tester) async {
    final api = FakeWasteApi();
    await pumpWithAuth(tester,
        WasteScreen(api: api, inventory: FakeInventoryApi(), menu: FakeMenuApi(), showSummary: false));
    expect(find.text('No waste recorded in this period.'), findsOneWidget);

    await tester.tap(find.text('Record waste'));
    await tester.pumpAndSettle();
    final record = find.widgetWithText(FilledButton, 'Record');
    await tester.tap(find.widgetWithText(DropdownButtonFormField<MenuItem>, 'Dish'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Chicken Momo').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Portions'), '1.5');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(DropdownButtonFormField<WasteReason>, 'Reason'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dropped').last);
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(record).onPressed, isNull); // whole portions only
    await tester.enterText(find.widgetWithText(TextField, 'Portions'), '2');
    await tester.pumpAndSettle();
    await tester.tap(record);
    await tester.pumpAndSettle();

    expect(api.calls, ['food 1 2 dropped null']);
    expect(find.text('Chicken Momo · 2 portions'), findsOneWidget);
    expect(find.textContaining('Waste cost'), findsNothing); // summary is admin-only
  });

  testWidgets('admin sees the cost summary', (tester) async {
    final api = FakeWasteApi();
    await api.recordFood(1, 2, WasteReason.overcooked);
    await pumpWithAuth(tester, WasteScreen(api: api, inventory: FakeInventoryApi(), menu: FakeMenuApi()));
    expect(find.text('Waste cost Rs. 216.00'), findsOneWidget);
    expect(find.text('Overcooked (1)'), findsOneWidget);
  });

  testWidgets('expired batch can be written off from the ingredient page', (tester) async {
    final waste = FakeWasteApi();
    final inventory = FakeInventoryApi()
      ..batchStore = [
        StockBatch(id: 4, ingredientId: 2, ingredientName: 'Cheese', baseUnit: 'g', receivedQty: '500.000',
            remainingQty: '300.000', unitCost: '1.5000', receivedAt: DateTime(2026, 12, 1),
            expiryDate: DateTime.now().subtract(const Duration(days: 2))),
        StockBatch(id: 5, ingredientId: 2, ingredientName: 'Cheese', baseUnit: 'g', receivedQty: '200.000',
            remainingQty: '200.000', unitCost: '1.5000', receivedAt: DateTime(2026, 12, 5),
            expiryDate: DateTime.now().add(const Duration(days: 10))),
      ];
    await pumpWithAuth(tester, IngredientDetailPage(api: inventory, ingredient: cheese, waste: waste, onEdit: () {}));
    expect(find.text('Expired'), findsOneWidget);
    expect(find.text('Write off'), findsOneWidget); // only the expired batch
    await tester.tap(find.text('Write off'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Write off'));
    await tester.pumpAndSettle();
    expect(waste.calls, ['ingredient 2 300.000 g expired batch=4']);
  });
}
