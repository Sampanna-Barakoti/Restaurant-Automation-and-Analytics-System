import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_app/features/orders/bloc/orders_cubit.dart';
import 'package:restaurant_app/features/orders/data/order.dart';
import 'package:restaurant_app/features/orders/data/orders_api.dart';
import 'package:restaurant_app/features/recommendations/data/suggestion.dart';
import 'package:restaurant_app/features/orders/view/orders_screen.dart';

import 'customer_test.dart' show order;
import 'menu_test.dart' show FakeMenuApi, momo, dal;
import 'tables_and_staff_test.dart' show FakeTablesApi, pumpWithAuth, table;

class FakeOrdersApi implements OrdersApi {
  FakeOrdersApi(this.store);
  List<Order> store;
  final calls = <String>[];

  @override
  Future<List<Suggestion>> recommendations(List<int> itemIds) async => const [];

  Order _set(int id, OrderStatus s, {String? reason}) {
    final o = store.firstWhere((x) => x.id == id);
    final n = order(o.id, s, [for (final l in o.items) (l.menuItemId == momo.id ? momo : dal, l.quantity)],
        reason: reason);
    store = [for (final x in store) x.id == id ? n : x];
    return n;
  }

  @override
  Future<List<Order>> list({List<OrderStatus>? statuses}) async => store.where((o) => !o.status.isClosed).toList();
  @override
  Future<Order> accept(int id) async => (calls..add('accept $id'), _set(id, OrderStatus.accepted)).$2;
  @override
  Future<Order> reject(int id, String reason) async =>
      (calls..add('reject $id $reason'), _set(id, OrderStatus.rejected, reason: reason)).$2;
  @override
  Future<Order> cancel(int id, String reason) async =>
      (calls..add('cancel $id $reason'), _set(id, OrderStatus.cancelled, reason: reason)).$2;
  @override
  Future<Order> startCooking(int id) async => (calls..add('start $id'), _set(id, OrderStatus.preparing)).$2;
  @override
  Future<Order> ready(int id) async => (calls..add('ready $id'), _set(id, OrderStatus.ready)).$2;
  @override
  Future<Order> served(int id) async => (calls..add('served $id'), _set(id, OrderStatus.served)).$2;

  @override
  Future<Order> place(int tableId, List<Map<String, dynamic>> lines, {String? note}) async {
    calls.add('place $tableId ${[for (final l in lines) '${l['menu_item_id']}x${l['quantity']}']}');
    final o = order(100, OrderStatus.accepted, [for (final l in lines) (l['menu_item_id'] == momo.id ? momo : dal, l['quantity'] as int)]);
    store = [...store, o];
    return o;
  }

  @override
  Future<Order> editItems(int id, List<Map<String, dynamic>> lines) async {
    calls.add('edit $id ${[for (final l in lines) '${l['menu_item_id']}x${l['quantity']}']}');
    final o = order(id, OrderStatus.pending, [for (final l in lines) (l['menu_item_id'] == momo.id ? momo : dal, l['quantity'] as int)]);
    store = [for (final x in store) x.id == id ? o : x];
    return o;
  }
}

Future<FakeOrdersApi> pumpBoard(WidgetTester tester, List<Order> orders) async {
  final api = FakeOrdersApi(orders);
  await pumpWithAuth(
    tester,
    BlocProvider(
      create: (_) => OrdersCubit(api)..load(),
      child: OrdersScreen(tablesApi: FakeTablesApi([table(1), table(2)]), menuApi: FakeMenuApi()),
    ),
  );
  return api;
}

void main() {
  testWidgets('waiter accepts one order and rejects another with a reason', (tester) async {
    final api = await pumpBoard(tester, [
      order(1, OrderStatus.pending, [(momo, 2)]),
      order(2, OrderStatus.pending, [(dal, 1)]),
    ]);
    expect(find.text('Needs confirmation (2)'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Accept').first);
    await tester.pumpAndSettle();
    expect(find.text('Needs confirmation (1)'), findsOneWidget);
    expect(find.text('In progress (1)'), findsOneWidget);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Reject'));
    await tester.pumpAndSettle();
    final rejectBtn = find.widgetWithText(FilledButton, 'Reject');
    expect(tester.widget<FilledButton>(rejectBtn).onPressed, isNull); // reason required
    await tester.enterText(find.byType(TextField), 'Out of dal');
    await tester.pumpAndSettle();
    await tester.tap(rejectBtn);
    await tester.pumpAndSettle();

    expect(api.calls, ['accept 1', 'reject 2 Out of dal']);
    expect(find.text('Needs confirmation (0)'), findsOneWidget);
  });

  testWidgets('ready orders can be marked served', (tester) async {
    final api = await pumpBoard(tester, [order(5, OrderStatus.ready, [(momo, 1)])]);
    await tester.tap(find.text('Mark served'));
    await tester.pumpAndSettle();
    expect(api.calls, ['served 5']);
  });

  testWidgets('waiter places an order for a table', (tester) async {
    final api = await pumpBoard(tester, []);
    await tester.tap(find.text('New order'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Table 2'));
    await tester.pumpAndSettle();
    expect(find.text('New order · Table 2'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Add Dal Bhat'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('View order'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Send to kitchen'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm order'));
    await tester.pumpAndSettle();

    expect(api.calls, ['place 2 [${dal.id}x1]']);
    expect(find.text('In progress (1)'), findsOneWidget); // back on the board
  });

  testWidgets('editing pre-fills the cart with the order', (tester) async {
    final api = await pumpBoard(tester, [order(7, OrderStatus.pending, [(momo, 2)])]);
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('One more Chicken Momo'));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('View order'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save changes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm order'));
    await tester.pumpAndSettle();
    expect(api.calls, ['edit 7 [${momo.id}x3]']);
  });
}
