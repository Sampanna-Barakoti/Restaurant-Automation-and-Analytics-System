import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_app/core/api/api_client.dart';
import 'package:restaurant_app/core/api/live_updates.dart';
import 'package:restaurant_app/core/utils/money.dart';
import 'package:restaurant_app/features/customer/view/customer_app.dart';
import 'package:restaurant_app/features/kitchen/view/kitchen_screen.dart';
import 'package:restaurant_app/features/orders/bloc/orders_cubit.dart';
import 'package:restaurant_app/features/orders/data/order.dart';
import 'package:restaurant_app/features/orders/view/orders_screen.dart';

import 'customer_test.dart' show FakeCustomerApi, order;
import 'fakes.dart';
import 'menu_test.dart' show FakeMenuApi, momo, dal;
import 'tables_and_staff_test.dart' show FakeTablesApi, pumpWithAuth;
import 'waiter_orders_test.dart' show FakeOrdersApi;

/// The JSON the server pushes for an order (mirrors OrderOut).
Map<String, dynamic> pushed(String type, Order o, {DateTime? updatedAt}) => {
      'type': type,
      'order': {
        'id': o.id,
        'session_id': o.sessionId,
        'table_number': o.tableNumber,
        'source': o.source,
        'status': o.status.name,
        'special_instructions': o.specialInstructions,
        'status_reason': o.statusReason,
        'subtotal': Money.toApi(o.subtotalPaisa),
        'created_at': o.createdAt.toUtc().toIso8601String(),
        'updated_at': (updatedAt ?? o.updatedAt).toUtc().toIso8601String(),
        'items': [
          for (final l in o.items)
            {
              'id': l.id,
              'menu_item_id': l.menuItemId,
              'name': l.name,
              'is_vegetarian': l.isVegetarian,
              'quantity': l.quantity,
              'unit_price': Money.toApi(l.unitPricePaisa),
              'line_total': Money.toApi(l.lineTotalPaisa),
              'special_instructions': l.specialInstructions,
            },
        ],
      },
    };

void main() {
  testWidgets('waiter board shows pushed orders and announces them', (tester) async {
    final push = StreamController<Map<String, dynamic>>();
    await pumpWithAuth(
      tester,
      BlocProvider(
        create: (_) => OrdersCubit(FakeOrdersApi([]), live: LiveUpdates.fromStream(push.stream))..load(),
        child: OrdersScreen(tablesApi: FakeTablesApi(const []), menuApi: FakeMenuApi()),
      ),
    );
    expect(find.text('Needs confirmation (0)'), findsOneWidget);

    push.add(pushed('order.created', order(9, OrderStatus.pending, [(dal, 1)])));
    await tester.pumpAndSettle();
    expect(find.text('Needs confirmation (1)'), findsOneWidget);
    expect(find.text('New order from Table 4'), findsOneWidget);

    // A stale event (older than what we have) is ignored.
    push.add(pushed('order.updated', order(9, OrderStatus.cancelled, [(dal, 1)]),
        updatedAt: DateTime(2026, 12, 9, 11)));
    await tester.pumpAndSettle();
    expect(find.text('Needs confirmation (1)'), findsOneWidget);

    await push.close();
  });

  testWidgets('kitchen moves tickets from New to Cooking to Ready', (tester) async {
    final api = FakeOrdersApi([order(3, OrderStatus.accepted, [(momo, 2)])]);
    await pumpWithAuth(tester, BlocProvider(create: (_) => OrdersCubit(api)..load(), child: const KitchenScreen()));
    expect(find.text('New (1)'), findsOneWidget);

    await tester.tap(find.text('Start cooking'));
    await tester.pumpAndSettle();
    expect(find.text('New (0)'), findsOneWidget);
    expect(find.text('Cooking (1)'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Ready'));
    await tester.pumpAndSettle();
    expect(find.text('Ready for pickup (1)'), findsOneWidget);
    expect(api.calls, ['start 3', 'ready 3']);
  });

  testWidgets('customer sees status changes pushed live', (tester) async {
    final api = FakeCustomerApi();
    final placed = await api.placeOrder([{'menu_item_id': momo.id, 'quantity': 1}]);
    final push = StreamController<Map<String, dynamic>>();
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(RepositoryProvider<ApiClient>.value(
      value: offlineApi(),
      child: MaterialApp(
        home: CustomerApp(
            qrToken: 'qr', customerApi: api, menuApi: FakeMenuApi(), live: LiveUpdates.fromStream(push.stream)),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('My orders'));
    await tester.pumpAndSettle();
    expect(find.text('Waiting for confirmation'), findsOneWidget);

    push.add(pushed('order.updated', order(placed.id, OrderStatus.preparing, [(momo, 1)]),
        updatedAt: DateTime(2026, 12, 9, 12, 5)));
    await tester.pumpAndSettle();
    expect(find.text('Being cooked'), findsOneWidget);

    // Another table's order is ignored.
    push.add(pushed('order.created', Order(
      id: 77, sessionId: 999, tableNumber: 9, source: 'customer', status: OrderStatus.pending,
      items: const [], subtotalPaisa: 0, createdAt: DateTime(2026), updatedAt: DateTime(2026),
    )));
    await tester.pumpAndSettle();
    expect(find.textContaining('#77'), findsNothing);
    await push.close();
  });
}
