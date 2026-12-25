import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_app/core/theme/app_theme.dart';
import 'package:restaurant_app/features/customer/bloc/cart_cubit.dart';
import 'package:restaurant_app/features/customer/view/customer_menu_page.dart';
import 'package:restaurant_app/shared/widgets/menu_widgets.dart';

import 'menu_test.dart' show momo;

void main() {
  testWidgets('the dish photo area always fills the whole width of the card', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.customer(), // the app's card theme has no outer margin
      home: BlocProvider(
        create: (_) => CartCubit(),
        child: Scaffold(body: Center(child: SizedBox(width: 180, height: 292, child: DishCard(item: momo)))),
      ),
    ));
    final card = tester.getSize(find.byType(Card));
    final photo = tester.getSize(find.byType(MenuImage));
    expect(photo.width, card.width);
    expect(photo.height, 112);
  });
}
