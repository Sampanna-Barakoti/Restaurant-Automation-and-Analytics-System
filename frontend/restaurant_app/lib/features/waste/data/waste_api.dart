import 'package:equatable/equatable.dart';
import 'package:intl/intl.dart';

import '../../../core/api/api_client.dart';
import '../../../core/utils/money.dart';

enum WasteReason {
  expired('Expired'),
  spoiled('Spoiled'),
  overcooked('Overcooked'),
  dropped('Dropped'),
  customerReturn('Returned by customer'),
  cancelledAfterPrep('Cancelled after cooking'),
  other('Other');

  const WasteReason(this.label);
  final String label;

  String get api => this == customerReturn
      ? 'customer_return'
      : this == cancelledAfterPrep
          ? 'cancelled_after_prep'
          : name;

  static WasteReason parse(String v) => values.firstWhere((r) => r.api == v);

  /// What staff may choose (cancelled-after-cooking is recorded by the system).
  static const forIngredient = [expired, spoiled, dropped, other];
  static const forFood = [overcooked, dropped, customerReturn, spoiled, other];
}

class WasteEntry extends Equatable {
  const WasteEntry({
    required this.id,
    required this.isFood,
    required this.itemName,
    required this.quantity,
    required this.unit,
    required this.reason,
    required this.costPaisa,
    required this.at,
    this.note,
    this.by,
  });
  final int id;
  final bool isFood;
  final String itemName, quantity, unit;
  final WasteReason reason;
  final int costPaisa;
  final DateTime at;
  final String? note, by;

  factory WasteEntry.fromJson(Map<String, dynamic> j) => WasteEntry(
        id: j['id'] as int,
        isFood: j['waste_type'] == 'food',
        itemName: j['item_name'] as String,
        quantity: j['quantity'] as String,
        unit: j['unit'] as String,
        reason: WasteReason.parse(j['reason'] as String),
        costPaisa: Money.parsePaisa(j['cost'] as String),
        at: DateTime.parse(j['recorded_at'] as String).toLocal(),
        note: j['note'] as String?,
        by: j['recorded_by_name'] as String?,
      );

  @override
  List<Object?> get props => [id];
}

class WasteSummary extends Equatable {
  const WasteSummary({
    required this.totalPaisa,
    required this.records,
    required this.foodPaisa,
    required this.ingredientPaisa,
    required this.byReason,
    required this.topItems,
  });
  final int totalPaisa, records, foodPaisa, ingredientPaisa;
  final List<({WasteReason reason, int records, int costPaisa})> byReason;
  final List<({String name, bool isFood, int records, int costPaisa})> topItems;

  factory WasteSummary.fromJson(Map<String, dynamic> j) => WasteSummary(
        totalPaisa: Money.parsePaisa(j['total_cost'] as String),
        records: j['records'] as int,
        foodPaisa: Money.parsePaisa(j['food_cost'] as String),
        ingredientPaisa: Money.parsePaisa(j['ingredient_cost'] as String),
        byReason: [
          for (final r in (j['by_reason'] as List).cast<Map<String, dynamic>>())
            (reason: WasteReason.parse(r['reason'] as String), records: r['records'] as int,
                costPaisa: Money.parsePaisa(r['cost'] as String)),
        ],
        topItems: [
          for (final r in (j['top_items'] as List).cast<Map<String, dynamic>>())
            (name: r['item_name'] as String, isFood: r['waste_type'] == 'food', records: r['records'] as int,
                costPaisa: Money.parsePaisa(r['cost'] as String)),
        ],
      );

  @override
  List<Object?> get props => [totalPaisa, records];
}

class WasteApi {
  WasteApi(this._api);
  final ApiClient _api;
  static final _day = DateFormat('yyyy-MM-dd');

  Future<T> _call<T>(Future<T> Function() f) async {
    try {
      return await f();
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<WasteEntry> recordIngredient(int ingredientId, String quantity, String unitCode, WasteReason reason,
          {int? batchId, String? note}) =>
      _record({
        'waste_type': 'ingredient',
        'ingredient_id': ingredientId,
        'batch_id': batchId,
        'quantity': quantity,
        'unit_code': unitCode,
        'reason': reason.api,
        'note': note,
      });

  Future<WasteEntry> recordFood(int menuItemId, int portions, WasteReason reason, {String? note}) => _record({
        'waste_type': 'food',
        'menu_item_id': menuItemId,
        'quantity': '$portions',
        'reason': reason.api,
        'note': note,
      });

  Future<WasteEntry> _record(Map<String, dynamic> body) => _call(() async {
        final res = await _api.dio.post<Map<String, dynamic>>('/waste', data: body);
        return WasteEntry.fromJson(res.data!);
      });

  Future<List<WasteEntry>> list({required DateTime from, required DateTime to}) => _call(() async {
        final res = await _api.dio
            .get<List<dynamic>>('/waste', queryParameters: {'from': _day.format(from), 'to': _day.format(to)});
        return res.data!.map((j) => WasteEntry.fromJson(j as Map<String, dynamic>)).toList();
      });

  Future<WasteSummary> summary({required DateTime from, required DateTime to}) => _call(() async {
        final res = await _api.dio.get<Map<String, dynamic>>('/waste/summary',
            queryParameters: {'from': _day.format(from), 'to': _day.format(to)});
        return WasteSummary.fromJson(res.data!);
      });
}
