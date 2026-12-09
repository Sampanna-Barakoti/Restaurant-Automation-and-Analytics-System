// Runs only against a live backend:
//   flutter test test/live_api_test.dart --dart-define=LIVE_API_URL=http://localhost:8765/api/v1 \
//     --dart-define=LIVE_EMAIL=... --dart-define=LIVE_PASSWORD=...
// No testWidgets here on purpose: the widget binding would replace real HTTP with a mock.
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_app/core/api/api_client.dart';
import 'package:restaurant_app/core/api/live_updates.dart';
import 'package:restaurant_app/features/admin/data/users_api.dart';
import 'package:restaurant_app/features/analytics/data/analytics_api.dart';
import 'package:restaurant_app/features/analytics/data/insights_api.dart';
import 'package:restaurant_app/features/auth/data/auth_repository.dart';
import 'package:restaurant_app/features/billing/data/billing_api.dart';
import 'package:restaurant_app/features/customer/data/customer_api.dart';
import 'package:restaurant_app/features/inventory/data/inventory_api.dart';
import 'package:restaurant_app/features/menu/data/menu_api.dart';
import 'package:restaurant_app/features/orders/data/order.dart';
import 'package:restaurant_app/features/orders/data/orders_api.dart';
import 'package:restaurant_app/features/purchasing/data/purchasing_api.dart';
import 'package:restaurant_app/features/tables/data/tables_api.dart';
import 'package:restaurant_app/features/waste/data/waste_api.dart';
import 'package:restaurant_app/shared/models/user.dart';

import 'fakes.dart';

const _url = String.fromEnvironment('LIVE_API_URL');
const _email = String.fromEnvironment('LIVE_EMAIL');
const _password = String.fromEnvironment('LIVE_PASSWORD');

void main() {
  final skip = _url.isEmpty ? 'LIVE_API_URL not set' : null;

  test('login, automatic token refresh, and session expiry against the real API', () async {
    final tokens = MemoryTokenStorage();
    final api = ApiClient(tokens: tokens, baseUrl: _url);
    final repo = AuthRepository(api);
    var expiredEvents = 0;
    api.sessionExpired.listen((_) => expiredEvents++);

    await expectLater(repo.login(_email, 'definitely-wrong'),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 401)));

    final user = await repo.login(_email, _password);
    expect(user.role, UserRole.admin);

    // Broken access token -> interceptor refreshes with the refresh token and retries transparently.
    tokens.access = 'broken';
    expect(await repo.restoreSession(), user);
    expect(tokens.access, isNot('broken'));
    expect(expiredEvents, 0);

    // Both tokens invalid -> session expired event, tokens cleared, user signed out.
    tokens.access = 'broken';
    tokens.refresh = 'broken';
    expect(await repo.restoreSession(), isNull);
    await Future<void>.delayed(Duration.zero);
    expect(expiredEvents, 1);
    expect(tokens.access, isNull);
  }, skip: skip);

  test('tables and users APIs parse real responses', () async {
    final api = ApiClient(tokens: MemoryTokenStorage(), baseUrl: _url);
    await AuthRepository(api).login(_email, _password);
    final tables = TablesApi(api), users = UsersApi(api);

    final staff = await users.list();
    expect(staff.any((u) => u.email == _email && u.isActive), isTrue);

    final number = 9000 + DateTime.now().millisecondsSinceEpoch % 999;
    var t = await tables.create(number: number, capacity: 2);
    expect(t.status, TableStatus.available);
    expect(t.qrUrl, contains('/#/t/'));

    await expectLater(tables.create(number: number, capacity: 2),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 409)));

    t = await tables.setStatus(t.id, TableStatus.cleaning);
    expect(t.status, TableStatus.cleaning);

    await tables.openVisit(t.id);
    t = (await tables.list()).firstWhere((x) => x.id == t.id);
    expect(t.status, TableStatus.occupied);
    expect(t.hasOpenVisit, isTrue);

    await tables.closeEmptyVisit(t.id);
    final oldUrl = t.qrUrl;
    t = await tables.regenerateQr(t.id);
    expect(t.qrUrl, isNot(oldUrl));
    t = await tables.update(t.id, {'is_active': false});
    expect(t.isActive, isFalse);
  }, skip: skip);

  test('menu API: categories, dishes, image upload and availability', () async {
    final api = ApiClient(tokens: MemoryTokenStorage(), baseUrl: _url);
    await AuthRepository(api).login(_email, _password);
    final menu = MenuApi(api);
    final tag = DateTime.now().millisecondsSinceEpoch;

    final cat = await menu.saveCategory(data: {'name': 'Live $tag', 'display_order': 5});
    var item = await menu.saveItem(data: {
      'category_id': cat.id, 'name': 'Live Momo $tag', 'price': '250.50', 'is_vegetarian': false,
    });
    expect(item.pricePaisa, 25050);

    // 1x1 PNG
    final png = Uint8List.fromList([
      0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 0x0D, 0x49, 0x48, 0x44, 0x52, 0, 0, 0, 1, 0, 0, 0, 1,
      8, 6, 0, 0, 0, 0x1F, 0x15, 0xC4, 0x89, 0, 0, 0, 0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0, 1, 0, 0,
      5, 0, 1, 0x0D, 0x0A, 0x2D, 0xB4, 0, 0, 0, 0, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
    ]);
    item = await menu.uploadImage(item.id, png, 'photo.png');
    final served = await Dio().get<List<int>>(item.fullImageUrl!.replaceFirst(
        RegExp(r'^https?://[^/]+'), Uri.parse(_url).origin), options: Options(responseType: ResponseType.bytes));
    expect(served.data, png);

    await expectLater(menu.uploadImage(item.id, Uint8List.fromList('not an image'.codeUnits), 'x.png'),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 415)));

    item = await menu.setAvailability(item.id, false);
    expect(item.isAvailable, isFalse);
    final public = await menu.items();
    expect(public.firstWhere((i) => i.id == item.id).isAvailable, isFalse);
  }, skip: skip);

  test('inventory API: ingredients and recipes with unit conversion', () async {
    final api = ApiClient(tokens: MemoryTokenStorage(), baseUrl: _url);
    await AuthRepository(api).login(_email, _password);
    final inv = InventoryApi(api), menu = MenuApi(api);
    final tag = DateTime.now().millisecondsSinceEpoch;

    expect((await inv.units()).map((u) => u.code), containsAll(['g', 'kg', 'pcs']));
    final cheese = await inv.saveIngredient(data: {'name': 'Cheese $tag', 'base_unit': 'g', 'min_stock_level': '100'});
    expect(cheese.minStockLevel, '100.000');
    expect(cheese.isLowStock, isTrue);
    final bun = await inv.saveIngredient(data: {'name': 'Bun $tag', 'base_unit': 'pcs'});

    final cat = await menu.saveCategory(data: {'name': 'Recipes $tag'});
    final dish = await menu.saveItem(data: {'category_id': cat.id, 'name': 'Burger $tag', 'price': '400', 'is_vegetarian': false});

    final recipe = await inv.saveRecipe(dish.id, [
      {'ingredient_id': bun.id, 'quantity': '1', 'unit_code': 'pcs'},
      {'ingredient_id': cheese.id, 'quantity': '0.02', 'unit_code': 'kg'},
    ]);
    final cheeseLine = recipe.lines.firstWhere((l) => l.ingredientId == cheese.id);
    expect(cheeseLine.baseQuantity, '20.000');
    expect(recipe.pricePaisa, 40000);
    expect(recipe.estimatedCostPaisa, isNull); // no purchases recorded yet

    await expectLater(inv.saveRecipe(dish.id, [{'ingredient_id': bun.id, 'quantity': '5', 'unit_code': 'g'}]),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 400)));
    expect((await inv.recipe(dish.id)).lines.length, 2); // failed save changed nothing
  }, skip: skip);

  test('customer ordering: QR visit, place, list, cancel, server-side prices', () async {
    final staff = ApiClient(tokens: MemoryTokenStorage(), baseUrl: _url);
    await AuthRepository(staff).login(_email, _password);
    final tag = DateTime.now().millisecondsSinceEpoch;
    final table = await TablesApi(staff).create(number: 8000 + tag % 999, capacity: 4);
    final menu = MenuApi(staff);
    final cat = await menu.saveCategory(data: {'name': 'Cust $tag'});
    final dish = await menu.saveItem(
        data: {'category_id': cat.id, 'name': 'Cust Dal $tag', 'price': '300.00', 'is_vegetarian': true});

    // A phone with no staff login: the QR token is all it has.
    final phone = CustomerApi(ApiClient(tokens: MemoryTokenStorage(), baseUrl: _url));
    await expectLater(phone.startVisit('not-a-real-token'),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 404)));
    final visit = await phone.startVisit(table.qrUrl.split('/#/t/').last);
    expect(visit.tableNumber, table.number);

    final order = await phone.placeOrder([
      {'menu_item_id': dish.id, 'quantity': 2, 'special_instructions': 'no onion', 'unit_price': '1.00'},
    ], note: 'window seat');
    expect(order.status, OrderStatus.pending);
    expect(order.subtotalPaisa, 60000); // the sent price is ignored
    expect(order.items.single.specialInstructions, 'no onion');
    expect((await phone.orders()).map((o) => o.id), [order.id]);

    final cancelled = await phone.cancel(order.id);
    expect(cancelled.status, OrderStatus.cancelled);
    await expectLater(phone.cancel(order.id),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 409)));

    await menu.setAvailability(dish.id, false);
    await expectLater(phone.placeOrder([{'menu_item_id': dish.id, 'quantity': 1}]),
        throwsA(isA<ApiException>().having((e) => e.message, 'message', contains('Sold out'))));
  }, skip: skip);

  test('waiter: accept, edit, reject, cancel, and order for a table', () async {
    final admin = ApiClient(tokens: MemoryTokenStorage(), baseUrl: _url);
    await AuthRepository(admin).login(_email, _password);
    final tag = DateTime.now().millisecondsSinceEpoch;
    await UsersApi(admin).create(
        fullName: 'Live Waiter', email: 'waiter$tag@example.com', password: 'waiter-pass-123', role: UserRole.waiter);
    final waiterClient = ApiClient(tokens: MemoryTokenStorage(), baseUrl: _url);
    await AuthRepository(waiterClient).login('waiter$tag@example.com', 'waiter-pass-123');
    final orders = OrdersApi(waiterClient);

    final table = await TablesApi(admin).create(number: 7000 + tag % 999, capacity: 4);
    final menu = MenuApi(admin);
    final cat = await menu.saveCategory(data: {'name': 'Waiter $tag'});
    final momo = await menu.saveItem(
        data: {'category_id': cat.id, 'name': 'W Momo $tag', 'price': '250.00', 'is_vegetarian': false});
    final dal = await menu.saveItem(
        data: {'category_id': cat.id, 'name': 'W Dal $tag', 'price': '300.00', 'is_vegetarian': true});

    final phone = CustomerApi(ApiClient(tokens: MemoryTokenStorage(), baseUrl: _url));
    await phone.startVisit(table.qrUrl.split('/#/t/').last);
    final a = await phone.placeOrder([{'menu_item_id': momo.id, 'quantity': 1}]);
    final b = await phone.placeOrder([{'menu_item_id': dal.id, 'quantity': 1}]);

    expect((await orders.list(statuses: [OrderStatus.pending])).map((o) => o.id), containsAll([a.id, b.id]));

    var o = await orders.accept(a.id);
    expect(o.status, OrderStatus.accepted);
    await expectLater(orders.accept(a.id), throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 409)));

    o = await orders.editItems(a.id, [
      {'menu_item_id': momo.id, 'quantity': 2, 'special_instructions': 'less oil'},
      {'menu_item_id': dal.id, 'quantity': 1},
    ]);
    expect(o.subtotalPaisa, 80000);

    o = await orders.reject(b.id, 'Out of dal');
    expect((await phone.orders()).firstWhere((x) => x.id == b.id).statusReason, 'Out of dal');

    o = await orders.cancel(a.id, 'Guest left');
    expect(o.status, OrderStatus.cancelled);

    final mine = await orders.place(table.id, [{'menu_item_id': dal.id, 'quantity': 3}], note: 'birthday');
    expect(mine.status, OrderStatus.accepted);
    expect(mine.source, 'waiter');
    expect(mine.subtotalPaisa, 90000);
    expect((await phone.orders()).map((x) => x.id), contains(mine.id)); // same table visit
  }, skip: skip);

  test('WebSocket: staff and the table phone get live order updates', () async {
    final admin = ApiClient(tokens: MemoryTokenStorage(), baseUrl: _url);
    await AuthRepository(admin).login(_email, _password);
    final tag = DateTime.now().millisecondsSinceEpoch;
    final table = await TablesApi(admin).create(number: 6000 + tag % 999, capacity: 2);
    final menu = MenuApi(admin);
    final cat = await menu.saveCategory(data: {'name': 'WS $tag'});
    final dish = await menu.saveItem(
        data: {'category_id': cat.id, 'name': 'WS Dish $tag', 'price': '100.00', 'is_vegetarian': true});

    final phoneClient = ApiClient(tokens: MemoryTokenStorage(), baseUrl: _url);
    final phone = CustomerApi(phoneClient);
    await phone.startVisit(table.qrUrl.split('/#/t/').last);

    final staffLive = LiveUpdates.staff(admin), phoneLive = LiveUpdates.customer(phoneClient, () async => phone.token);
    final staffEvents = <Map<String, dynamic>>[], phoneEvents = <Map<String, dynamic>>[];
    staffLive.events.listen(staffEvents.add);
    phoneLive.events.listen(phoneEvents.add);
    staffLive.start();
    phoneLive.start();
    Future<void> until(bool Function() ok) async {
      for (var i = 0; i < 50 && !ok(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(ok(), isTrue);
    }

    await until(() => staffEvents.isNotEmpty && phoneEvents.isNotEmpty); // both 'connected'

    final o = await phone.placeOrder([{'menu_item_id': dish.id, 'quantity': 1}]);
    final orders = OrdersApi(admin);
    await orders.accept(o.id);
    await orders.startCooking(o.id);
    await orders.ready(o.id);

    List<String> statuses(List<Map<String, dynamic>> evs) => [
          for (final e in evs)
            if (e['order'] is Map && (e['order'] as Map)['id'] == o.id) (e['order'] as Map)['status'] as String,
        ];
    await until(() => statuses(phoneEvents).length == 4 && statuses(staffEvents).length == 4);
    expect(statuses(phoneEvents), ['pending', 'accepted', 'preparing', 'ready']);
    expect(staffEvents.firstWhere((e) => e['type'] == 'order.created')['order']['id'], o.id);

    await staffLive.close();
    await phoneLive.close();
  }, skip: skip);

  test('billing: bill, discount, split payment, visit closes, rates frozen', () async {
    final admin = ApiClient(tokens: MemoryTokenStorage(), baseUrl: _url);
    await AuthRepository(admin).login(_email, _password);
    final tag = DateTime.now().millisecondsSinceEpoch;
    final tables = TablesApi(admin);
    var table = await tables.create(number: 5000 + tag % 999, capacity: 2);
    final menu = MenuApi(admin);
    final cat = await menu.saveCategory(data: {'name': 'Bill $tag'});
    final dish = await menu.saveItem(
        data: {'category_id': cat.id, 'name': 'Bill Dish $tag', 'price': '400.00', 'is_vegetarian': true});

    final phone = CustomerApi(ApiClient(tokens: MemoryTokenStorage(), baseUrl: _url));
    final visit = await phone.startVisit(table.qrUrl.split('/#/t/').last);
    final o = await phone.placeOrder([{'menu_item_id': dish.id, 'quantity': 2}]);
    final orders = OrdersApi(admin);
    final billing = BillingApi(admin);

    await expectLater(billing.generate(visit.sessionId),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 409))); // not served yet
    await orders.accept(o.id);
    await orders.startCooking(o.id);
    await orders.ready(o.id);
    await orders.served(o.id);

    final settings = await billing.settings();
    expect(settings.currency, 'NPR');
    var bill = await billing.generate(visit.sessionId);
    expect(bill.subtotal, 80000);
    bill = await billing.discount(bill.id, percent: '10', reason: 'Live test');
    expect(bill.discount, 8000);
    expect(bill.total, 72000 + bill.serviceCharge + bill.tax);

    bill = await billing.pay(bill.id, PaymentMethod.card, 10000, reference: 'slip-1');
    expect(bill.status, BillStatus.partiallyPaid);
    bill = await billing.pay(bill.id, PaymentMethod.cash, bill.due);
    expect(bill.status, BillStatus.paid);
    expect(bill.due, 0);
    expect(bill.payments.map((p) => p.method), [PaymentMethod.card, PaymentMethod.cash]);

    await expectLater(phone.orders(), throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 401)));
    table = (await tables.list()).firstWhere((t) => t.id == table.id);
    expect(table.status, TableStatus.cleaning);
    expect(table.hasOpenVisit, isFalse);
    expect((await billing.list(from: DateTime.now(), to: DateTime.now())).map((b) => b.id), contains(bill.id));
  }, skip: skip);

  test('inventory ledger: purchase in kg, cook deducts FEFO, short stock blocks cooking', () async {
    final admin = ApiClient(tokens: MemoryTokenStorage(), baseUrl: _url);
    await AuthRepository(admin).login(_email, _password);
    final tag = DateTime.now().millisecondsSinceEpoch;
    final inventory = InventoryApi(admin), purchasing = PurchasingApi(admin), orders = OrdersApi(admin);
    final rice = await inventory.saveIngredient(data: {'name': 'Rice $tag', 'base_unit': 'g', 'min_stock_level': '100'});
    final menu = MenuApi(admin);
    final cat = await menu.saveCategory(data: {'name': 'Ledger $tag'});
    final dish = await menu.saveItem(
        data: {'category_id': cat.id, 'name': 'Rice Bowl $tag', 'price': '200.00', 'is_vegetarian': true});
    await inventory.saveRecipe(dish.id, [{'ingredient_id': rice.id, 'quantity': '0.2', 'unit_code': 'kg'}]);
    final table = await TablesApi(admin).create(number: 4000 + tag % 999, capacity: 2);

    // No stock yet: ordering is refused with a clear reason.
    await expectLater(orders.place(table.id, [{'menu_item_id': dish.id, 'quantity': 1}]),
        throwsA(isA<ApiException>().having((e) => e.message, 'message', contains('Not enough stock'))));

    final supplier = await purchasing.saveSupplier(data: {'name': 'Supplier $tag'});
    final expiry = DateTime.now().add(const Duration(days: 2));
    var po = await purchasing.create(supplier.id, [
      {'ingredient_id': rice.id, 'quantity': '0.5', 'unit_code': 'kg', 'unit_cost': '120',
        'expiry_date': '${expiry.year}-${expiry.month.toString().padLeft(2, '0')}-${expiry.day.toString().padLeft(2, '0')}'},
    ]);
    expect(po.totalPaisa, 6000);
    po = await purchasing.receive(po.id);
    expect(po.status, PurchaseStatus.received);

    final a = await orders.place(table.id, [{'menu_item_id': dish.id, 'quantity': 2}]); // 400 g of 500 g
    final b = await orders.place(table.id, [{'menu_item_id': dish.id, 'quantity': 1}]); // 200 g: fits alone
    await orders.startCooking(a.id);
    var stock = (await inventory.ingredients()).firstWhere((i) => i.id == rice.id);
    expect(stock.currentStock, '100.000');
    expect(stock.isLowStock, isTrue);

    await expectLater(orders.startCooking(b.id),
        throwsA(isA<ApiException>().having((e) => e.message, 'message', contains('need 200 g, have 100 g'))));

    await inventory.adjust(rice.id, '0.3', 'kg', 'stock_count', note: 'Found a bag');
    await orders.startCooking(b.id);
    stock = (await inventory.ingredients()).firstWhere((i) => i.id == rice.id);
    expect(stock.currentStock, '200.000');
    expect(stock.latestUnitCost, '0.1200'); // Rs 120/kg = Rs 0.12/g

    final ledger = await inventory.movements(rice.id);
    expect(ledger.map((m) => m.type).toSet(), {'purchase', 'consumption', 'adjustment'});
    expect(ledger.fold<double>(0, (s, m) => s + double.parse(m.quantity)), 200); // ledger == stock
    expect((await inventory.alerts()).lowStock.map((i) => i.id), isNot(contains(rice.id)));
  }, skip: skip);

  test('waste: ingredient and dish waste leave stock, are costed, and add up in the summary', () async {
    final admin = ApiClient(tokens: MemoryTokenStorage(), baseUrl: _url);
    await AuthRepository(admin).login(_email, _password);
    final tag = DateTime.now().millisecondsSinceEpoch;
    final inventory = InventoryApi(admin), purchasing = PurchasingApi(admin), waste = WasteApi(admin);
    final oil = await inventory.saveIngredient(data: {'name': 'Oil $tag', 'base_unit': 'ml'});
    final cat = await MenuApi(admin).saveCategory(data: {'name': 'Waste $tag'});
    final fries = await MenuApi(admin).saveItem(
        data: {'category_id': cat.id, 'name': 'Fries $tag', 'price': '150.00', 'is_vegetarian': true});
    await inventory.saveRecipe(fries.id, [{'ingredient_id': oil.id, 'quantity': '50', 'unit_code': 'ml'}]);
    final supplier = await purchasing.saveSupplier(data: {'name': 'Oil Co $tag'});
    final po = await purchasing.create(supplier.id, [
      {'ingredient_id': oil.id, 'quantity': '1', 'unit_code': 'l', 'unit_cost': '300'},
    ]);
    await purchasing.receive(po.id);

    final before = await waste.summary(from: DateTime.now(), to: DateTime.now());
    final spilled = await waste.recordIngredient(oil.id, '0.1', 'l', WasteReason.dropped, note: 'Spilled');
    expect(spilled.costPaisa, 3000); // 100 ml x Rs 0.30
    final burnt = await waste.recordFood(fries.id, 2, WasteReason.overcooked);
    expect(burnt.costPaisa, 3000); // 2 x 50 ml
    await expectLater(waste.recordFood(fries.id, 50, WasteReason.overcooked),
        throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 409)));

    final oilNow = (await inventory.ingredients()).firstWhere((i) => i.id == oil.id);
    expect(oilNow.currentStock, '800.000');
    final after = await waste.summary(from: DateTime.now(), to: DateTime.now());
    expect(after.totalPaisa - before.totalPaisa, 6000);
    expect(after.records - before.records, 2);
    final listed = await waste.list(from: DateTime.now(), to: DateTime.now());
    expect(listed.where((e) => e.id == spilled.id).single.note, 'Spilled');
  }, skip: skip);

  test('analytics: a paid order shows up in every report, scoped by dish', () async {
    final admin = ApiClient(tokens: MemoryTokenStorage(), baseUrl: _url);
    await AuthRepository(admin).login(_email, _password);
    final tag = DateTime.now().millisecondsSinceEpoch;
    final table = await TablesApi(admin).create(number: 4000 + tag % 999, capacity: 2);
    final menu = MenuApi(admin);
    final cat = await menu.saveCategory(data: {'name': 'Stats $tag'});
    final dish = await menu.saveItem(
      data: {'category_id': cat.id, 'name': 'Stats Dish $tag', 'price': '400.00', 'is_vegetarian': true},
    );
    final phone = CustomerApi(ApiClient(tokens: MemoryTokenStorage(), baseUrl: _url));
    final visit = await phone.startVisit(table.qrUrl.split('/#/t/').last);
    final o = await phone.placeOrder([
      {'menu_item_id': dish.id, 'quantity': 2},
    ]);
    final orders = OrdersApi(admin), billing = BillingApi(admin);
    await orders.accept(o.id);
    await orders.startCooking(o.id);
    await orders.ready(o.id);
    await orders.served(o.id);
    final bill = await billing.generate(visit.sessionId);
    await billing.pay(bill.id, PaymentMethod.cash, bill.total);

    final today = DateTime.now();
    final r = await AnalyticsApi(admin)
        .report(AnalyticsFilter(from: today, to: today, categoryId: cat.id, itemId: dish.id));
    expect((r.summary.orders, r.summary.itemsSold, r.summary.revenue), (1, 2, 80000));
    expect((r.summary.vegItems, r.summary.uncostedLines, r.summary.grossProfit), (2, 1, 80000)); // no recipe
    expect(r.trend.single.revenue, 80000);
    expect(r.dishes.single.name, 'Stats Dish $tag');
    expect(r.categories.single.vegQuantity, 2);
    expect(r.ingredients, isA<List<IngredientStats>>());
  }, skip: skip);

  test('insights: every model trains (or says why not) and its results parse', () async {
    final admin = ApiClient(tokens: MemoryTokenStorage(), baseUrl: _url);
    await AuthRepository(admin).login(_email, _password);
    final api = InsightsApi(admin);
    // The test database holds almost no orders, so the honest answer is "insufficient data", never a crash.
    for (final run in [
      await api.trainBasket(),
      await api.trainSalesForecast(),
      await api.trainIngredientForecast(),
      await api.trainSegmentation(),
    ]) {
      expect(run.status, 'insufficient_data', reason: '${run.type}: ${run.notes}');
      expect(run.notes, isNotEmpty);
    }
    expect((await api.basket()).rules, isEmpty);
    expect((await api.salesForecast()).forecast, isEmpty);
    expect((await api.ingredientForecast()).items, isEmpty);
    final groups = await api.segmentation();
    expect((groups.run, groups.lastAttempt?.status), (null, 'insufficient_data'));
    await expectLater(
      InsightsApi(ApiClient(tokens: MemoryTokenStorage(), baseUrl: _url)).basket(),
      throwsA(isA<ApiException>()),
    );
  }, skip: skip);

  test('recommendations: customer and staff endpoints answer with the right credentials', () async {
    final admin = ApiClient(tokens: MemoryTokenStorage(), baseUrl: _url);
    await AuthRepository(admin).login(_email, _password);
    final tag = DateTime.now().millisecondsSinceEpoch;
    final table = await TablesApi(admin).create(number: 3000 + tag % 999, capacity: 2);
    final cat = await MenuApi(admin).saveCategory(data: {'name': 'Rec $tag'});
    final dish = await MenuApi(admin).saveItem(
        data: {'category_id': cat.id, 'name': 'Rec Dish $tag', 'price': '100.00', 'is_vegetarian': true});
    final phone = CustomerApi(ApiClient(tokens: MemoryTokenStorage(), baseUrl: _url));
    await phone.startVisit(table.qrUrl.split('/#/t/').last);
    // A brand-new dish has no rules, so nothing is suggested; the point is that both calls succeed.
    expect(await phone.recommendations([dish.id]), isEmpty);
    expect(await OrdersApi(admin).recommendations([dish.id]), isEmpty);
    await expectLater(CustomerApi(ApiClient(tokens: MemoryTokenStorage(), baseUrl: _url)).recommendations([dish.id]),
        throwsA(isA<ApiException>()));
  }, skip: skip);
}
