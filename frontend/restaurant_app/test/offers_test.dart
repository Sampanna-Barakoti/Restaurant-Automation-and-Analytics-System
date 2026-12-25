import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_app/core/api/api_client.dart';
import 'package:restaurant_app/features/customer/view/customer_app.dart';
import 'package:restaurant_app/features/offers/data/offers_api.dart';
import 'package:restaurant_app/features/offers/view/offers_admin_screen.dart';

import 'customer_test.dart' show FakeCustomerApi;
import 'fakes.dart';
import 'menu_test.dart' show FakeMenuApi;

class FakeOffersApi implements OffersApi {
  FakeOffersApi(this.offers, {this.fail = false});
  List<Offer> offers;
  final bool fail;
  final saved = <Map<String, dynamic>>[];

  @override
  Future<List<Offer>> current() async {
    if (fail) throw ApiException('down');
    return offers.where((o) => o.isActive).toList();
  }

  @override
  Future<List<Offer>> all() async => offers;

  @override
  Future<Offer> save({int? id, required Map<String, dynamic> data}) async {
    saved.add(data);
    return Offer(id: id ?? 9, title: data['title'] as String);
  }

  @override
  Future<Offer> uploadImage(int id, Uint8List bytes, String filename) async => Offer(id: id, title: 't');
}

const happy = Offer(id: 1, title: 'Happy hour', badge: 'Weekdays', description: 'Ask your waiter', endsOn: '2026-12-31');

Future<void> pumpCustomer(WidgetTester tester, FakeOffersApi offers) async {
  tester.view.physicalSize = const Size(400, 860);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(RepositoryProvider<ApiClient>.value(
    value: offlineApi(),
    child: MaterialApp(
      home: CustomerApp(qrToken: 'qr', customerApi: FakeCustomerApi(), menuApi: FakeMenuApi(), offersApi: offers),
    ),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('home shows current offers and the Offers tab lists them with dates', (tester) async {
    await pumpCustomer(tester, FakeOffersApi([happy, const Offer(id: 2, title: 'Hidden', isActive: false)]));
    expect(find.text('Happy hour'), findsOneWidget);
    expect(find.text('Hidden'), findsNothing); // switched-off offers never reach customers

    await tester.tap(find.text('Offers').last); // bottom bar
    await tester.pumpAndSettle();
    expect(find.text('Ask your waiter'), findsWidgets);
    expect(find.text('Until 2026-12-31'), findsOneWidget);
  });

  testWidgets('with no offers the Offers tab says so, and home has no offers section', (tester) async {
    await pumpCustomer(tester, FakeOffersApi([]));
    expect(find.text('Offers'), findsOneWidget); // only the bottom bar label
    await tester.tap(find.text('Offers'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No offers right now'), findsOneWidget);
  });

  testWidgets('offers that fail to load never block ordering', (tester) async {
    await pumpCustomer(tester, FakeOffersApi([], fail: true));
    expect(find.text('Table 4'), findsOneWidget);
    expect(find.text('From the menu'), findsOneWidget);
  });

  testWidgets('admin adds an offer', (tester) async {
    final api = FakeOffersApi([happy]);
    await tester.pumpWidget(MaterialApp(home: OffersAdminScreen(api: api)));
    await tester.pumpAndSettle();
    expect(find.text('Happy hour'), findsOneWidget);
    expect(find.textContaining('do not change prices'), findsOneWidget);

    await tester.tap(find.text('Add offer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save')); // title is required
    await tester.pumpAndSettle();
    expect(find.text('Required'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextFormField, 'Title'), 'Lunch deal');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(api.saved.single['title'], 'Lunch deal');
    expect(api.saved.single['starts_on'], isNull);
  });
}
