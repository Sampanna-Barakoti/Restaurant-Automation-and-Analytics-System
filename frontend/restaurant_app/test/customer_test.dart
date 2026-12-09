import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_app/core/api/api_client.dart';
import 'package:restaurant_app/features/customer/bloc/cart_cubit.dart';
import 'package:restaurant_app/features/customer/bloc/customer_cubit.dart';
import 'package:restaurant_app/features/customer/data/customer_api.dart';
import 'package:restaurant_app/features/customer/view/customer_app.dart';
import 'package:restaurant_app/features/menu/data/menu_api.dart';
import 'package:restaurant_app/features/orders/data/order.dart';
import 'package:restaurant_app/features/recommendations/data/suggestion.dart';
import 'package:restaurant_app/shared/models/load_status.dart';

import 'fakes.dart';
import 'menu_test.dart' show FakeMenuApi, momo, dal, lassi;

Order order(int id, OrderStatus status, List<(MenuItem, int)> lines, {String? reason}) {
  final now = DateTime(2026, 12, 9, 12);
  final items = [
    for (final (i, q) in lines)
      OrderLine(
          id: i.id,
          menuItemId: i.id,
          name: i.name,
          isVegetarian: i.isVegetarian,
          quantity: q,
          unitPricePaisa: i.pricePaisa,
          lineTotalPaisa: i.pricePaisa * q),
  ];
  return Order(
    id: id,
    sessionId: 1,
    tableNumber: 4,
    source: 'customer',
    status: status,
    items: items,
    subtotalPaisa: items.fold(0, (s, l) => s + l.lineTotalPaisa),
    createdAt: now,
    updatedAt: now,
    statusReason: reason,
  );
}

class FakeCustomerApi implements CustomerApi {
  final store = <Order>[];
  final suggestionsAsked = <List<int>>[];
  var suggestions = <Suggestion>[];
  bool failSuggest = false;
  final placed = <List<Map<String, dynamic>>>[];
  String? failPlaceWith;
  bool badQr = false;

  @override
  String? get token => 't';

  @override
  Future<CustomerVisit> startVisit(String qrToken) async {
    if (badQr) throw ApiException('This table QR code is not valid.', statusCode: 404);
    return const CustomerVisit(token: 't', sessionId: 1, tableNumber: 4);
  }

  @override
  Future<List<Order>> orders() async => List.of(store);

  @override
  Future<List<Suggestion>> recommendations(List<int> itemIds) async {
    suggestionsAsked.add(itemIds);
    if (failSuggest) throw ApiException('model offline', statusCode: 500);
    return [for (final s in suggestions) if (!itemIds.contains(s.menuItemId)) s];
  }

  @override
  Future<Order> placeOrder(List<Map<String, dynamic>> lines, {String? note}) async {
    if (failPlaceWith != null) throw ApiException(failPlaceWith!, statusCode: 409);
    placed.add(lines);
    final byId = {for (final i in [momo, dal, lassi]) i.id: i};
    final o = order(store.length + 1, OrderStatus.pending,
        [for (final l in lines) (byId[l['menu_item_id']]!, l['quantity'] as int)]);
    store.insert(0, o);
    return o;
  }

  @override
  Future<Order> cancel(int orderId) async {
    final i = store.indexWhere((o) => o.id == orderId);
    final o = store[i];
    return store[i] = order(o.id, OrderStatus.cancelled, [for (final l in o.items) (momo, l.quantity)],
        reason: 'Cancelled by customer');
  }
}

Future<void> pumpCustomer(WidgetTester tester, FakeCustomerApi api) async {
  tester.view.physicalSize = const Size(400, 860); // phone
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(RepositoryProvider<ApiClient>.value(
    value: offlineApi(),
    child: MaterialApp(home: CustomerApp(qrToken: 'qr', customerApi: api, menuApi: FakeMenuApi())),
  ));
  await tester.pumpAndSettle();
}

void main() {
  group('CartCubit', () {
    test('adds, steps, clamps and removes', () {
      final c = CartCubit()
        ..add(momo)
        ..add(momo)
        ..add(dal);
      expect(c.state.count, 3);
      expect(c.state.totalPaisa, 25000 * 2 + 30000);
      c.setQuantity(momo, 999);
      expect(c.state.quantityOf(momo.id), CartCubit.maxPerItem);
      c.setQuantity(dal, 0);
      expect(c.state.lines.map((l) => l.item.id), [momo.id]);
    });

    test('sends ids, quantities and notes but never prices', () {
      final c = CartCubit()
        ..add(momo)
        ..setLineNote(momo.id, '  less spicy ');
      final line = c.state.toApiLines().single;
      expect(line['menu_item_id'], momo.id);
      expect(line['quantity'], 1);
      expect(line['special_instructions'], 'less spicy');
      expect(line.keys.any((k) => k.contains('price')), isFalse);
    });
  });

  test('a suggestion parses the backend response', () {
    final s = Suggestion.fromJson({
      'menu_item_id': 7, 'name': 'Coke', 'price': '90.00', 'is_vegetarian': true, 'image_url': null,
      'because': ['Chicken Momo'], 'confidence': 0.53, 'lift': 1.48,
    });
    expect((s.menuItemId, s.name, s.pricePaisa), (7, 'Coke', 9000));
    expect(s.because, ['Chicken Momo']);
  });

  test('CustomerCubit reports a bad QR code', () async {
    final cubit = CustomerCubit(FakeCustomerApi()..badQr = true, 'nope');
    await cubit.start();
    expect(cubit.state.status, LoadStatus.failure);
    expect(cubit.state.error, contains('not valid'));
    await cubit.close();
  });

  testWidgets('customer orders from the menu, confirms, then tracks and cancels', (tester) async {
    final api = FakeCustomerApi();
    await pumpCustomer(tester, api);
    expect(find.text('Table 4'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Add Chicken Momo'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('One more Chicken Momo'));
    await tester.pumpAndSettle();
    expect(find.textContaining('View order · Rs. 500.00'), findsOneWidget);

    await tester.tap(find.textContaining('View order'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Place order'));
    await tester.pumpAndSettle();
    expect(find.text('Confirm your order'), findsOneWidget);
    await tester.tap(find.text('Confirm order'));
    await tester.pumpAndSettle();

    expect(api.placed.single.single['quantity'], 2);
    // Back on the home screen, switched to My orders.
    expect(find.text('Order #1'), findsOneWidget);
    expect(find.text('Waiting for confirmation'), findsOneWidget);

    await tester.tap(find.text('Cancel order'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Cancel order'));
    await tester.pumpAndSettle();
    expect(find.text('Cancelled'), findsOneWidget);
    expect(find.text('Reason: Cancelled by customer'), findsOneWidget);
  });

  testWidgets('a failed order keeps the cart and shows the reason', (tester) async {
    final api = FakeCustomerApi()..failPlaceWith = 'Sold out: Chicken Momo';
    await pumpCustomer(tester, api);
    await tester.tap(find.bySemanticsLabel('Add Chicken Momo'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('View order'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Place order'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm order'));
    await tester.pumpAndSettle();

    expect(find.text('Sold out: Chicken Momo'), findsOneWidget);
    expect(find.text('Your order'), findsOneWidget); // still on the cart
    expect(find.text('Place order'), findsOneWidget);
  });

  testWidgets('cart suggests dishes that go well and adds one on tap', (tester) async {
    final api = FakeCustomerApi()
      ..suggestions = [
        const Suggestion(menuItemId: 3, name: 'Mango Lassi', pricePaisa: 15050, because: ['Chicken Momo'])
      ];
    await pumpCustomer(tester, api);
    await tester.tap(find.bySemanticsLabel('Add Chicken Momo'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('View order'));
    await tester.pumpAndSettle();

    expect(api.suggestionsAsked.last, [momo.id]);
    expect(find.text('Goes well with'), findsOneWidget);
    await tester.tap(find.text('Mango Lassi · Rs. 150.50'));
    await tester.pumpAndSettle();
    expect(api.suggestionsAsked.last, [momo.id, lassi.id]); // asked again for the new cart
    expect(find.text('Mango Lassi'), findsOneWidget); // now a cart line
    expect(find.text('Goes well with'), findsNothing); // nothing left to suggest
    expect(find.text('Rs. 400.50'), findsWidgets); // subtotal: 250 + 150.50
  });

  testWidgets('a failing recommendation service never breaks the cart', (tester) async {
    final api = FakeCustomerApi()..failSuggest = true;
    await pumpCustomer(tester, api);
    await tester.tap(find.bySemanticsLabel('Add Chicken Momo'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('View order'));
    await tester.pumpAndSettle();
    expect(find.text('Goes well with'), findsNothing);
    expect(find.text('Place order'), findsOneWidget);
  });
}
