import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_app/core/utils/money.dart';
import 'package:restaurant_app/features/kitchen/view/availability_screen.dart';
import 'package:restaurant_app/features/menu/bloc/menu_cubit.dart';
import 'package:restaurant_app/features/menu/data/menu_api.dart';
import 'package:restaurant_app/features/menu/view/menu_admin_screen.dart';

import 'tables_and_staff_test.dart' show pumpWithAuth;

const mains = MenuCategory(id: 1, name: 'Mains');
const drinks = MenuCategory(id: 2, name: 'Drinks');
const momo = MenuItem(id: 1, categoryId: 1, name: 'Chicken Momo', pricePaisa: 25000, isVegetarian: false,
    description: 'Steamed dumplings');
const dal = MenuItem(id: 2, categoryId: 1, name: 'Dal Bhat', pricePaisa: 30000, isVegetarian: true);
const lassi = MenuItem(id: 3, categoryId: 2, name: 'Mango Lassi', pricePaisa: 15050, isVegetarian: true);

class FakeMenuApi implements MenuApi {
  List<MenuItem> store = [momo, dal, lassi];
  final saved = <Map<String, dynamic>>[];
  final availability = <String>[];

  @override
  Future<List<MenuCategory>> categories({bool includeInactive = false}) async => [mains, drinks];
  @override
  Future<List<MenuItem>> items({bool includeInactive = false}) async => store;

  @override
  Future<MenuItem> saveItem({int? id, required Map<String, dynamic> data}) async {
    saved.add(data);
    final item = MenuItem(
        id: id ?? 99,
        categoryId: data['category_id'] as int,
        name: data['name'] as String,
        pricePaisa: Money.parsePaisa(data['price'] as String),
        isVegetarian: data['is_vegetarian'] as bool);
    store = [...store.where((i) => i.id != item.id), item];
    return item;
  }

  @override
  Future<MenuItem> setAvailability(int id, bool available) async {
    availability.add('$id $available');
    final i = store.firstWhere((x) => x.id == id);
    return MenuItem(id: i.id, categoryId: i.categoryId, name: i.name, pricePaisa: i.pricePaisa,
        isVegetarian: i.isVegetarian, isAvailable: available);
  }

  @override
  Future<MenuCategory> saveCategory({int? id, required Map<String, dynamic> data}) => throw UnimplementedError();
  @override
  Future<MenuItem> uploadImage(int id, Uint8List bytes, String filename) => throw UnimplementedError();
}

void main() {
  group('Money', () {
    test('parses API decimals exactly', () {
      expect(Money.parsePaisa('150.50'), 15050);
      expect(Money.parsePaisa('150.5'), 15050);
      expect(Money.parsePaisa('300'), 30000);
      expect(Money.parsePaisa('0.07'), 7);
    });
    test('validates user input', () {
      expect(Money.tryParseInput('250.5'), 25050);
      expect(Money.tryParseInput('-1'), isNull);
      expect(Money.tryParseInput('1.005'), isNull);
      expect(Money.tryParseInput('abc'), isNull);
    });
    test('round-trips to API format and formats for display', () {
      expect(Money.toApi(15050), '150.50');
      expect(Money.toApi(7), '0.07');
      expect(Money.format(125000), 'Rs. 1,250.00');
    });
  });

  test('MenuCubit filters by search, category and veg', () async {
    final cubit = MenuCubit(FakeMenuApi());
    await cubit.load();
    expect(cubit.state.visibleItems, [momo, dal, lassi]);
    cubit.search('DUMPLING');
    expect(cubit.state.visibleItems, [momo]);
    cubit.search('');
    cubit.filterVeg(VegFilter.veg);
    expect(cubit.state.visibleItems, [dal, lassi]);
    cubit.filterCategory(2);
    expect(cubit.state.visibleItems, [lassi]);
    cubit.filterCategory(null);
    expect(cubit.state.visibleItems, [dal, lassi]);
  });

  testWidgets('admin adds a dish with price validation', (tester) async {
    final api = FakeMenuApi();
    await pumpWithAuth(tester, BlocProvider(create: (_) => MenuCubit(api)..load(), child: const MenuAdminScreen()));
    expect(find.text('Rs. 150.50'), findsOneWidget);

    await tester.tap(find.text('Add dish'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Dish name'), 'Veg Thukpa');
    await tester.enterText(find.widgetWithText(TextFormField, 'Price'), '12.345');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Choose a category'), findsOneWidget);
    expect(find.text('Enter a price like 250 or 250.50'), findsOneWidget);

    await tester.tap(find.byType(DropdownButtonFormField<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mains').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Price'), '220.5');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(api.saved.single['price'], '220.50');
    expect(api.saved.single['category_id'], 1);
    expect(find.text('Veg Thukpa'), findsOneWidget);
  });

  testWidgets('kitchen marks a dish sold out', (tester) async {
    final api = FakeMenuApi();
    await pumpWithAuth(tester, BlocProvider(create: (_) => MenuCubit(api)..load(), child: const AvailabilityScreen()));
    expect(find.text('0 sold out'), findsOneWidget);

    await tester.tap(find.widgetWithText(SwitchListTile, 'Chicken Momo'));
    await tester.pumpAndSettle();
    expect(api.availability, ['1 false']);
    expect(find.text('1 sold out'), findsOneWidget);
    expect(find.textContaining('Sold out'), findsOneWidget);
  });
}
