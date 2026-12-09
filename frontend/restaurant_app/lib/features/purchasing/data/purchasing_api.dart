import 'package:equatable/equatable.dart';

import '../../../core/api/api_client.dart';
import '../../../core/utils/money.dart';

class Supplier extends Equatable {
  const Supplier({required this.id, required this.name, this.contactPerson, this.phone, this.email, this.address,
      this.isActive = true});
  final int id;
  final String name;
  final String? contactPerson, phone, email, address;
  final bool isActive;

  factory Supplier.fromJson(Map<String, dynamic> j) => Supplier(
        id: j['id'] as int,
        name: j['name'] as String,
        contactPerson: j['contact_person'] as String?,
        phone: j['phone'] as String?,
        email: j['email'] as String?,
        address: j['address'] as String?,
        isActive: j['is_active'] as bool,
      );

  @override
  List<Object?> get props => [id, name, contactPerson, phone, email, address, isActive];
}

enum PurchaseStatus {
  draft('Draft'),
  ordered('Ordered'),
  received('Received'),
  cancelled('Cancelled');

  const PurchaseStatus(this.label);
  final String label;
  bool get open => this == draft || this == ordered;
}

class PurchaseLine extends Equatable {
  const PurchaseLine({
    required this.ingredientId,
    required this.ingredientName,
    required this.quantity,
    required this.unitCode,
    required this.unitCost,
    required this.lineTotalPaisa,
    this.expiryDate,
  });
  final int ingredientId;
  final String ingredientName, quantity, unitCode, unitCost;
  final int lineTotalPaisa;
  final DateTime? expiryDate;

  factory PurchaseLine.fromJson(Map<String, dynamic> j) => PurchaseLine(
        ingredientId: j['ingredient_id'] as int,
        ingredientName: j['ingredient_name'] as String,
        quantity: j['quantity'] as String,
        unitCode: j['unit_code'] as String,
        unitCost: j['unit_cost'] as String,
        lineTotalPaisa: Money.parsePaisa(j['line_total'] as String),
        expiryDate: j['expiry_date'] == null ? null : DateTime.parse(j['expiry_date'] as String),
      );

  @override
  List<Object?> get props => [ingredientId, quantity, unitCode, unitCost, expiryDate];
}

class Purchase extends Equatable {
  const Purchase({
    required this.id,
    required this.supplierName,
    required this.status,
    required this.orderDate,
    required this.items,
    required this.totalPaisa,
    this.receivedAt,
    this.notes,
  });
  final int id;
  final String supplierName;
  final PurchaseStatus status;
  final DateTime orderDate;
  final DateTime? receivedAt;
  final String? notes;
  final List<PurchaseLine> items;
  final int totalPaisa;

  factory Purchase.fromJson(Map<String, dynamic> j) => Purchase(
        id: j['id'] as int,
        supplierName: j['supplier_name'] as String,
        status: PurchaseStatus.values.byName(j['status'] as String),
        orderDate: DateTime.parse(j['order_date'] as String),
        receivedAt: j['received_at'] == null ? null : DateTime.parse(j['received_at'] as String).toLocal(),
        notes: j['notes'] as String?,
        items: [for (final i in j['items'] as List) PurchaseLine.fromJson(i as Map<String, dynamic>)],
        totalPaisa: Money.parsePaisa(j['total'] as String),
      );

  @override
  List<Object?> get props => [id, status, items, totalPaisa, receivedAt];
}

class PurchasingApi {
  PurchasingApi(this._api);
  final ApiClient _api;

  Future<T> _call<T>(Future<T> Function() f) async {
    try {
      return await f();
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<List<Supplier>> suppliers({bool includeInactive = false}) => _call(() async {
        final res = await _api.dio
            .get<List<dynamic>>('/suppliers', queryParameters: {if (includeInactive) 'include_inactive': true});
        return res.data!.map((j) => Supplier.fromJson(j as Map<String, dynamic>)).toList();
      });

  Future<Supplier> saveSupplier({int? id, required Map<String, dynamic> data}) => _call(() async {
        final res = id == null
            ? await _api.dio.post<Map<String, dynamic>>('/suppliers', data: data)
            : await _api.dio.patch<Map<String, dynamic>>('/suppliers/$id', data: data);
        return Supplier.fromJson(res.data!);
      });

  Future<List<Purchase>> purchases() => _call(() async {
        final res = await _api.dio.get<List<dynamic>>('/purchase-orders');
        return res.data!.map((j) => Purchase.fromJson(j as Map<String, dynamic>)).toList();
      });

  /// lines: [{ingredient_id, quantity, unit_code, unit_cost, expiry_date?}]
  Future<Purchase> create(int supplierId, List<Map<String, dynamic>> lines, {String? notes}) => _call(() async {
        final res = await _api.dio.post<Map<String, dynamic>>('/purchase-orders',
            data: {'supplier_id': supplierId, 'items': lines, 'notes': notes});
        return Purchase.fromJson(res.data!);
      });

  Future<Purchase> setStatus(int id, PurchaseStatus status) => _call(() async {
        final res = await _api.dio.patch<Map<String, dynamic>>('/purchase-orders/$id', data: {'status': status.name});
        return Purchase.fromJson(res.data!);
      });

  /// Books every line into stock as a batch.
  Future<Purchase> receive(int id) => _call(() async {
        final res = await _api.dio.post<Map<String, dynamic>>('/purchase-orders/$id/receive');
        return Purchase.fromJson(res.data!);
      });
}
