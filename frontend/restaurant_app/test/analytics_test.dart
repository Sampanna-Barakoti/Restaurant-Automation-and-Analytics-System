import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_app/core/utils/money.dart';
import 'package:restaurant_app/features/analytics/data/analytics_api.dart';
import 'package:restaurant_app/features/analytics/view/analytics_screen.dart';
import 'package:restaurant_app/shared/widgets/demo_banner.dart';
import 'package:restaurant_app/shared/widgets/role_shell.dart';

import 'menu_test.dart' show FakeMenuApi;
import 'tables_and_staff_test.dart' show pumpWithAuth;

DishStats dish(
  int id,
  String name,
  String cat,
  bool veg,
  int qty,
  String rev,
  String cost,
  String profit, {
  int uncosted = 0,
}) => DishStats.fromJson({
  'menu_item_id': id,
  'name': name,
  'category_id': 1,
  'category_name': cat,
  'is_vegetarian': veg,
  'quantity': qty,
  'orders': qty,
  'revenue': rev,
  'ingredient_cost': cost,
  'gross_profit': profit,
  'uncosted_lines': uncosted,
});

/// Same shape the backend returns (see backend/tests/test_analytics.py).
AnalyticsReport sample() => AnalyticsReport(
  AnalyticsSummary.fromJson({
    'orders': 2,
    'items_sold': 4,
    'revenue': '870.00',
    'ingredient_cost': '314.00',
    'gross_profit': '556.00',
    'gross_margin_pct': '63.91',
    'avg_order_value': '435.00',
    'veg': {'items': 1, 'revenue': '120.00'},
    'non_veg': {'items': 3, 'revenue': '750.00'},
    'uncosted_lines': 1,
    'discounts': '20.00',
    'refunds': '0.00',
    'waste_cost': '60.00',
  }),
  [
    for (final (d, r, p) in [('2026-03-01', '620.00', '404.00'), ('2026-03-02', '250.00', '-12.50')])
      TrendPoint.fromJson({
        'period': d,
        'orders': 1,
        'items_sold': 2,
        'revenue': r,
        'gross_profit': p,
        'waste_cost': '0.00',
      }),
  ],
  [
    dish(1, 'Chicken Momo', 'Mains', false, 3, '750.00', '314.00', '436.00'),
    dish(3, 'Mango Lassi', 'Drinks', true, 1, '120.00', '0.00', '120.00', uncosted: 1),
    dish(2, 'Dal Bhat', 'Mains', true, 0, '0.00', '0.00', '0.00'),
  ],
  [
    CategoryStats.fromJson({
      'category_name': 'Mains',
      'quantity': 3,
      'veg_quantity': 0,
      'revenue': '750.00',
      'gross_profit': '436.00',
    }),
  ],
  [
    IngredientStats.fromJson({
      'name': 'Chicken',
      'unit': 'g',
      'used_qty': '450.000',
      'used_cost': '290.00',
      'wasted_qty': '100.000',
      'wasted_cost': '60.00',
    }),
    IngredientStats.fromJson({
      'name': 'Salt',
      'unit': 'g',
      'used_qty': '0.000',
      'used_cost': '0.00',
      'wasted_qty': '0.000',
      'wasted_cost': '0.00',
    }),
  ],
);

class FakeAnalyticsApi implements AnalyticsApi {
  final asked = <AnalyticsFilter>[];

  @override
  Future<AnalyticsReport> report(AnalyticsFilter f) async {
    asked.add(f);
    return sample();
  }
}

void main() {
  test('money parses negative amounts (a loss)', () {
    expect(Money.parsePaisa('-12.50'), -1250);
    expect(Money.parsePaisa('556.00'), 55600);
  });

  test('filter picks granularity from the range and builds the query', () {
    final f = AnalyticsFilter(from: DateTime(2026, 3, 1), to: DateTime(2026, 3, 31), categoryId: 2);
    expect((f.days, f.granularity), (31, 'day'));
    expect(f.query, {'from': '2026-03-01', 'to': '2026-03-31', 'category': 2});
    expect(f.copyWith(to: DateTime(2026, 5, 1)).granularity, 'week');
    expect(f.copyWith(to: DateTime(2027, 1, 1)).granularity, 'month');
    expect(f.copyWith(categoryId: () => null).query.containsKey('category'), isFalse);
  });

  testWidgets('dashboard shows figures from the API and refetches on filter changes', (tester) async {
    final api = FakeAnalyticsApi();
    await pumpWithAuth(
      tester,
      Scaffold(
        body: AnalyticsScreen(api: api, menu: FakeMenuApi(), today: DateTime(2026, 3, 7)),
      ),
    );

    // Default: the last 7 days, all categories.
    expect(api.asked.single, AnalyticsFilter(from: DateTime(2026, 3, 1), to: DateTime(2026, 3, 7)));
    expect(find.text('Rs. 870.00'), findsOneWidget);
    expect(find.text('Rs. 556.00'), findsWidgets);
    expect(find.text('63.9% margin'), findsOneWidget);
    expect(find.textContaining('1 sold line(s) are for dishes without a recipe'), findsOneWidget);
    expect(find.textContaining('Veg: 1 items (25%)'), findsOneWidget);
    expect(find.textContaining('Non-veg: 3 items (75%)'), findsOneWidget);
    expect(find.text('Mango Lassi (no recipe)'), findsOneWidget);
    expect(find.text('Chicken'), findsOneWidget); // used ingredient listed
    expect(find.text('Salt'), findsNothing); // untouched ingredient hidden
    expect(find.text('Sales'), findsWidgets); // chart legend

    await tester.tap(find.text('30 days'));
    await tester.pumpAndSettle();
    expect(api.asked.last, AnalyticsFilter(from: DateTime(2026, 2, 6), to: DateTime(2026, 3, 7)));

    await tester.tap(find.text('All categories'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Drinks').last);
    await tester.pumpAndSettle();
    expect(api.asked.last.categoryId, 2);
    // Only that category's dishes are offered.
    await tester.tap(find.text('All dishes'));
    await tester.pumpAndSettle();
    expect(find.text('Dal Bhat'), findsWidgets); // still in the report's tables behind the menu
    await tester.tap(find.text('Mango Lassi').last);
    await tester.pumpAndSettle();
    expect((api.asked.last.categoryId, api.asked.last.itemId), (2, 3));
  });

  testWidgets('dashboard fits a phone', (tester) async {
    await pumpWithAuth(
      tester,
      Scaffold(
        body: AnalyticsScreen(api: FakeAnalyticsApi(), menu: FakeMenuApi()),
      ),
    );
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).first, const Offset(0, -1500));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('phone navigation puts extra sections under More', (tester) async {
    final picked = <int>[];
    final labels = ['Tables', 'Menu', 'Inventory', 'Analytics', 'Bills', 'Staff', 'Settings'];
    await pumpWithAuth(
      tester,
      RoleShell(
        title: 'Admin',
        destinations: [for (final l in labels) ShellDestination(l, Icons.circle)],
        selectedIndex: 5,
        onDestinationSelected: picked.add,
        body: const SizedBox(),
      ),
    );
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(find.text('Bills'), findsNothing);
    expect(find.text('More'), findsOneWidget);
    await tester.tap(find.text('Analytics'));
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(picked, [3, 6]);
  });

  testWidgets('staff screens say DEMO DATA only on the demo database', (tester) async {
    Widget shell() => const RoleShell(title: 'Admin', body: Text('body'));
    addTearDown(() => DemoBanner.isDemo = null);
    DemoBanner.isDemo = Future.value(false);
    await pumpWithAuth(tester, shell());
    expect(find.textContaining('DEMO DATA'), findsNothing);
    DemoBanner.isDemo = Future.value(true);
    await pumpWithAuth(tester, Container(key: UniqueKey(), child: shell()));
    expect(find.textContaining('DEMO DATA'), findsOneWidget);
    expect(find.text('body'), findsOneWidget);
  });
}
