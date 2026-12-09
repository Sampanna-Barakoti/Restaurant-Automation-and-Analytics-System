import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_app/core/api/api_client.dart';
import 'package:restaurant_app/core/api/live_updates.dart';
import 'package:restaurant_app/core/utils/money.dart';
import 'package:restaurant_app/features/billing/data/billing_api.dart';
import 'package:restaurant_app/features/billing/view/bill_screen.dart';
import 'package:restaurant_app/features/customer/view/customer_app.dart';

import 'customer_test.dart' show FakeCustomerApi;
import 'fakes.dart';
import 'menu_test.dart' show FakeMenuApi;
import 'tables_and_staff_test.dart' show pumpWithAuth;

/// Server-like maths so the screen is tested against realistic numbers.
class FakeBillingApi implements BillingApi {
  int discountPaisa = 0;
  final payments = <BillPayment>[];
  final calls = <String>[];
  static const subtotal = 80000; // Rs. 800

  Bill get bill {
    final base = subtotal - discountPaisa;
    final service = (base * 10 / 100).round();
    final tax = ((base + service) * 13 / 100).round();
    final total = base + service + tax;
    final paid = payments.fold(0, (s, p) => s + (p.isRefund ? -p.amountPaisa : p.amountPaisa));
    final status = paid == 0 && payments.isEmpty
        ? BillStatus.unpaid
        : paid >= total
            ? BillStatus.paid
            : BillStatus.partiallyPaid;
    return Bill(
      id: 1, sessionId: 5, tableNumber: 3, status: status,
      lines: const [BillLine('Momo', 2, 25000, 50000), BillLine('Dal Bhat', 1, 30000, 30000)],
      subtotal: subtotal, discount: discountPaisa, serviceRate: '10.00', serviceCharge: service, vatRate: '13.00',
      tax: tax, total: total, paid: paid, due: status == BillStatus.paid ? 0 : total - paid,
      payments: List.of(payments), generatedAt: DateTime(2026, 12, 9, 13),
      discountReason: discountPaisa > 0 ? 'Regular' : null,
    );
  }

  @override
  Future<Bill> generate(int sessionId) async => (calls..add('generate $sessionId'), bill).$2;
  @override
  Future<Bill> get(int billId) async => bill;
  @override
  Future<Bill> pay(int billId, PaymentMethod method, int amountPaisa, {String? reference}) async {
    calls.add('pay ${method.name} ${Money.toApi(amountPaisa)}');
    payments.add(BillPayment(isRefund: false, method: method, amountPaisa: amountPaisa, by: 'Sita', at: DateTime(2026)));
    return bill;
  }

  @override
  Future<Bill> discount(int billId, {int? amountPaisa, String? percent, required String reason}) async {
    calls.add('discount ${percent ?? amountPaisa} $reason');
    discountPaisa = percent != null ? (subtotal * double.parse(percent) / 100).round() : amountPaisa!;
    return bill;
  }

  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError(i.memberName.toString());
}

Future<FakeBillingApi> pumpBill(WidgetTester tester, {required bool admin}) async {
  final api = FakeBillingApi();
  await pumpWithAuth(tester, BillScreen(api: api, isAdmin: admin, sessionId: 5));
  return api;
}

void main() {
  testWidgets('waiter takes a part payment, then cash with change', (tester) async {
    final api = await pumpBill(tester, admin: false);
    // 800 + 80 service + 114.40 VAT
    expect(find.text('Rs. 994.40'), findsOneWidget);
    expect(find.text('Service charge (10%)'), findsOneWidget);
    expect(find.text('VAT (13%)'), findsOneWidget);
    expect(find.textContaining('discount'), findsNothing); // waiters can't discount

    await tester.tap(find.textContaining('Take payment'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Card'));
    await tester.enterText(find.widgetWithText(TextField, 'Amount'), '400');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Record payment'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Rs. 594.40 due'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5)); // let the first snackbar go
    await tester.pumpAndSettle();

    await tester.tap(find.textContaining('Take payment'));
    await tester.pumpAndSettle();
    // Overpaying is blocked in the form.
    await tester.enterText(find.widgetWithText(TextField, 'Amount'), '600');
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Record payment')).onPressed, isNull);
    await tester.enterText(find.widgetWithText(TextField, 'Amount'), '594.40');
    await tester.enterText(find.widgetWithText(TextField, 'Cash received (optional)'), '1000');
    await tester.pumpAndSettle();
    expect(find.text('Change to give: Rs. 405.60'), findsOneWidget);
    await tester.tap(find.text('Record payment'));
    await tester.pumpAndSettle();

    expect(api.calls, ['generate 5', 'pay card 400.00', 'pay cash 594.40']);
    expect(find.text('Paid in full. Table 3 is set to cleaning.'), findsOneWidget);
    expect(find.textContaining('Take payment'), findsNothing);
  });

  testWidgets('admin applies a percentage discount with a reason', (tester) async {
    final api = await pumpBill(tester, admin: true);
    await tester.tap(find.text('Add discount'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Percent of subtotal'), '10');
    await tester.pumpAndSettle();
    expect(find.text('Discount: Rs. 80.00 (0 removes it)'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Apply')).onPressed, isNull); // reason
    await tester.enterText(find.widgetWithText(TextField, 'Reason (shown on the bill)'), 'Regular');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(api.calls.last, 'discount 10 Regular');
    expect(find.text('Rs. 894.96'), findsOneWidget); // 720 + 72 + 102.96
  });

  testWidgets('customer phone shows thanks after the bill is paid and does not reopen the table', (tester) async {
    final customer = FakeCustomerApi();
    final push = StreamController<Map<String, dynamic>>();
    await tester.pumpWidget(RepositoryProvider<ApiClient>.value(
      value: offlineApi(),
      child: MaterialApp(
        home: CustomerApp(
            qrToken: 'qr', customerApi: customer, menuApi: FakeMenuApi(), live: LiveUpdates.fromStream(push.stream)),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Table 4'), findsOneWidget);

    push.add({'type': 'bill.updated', 'bill': {'session_id': 1, 'status': 'paid'}});
    await tester.pumpAndSettle();
    expect(find.textContaining('Your bill has been settled'), findsOneWidget);

    await tester.tap(find.text('Start a new order'));
    await tester.pumpAndSettle();
    expect(find.text('Table 4'), findsOneWidget);
    await push.close();
  });
}
