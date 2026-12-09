import 'package:equatable/equatable.dart';
import 'package:intl/intl.dart';

import '../../../core/api/api_client.dart';
import '../../../core/utils/money.dart';

enum BillStatus {
  unpaid('Unpaid'),
  partiallyPaid('Partly paid'),
  paid('Paid'),
  refunded('Refunded'),
  voided('Void');

  const BillStatus(this.label);
  final String label;

  static BillStatus parse(String v) => switch (v) {
        'partially_paid' => partiallyPaid,
        'void' => voided,
        _ => values.byName(v),
      };
}

enum PaymentMethod {
  cash('Cash'),
  card('Card'),
  wallet('Wallet (eSewa/Khalti)');

  const PaymentMethod(this.label);
  final String label;
}

class BillLine extends Equatable {
  const BillLine(this.name, this.quantity, this.unitPaisa, this.totalPaisa);
  final String name;
  final int quantity, unitPaisa, totalPaisa;

  @override
  List<Object?> get props => [name, quantity, unitPaisa, totalPaisa];
}

class BillPayment extends Equatable {
  const BillPayment({
    required this.isRefund,
    required this.method,
    required this.amountPaisa,
    required this.by,
    required this.at,
    this.reference,
  });
  final bool isRefund;
  final PaymentMethod method;
  final int amountPaisa;
  final String by;
  final DateTime at;
  final String? reference;

  @override
  List<Object?> get props => [isRefund, method, amountPaisa, by, at, reference];
}

class Bill extends Equatable {
  const Bill({
    required this.id,
    required this.sessionId,
    required this.tableNumber,
    required this.status,
    required this.lines,
    required this.subtotal,
    required this.discount,
    required this.serviceRate,
    required this.serviceCharge,
    required this.vatRate,
    required this.tax,
    required this.total,
    required this.paid,
    required this.due,
    required this.payments,
    required this.generatedAt,
    this.discountReason,
  });

  final int id, sessionId, tableNumber;
  final BillStatus status;
  final List<BillLine> lines;
  final int subtotal, discount, serviceCharge, tax, total, paid, due; // paisa
  final String serviceRate, vatRate; // "10.00"
  final String? discountReason;
  final List<BillPayment> payments;
  final DateTime generatedAt;

  bool get open => status == BillStatus.unpaid || status == BillStatus.partiallyPaid;

  static String _rate(String r) => NumberFormat('0.##').format(double.parse(r));
  String get serviceLabel => 'Service charge (${_rate(serviceRate)}%)';
  String get vatLabel => 'VAT (${_rate(vatRate)}%)';

  factory Bill.fromJson(Map<String, dynamic> j) {
    int m(String k) => Money.parsePaisa(j[k] as String);
    return Bill(
      id: j['id'] as int,
      sessionId: j['session_id'] as int,
      tableNumber: j['table_number'] as int,
      status: BillStatus.parse(j['status'] as String),
      lines: [
        for (final l in (j['lines'] as List).cast<Map<String, dynamic>>())
          BillLine(l['name'] as String, l['quantity'] as int, Money.parsePaisa(l['unit_price'] as String),
              Money.parsePaisa(l['line_total'] as String)),
      ],
      subtotal: m('subtotal'),
      discount: m('discount_amount'),
      discountReason: j['discount_reason'] as String?,
      serviceRate: j['service_charge_rate'] as String,
      serviceCharge: m('service_charge'),
      vatRate: j['vat_rate'] as String,
      tax: m('tax_amount'),
      total: m('total'),
      paid: m('paid'),
      due: m('due'),
      payments: [
        for (final p in (j['payments'] as List).cast<Map<String, dynamic>>())
          BillPayment(
            isRefund: p['kind'] == 'refund',
            method: PaymentMethod.values.byName(p['method'] as String),
            amountPaisa: Money.parsePaisa(p['amount'] as String),
            reference: p['reference'] as String?,
            by: p['received_by_name'] as String,
            at: DateTime.parse(p['created_at'] as String).toLocal(),
          ),
      ],
      generatedAt: DateTime.parse(j['generated_at'] as String).toLocal(),
    );
  }

  @override
  List<Object?> get props => [id, status, subtotal, discount, total, paid, due, payments, lines];
}

class RestaurantSettings extends Equatable {
  const RestaurantSettings({required this.name, required this.currency, required this.vatRate, required this.serviceRate});
  final String name, currency, vatRate, serviceRate;

  factory RestaurantSettings.fromJson(Map<String, dynamic> j) => RestaurantSettings(
        name: j['name'] as String,
        currency: j['currency'] as String,
        vatRate: j['vat_rate'] as String,
        serviceRate: j['service_charge_rate'] as String,
      );

  @override
  List<Object?> get props => [name, currency, vatRate, serviceRate];
}

class BillingApi {
  BillingApi(this._api);
  final ApiClient _api;

  Future<T> _call<T>(Future<T> Function() f) async {
    try {
      return await f();
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<Bill> _post(String path, [Object? data]) => _call(() async {
        final res = await _api.dio.post<Map<String, dynamic>>(path, data: data);
        return Bill.fromJson(res.data!);
      });

  /// Creates the visit's bill, or refreshes it while nothing has been paid.
  Future<Bill> generate(int sessionId) => _post('/sessions/$sessionId/bill');

  Future<Bill> get(int billId) => _call(() async {
        final res = await _api.dio.get<Map<String, dynamic>>('/bills/$billId');
        return Bill.fromJson(res.data!);
      });

  Future<List<Bill>> list({required DateTime from, required DateTime to}) => _call(() async {
        final f = DateFormat('yyyy-MM-dd');
        final res = await _api.dio.get<List<dynamic>>('/bills', queryParameters: {'from': f.format(from), 'to': f.format(to)});
        return res.data!.map((j) => Bill.fromJson(j as Map<String, dynamic>)).toList();
      });

  Future<Bill> discount(int billId, {int? amountPaisa, String? percent, required String reason}) =>
      _post('/bills/$billId/discount', {
        if (amountPaisa != null) 'amount': Money.toApi(amountPaisa),
        'percent': ?percent,
        'reason': reason,
      });

  Future<Bill> pay(int billId, PaymentMethod method, int amountPaisa, {String? reference}) =>
      _post('/bills/$billId/payments', {'method': method.name, 'amount': Money.toApi(amountPaisa), 'reference': reference});

  Future<Bill> refund(int billId, PaymentMethod method, int amountPaisa, String reason) =>
      _post('/bills/$billId/refund', {'method': method.name, 'amount': Money.toApi(amountPaisa), 'reason': reason});

  Future<RestaurantSettings> settings() => _call(() async {
        final res = await _api.dio.get<Map<String, dynamic>>('/settings');
        return RestaurantSettings.fromJson(res.data!);
      });

  Future<RestaurantSettings> updateSettings(Map<String, dynamic> changes) => _call(() async {
        final res = await _api.dio.patch<Map<String, dynamic>>('/settings', data: changes);
        return RestaurantSettings.fromJson(res.data!);
      });
}
