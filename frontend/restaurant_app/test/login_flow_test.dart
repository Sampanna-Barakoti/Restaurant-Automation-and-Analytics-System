import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_app/main.dart';

import 'fakes.dart';

void main() {
  testWidgets('sign in, land on own dashboard, sign out', (tester) async {
    await tester.pumpWidget(RestaurantApp(api: offlineApi(), authRepository: FakeAuthRepository()));
    await tester.pumpAndSettle();
    expect(find.text('Staff sign in'), findsOneWidget);

    // Client-side validation
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Enter your email'), findsOneWidget);
    expect(find.text('Enter your password'), findsOneWidget);

    // Wrong password shows the server message
    await tester.enterText(find.widgetWithText(TextFormField, 'Email'), 'sita@example.com');
    await tester.enterText(find.widgetWithText(TextFormField, 'Password'), 'wrong');
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Incorrect email or password'), findsOneWidget);

    // Correct password routes a waiter to the waiter area
    await tester.enterText(find.widgetWithText(TextFormField, 'Password'), 'right-password');
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    // Waiters land on the tables board (no backend in widget tests, so it shows its error state).
    expect(find.text('Orders'), findsOneWidget); // waiters land on the order board
    expect(find.text('Tables'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);

    // Sign out returns to login
    await tester.tap(find.byTooltip('Account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    expect(find.text('Staff sign in'), findsOneWidget);
  });
}
