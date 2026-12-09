import 'package:equatable/equatable.dart';

import '../../../core/utils/money.dart';

enum OrderStatus {
  pending('Waiting for confirmation'),
  accepted('Sent to kitchen'),
  rejected('Not accepted'),
  preparing('Being cooked'),
  ready('Ready'),
  served('Served'),
  completed('Completed'),
  cancelled('Cancelled');

  const OrderStatus(this.customerLabel);
  final String customerLabel;

  bool get isClosed => this == rejected || this == cancelled || this == completed;

  static OrderStatus parse(String v) => values.byName(v);

  /// The happy path, used to draw progress steps.
  static const flow = [pending, accepted, preparing, ready, served];
}

class OrderLine extends Equatable {
  const OrderLine({
    required this.id,
    required this.menuItemId,
    required this.name,
    required this.isVegetarian,
    required this.quantity,
    required this.unitPricePaisa,
    required this.lineTotalPaisa,
    this.specialInstructions,
  });

  final int id;
  final int menuItemId;
  final String name;
  final bool isVegetarian;
  final int quantity;
  final int unitPricePaisa;
  final int lineTotalPaisa;
  final String? specialInstructions;

  factory OrderLine.fromJson(Map<String, dynamic> j) => OrderLine(
        id: j['id'] as int,
        menuItemId: j['menu_item_id'] as int,
        name: j['name'] as String,
        isVegetarian: j['is_vegetarian'] as bool,
        quantity: j['quantity'] as int,
        unitPricePaisa: Money.parsePaisa(j['unit_price'] as String),
        lineTotalPaisa: Money.parsePaisa(j['line_total'] as String),
        specialInstructions: j['special_instructions'] as String?,
      );

  @override
  List<Object?> get props => [id, menuItemId, name, isVegetarian, quantity, unitPricePaisa, lineTotalPaisa, specialInstructions];
}

class Order extends Equatable {
  const Order({
    required this.id,
    required this.sessionId,
    required this.tableNumber,
    required this.source,
    required this.status,
    required this.items,
    required this.subtotalPaisa,
    required this.createdAt,
    required this.updatedAt,
    this.specialInstructions,
    this.statusReason,
  });

  final int id;
  final int sessionId;
  final int tableNumber;
  final String source; // customer | waiter
  final OrderStatus status;
  final List<OrderLine> items;
  final int subtotalPaisa;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String? specialInstructions;
  final String? statusReason;

  int get itemCount => items.fold(0, (n, l) => n + l.quantity);

  factory Order.fromJson(Map<String, dynamic> j) => Order(
        id: j['id'] as int,
        sessionId: j['session_id'] as int,
        tableNumber: j['table_number'] as int,
        source: j['source'] as String,
        status: OrderStatus.parse(j['status'] as String),
        items: (j['items'] as List).map((l) => OrderLine.fromJson(l as Map<String, dynamic>)).toList(),
        subtotalPaisa: Money.parsePaisa(j['subtotal'] as String),
        createdAt: DateTime.parse(j['created_at'] as String).toLocal(),
        updatedAt: DateTime.parse(j['updated_at'] as String).toLocal(),
        specialInstructions: j['special_instructions'] as String?,
        statusReason: j['status_reason'] as String?,
      );

  @override
  List<Object?> get props =>
      [id, sessionId, tableNumber, source, status, items, subtotalPaisa, createdAt, updatedAt, specialInstructions, statusReason];
}
