import 'package:equatable/equatable.dart';

import '../../../core/api/api_client.dart';
import '../../../core/utils/money.dart';

class Unit extends Equatable {
  const Unit({required this.code, required this.name, required this.dimension, required this.factorToBase});

  final String code;
  final String name;
  final String dimension; // mass | volume | count
  final double factorToBase; // conversion factor only; never used for money

  factory Unit.fromJson(Map<String, dynamic> j) => Unit(
        code: j['code'] as String,
        name: j['name'] as String,
        dimension: j['dimension'] as String,
        factorToBase: double.parse(j['factor_to_base'] as String),
      );

  @override
  List<Object?> get props => [code, name, dimension, factorToBase];
}

class Ingredient extends Equatable {
  const Ingredient({
    required this.id,
    required this.name,
    required this.baseUnit,
    required this.currentStock,
    required this.minStockLevel,
    this.isActive = true,
    this.isLowStock = false,
    this.latestUnitCost,
  });

  final int id;
  final String name;
  final String baseUnit;
  final String currentStock; // decimal string in base unit
  final String minStockLevel;
  final bool isActive;
  final bool isLowStock;
  final String? latestUnitCost; // Rs. per base unit; null until first purchase

  factory Ingredient.fromJson(Map<String, dynamic> j) => Ingredient(
        id: j['id'] as int,
        name: j['name'] as String,
        baseUnit: j['base_unit'] as String,
        currentStock: j['current_stock'] as String,
        minStockLevel: j['min_stock_level'] as String,
        isActive: j['is_active'] as bool,
        isLowStock: j['is_low_stock'] as bool,
        latestUnitCost: j['latest_unit_cost'] as String?,
      );

  @override
  List<Object?> get props => [id, name, baseUnit, currentStock, minStockLevel, isActive, isLowStock, latestUnitCost];
}

class RecipeLine extends Equatable {
  const RecipeLine({
    required this.ingredientId,
    required this.ingredientName,
    required this.quantity,
    required this.unitCode,
    required this.baseQuantity,
    required this.baseUnit,
    this.estimatedCostPaisa,
  });

  final int ingredientId;
  final String ingredientName;
  final String quantity;
  final String unitCode;
  final String baseQuantity;
  final String baseUnit;
  final int? estimatedCostPaisa;

  factory RecipeLine.fromJson(Map<String, dynamic> j) => RecipeLine(
        ingredientId: j['ingredient_id'] as int,
        ingredientName: j['ingredient_name'] as String,
        quantity: j['quantity'] as String,
        unitCode: j['unit_code'] as String,
        baseQuantity: j['base_quantity'] as String,
        baseUnit: j['base_unit'] as String,
        estimatedCostPaisa: _paisa(j['estimated_cost']),
      );

  @override
  List<Object?> get props =>
      [ingredientId, ingredientName, quantity, unitCode, baseQuantity, baseUnit, estimatedCostPaisa];
}

class Recipe extends Equatable {
  const Recipe({
    required this.menuItemId,
    required this.menuItemName,
    required this.pricePaisa,
    required this.lines,
    this.estimatedCostPaisa,
    this.estimatedProfitPaisa,
    this.estimatedMarginPercent,
  });

  final int menuItemId;
  final String menuItemName;
  final int pricePaisa;
  final List<RecipeLine> lines;
  final int? estimatedCostPaisa;
  final int? estimatedProfitPaisa;
  final String? estimatedMarginPercent;

  factory Recipe.fromJson(Map<String, dynamic> j) => Recipe(
        menuItemId: j['menu_item_id'] as int,
        menuItemName: j['menu_item_name'] as String,
        pricePaisa: Money.parsePaisa(j['price'] as String),
        lines: (j['lines'] as List).map((l) => RecipeLine.fromJson(l as Map<String, dynamic>)).toList(),
        estimatedCostPaisa: _paisa(j['estimated_cost']),
        estimatedProfitPaisa: _paisa(j['estimated_gross_profit']),
        estimatedMarginPercent: j['estimated_margin_percent'] as String?,
      );

  @override
  List<Object?> get props =>
      [menuItemId, menuItemName, pricePaisa, lines, estimatedCostPaisa, estimatedProfitPaisa, estimatedMarginPercent];
}

/// Gross profit can be negative (cost above price), so parse the sign separately.
int? _paisa(Object? v) {
  if (v == null) return null;
  final s = v as String;
  return s.startsWith('-') ? -Money.parsePaisa(s.substring(1)) : Money.parsePaisa(s);
}

class StockBatch extends Equatable {
  const StockBatch({
    required this.id,
    required this.ingredientId,
    required this.ingredientName,
    required this.baseUnit,
    required this.receivedQty,
    required this.remainingQty,
    required this.unitCost,
    required this.receivedAt,
    this.expiryDate,
  });

  final int id, ingredientId;
  final String ingredientName, baseUnit, receivedQty, remainingQty, unitCost;
  final DateTime receivedAt;
  final DateTime? expiryDate; // date only

  /// Negative once expired; null when the batch has no expiry date.
  int? daysLeft(DateTime today) => expiryDate?.difference(DateTime(today.year, today.month, today.day)).inDays;

  factory StockBatch.fromJson(Map<String, dynamic> j) => StockBatch(
        id: j['id'] as int,
        ingredientId: j['ingredient_id'] as int,
        ingredientName: j['ingredient_name'] as String,
        baseUnit: j['base_unit'] as String,
        receivedQty: j['received_qty'] as String,
        remainingQty: j['remaining_qty'] as String,
        unitCost: j['unit_cost'] as String,
        receivedAt: DateTime.parse(j['received_at'] as String).toLocal(),
        expiryDate: j['expiry_date'] == null ? null : DateTime.parse(j['expiry_date'] as String),
      );

  @override
  List<Object?> get props => [id, remainingQty];
}

class StockMovement extends Equatable {
  const StockMovement({
    required this.id,
    required this.type,
    required this.quantity,
    required this.baseUnit,
    required this.unitCost,
    required this.at,
    this.note,
    this.by,
  });

  final int id;
  final String type; // purchase | consumption | waste | adjustment | reversal
  final String quantity; // signed, base unit
  final String baseUnit, unitCost;
  final DateTime at;
  final String? note, by;

  factory StockMovement.fromJson(Map<String, dynamic> j) => StockMovement(
        id: j['id'] as int,
        type: j['movement_type'] as String,
        quantity: j['quantity'] as String,
        baseUnit: j['base_unit'] as String,
        unitCost: j['unit_cost'] as String,
        at: DateTime.parse(j['created_at'] as String).toLocal(),
        note: j['note'] as String?,
        by: j['created_by_name'] as String?,
      );

  @override
  List<Object?> get props => [id];
}

class StockAlerts extends Equatable {
  const StockAlerts({required this.lowStock, required this.expiring});
  final List<({int id, String name, String stock, String unit})> lowStock;
  final List<StockBatch> expiring;

  bool get isEmpty => lowStock.isEmpty && expiring.isEmpty;

  factory StockAlerts.fromJson(Map<String, dynamic> j) => StockAlerts(
        lowStock: [
          for (final i in (j['low_stock'] as List).cast<Map<String, dynamic>>())
            (id: i['id'] as int, name: i['name'] as String, stock: i['current_stock'] as String,
                unit: i['base_unit'] as String),
        ],
        expiring: [for (final b in j['expiring'] as List) StockBatch.fromJson(b as Map<String, dynamic>)],
      );

  @override
  List<Object?> get props => [lowStock, expiring];
}

class InventoryApi {
  InventoryApi(this._api);
  final ApiClient _api;

  Future<T> _call<T>(Future<T> Function() f) async {
    try {
      return await f();
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<List<Unit>> units() => _call(() async {
        final res = await _api.dio.get<List<dynamic>>('/units');
        return res.data!.map((j) => Unit.fromJson(j as Map<String, dynamic>)).toList();
      });

  Future<List<Ingredient>> ingredients({bool includeInactive = false}) => _call(() async {
        final res = await _api.dio.get<List<dynamic>>('/inventory/ingredients',
            queryParameters: {if (includeInactive) 'include_inactive': true});
        return res.data!.map((j) => Ingredient.fromJson(j as Map<String, dynamic>)).toList();
      });

  Future<Ingredient> saveIngredient({int? id, required Map<String, dynamic> data}) => _call(() async {
        final res = id == null
            ? await _api.dio.post<Map<String, dynamic>>('/inventory/ingredients', data: data)
            : await _api.dio.patch<Map<String, dynamic>>('/inventory/ingredients/$id', data: data);
        return Ingredient.fromJson(res.data!);
      });

  Future<Recipe> recipe(int menuItemId) => _call(() async {
        final res = await _api.dio.get<Map<String, dynamic>>('/menu/items/$menuItemId/recipe');
        return Recipe.fromJson(res.data!);
      });

  /// lines: [{ingredient_id, quantity, unit_code}]; replaces the whole recipe.
  Future<Recipe> saveRecipe(int menuItemId, List<Map<String, dynamic>> lines) => _call(() async {
        final res = await _api.dio
            .put<Map<String, dynamic>>('/menu/items/$menuItemId/recipe', data: {'lines': lines});
        return Recipe.fromJson(res.data!);
      });
  Future<List<StockBatch>> batches(int ingredientId) => _call(() async {
        final res = await _api.dio.get<List<dynamic>>('/inventory/batches', queryParameters: {'ingredient_id': ingredientId});
        return res.data!.map((j) => StockBatch.fromJson(j as Map<String, dynamic>)).toList();
      });

  Future<List<StockMovement>> movements(int ingredientId) => _call(() async {
        final res =
            await _api.dio.get<List<dynamic>>('/inventory/movements', queryParameters: {'ingredient_id': ingredientId});
        return res.data!.map((j) => StockMovement.fromJson(j as Map<String, dynamic>)).toList();
      });

  /// Stock count correction. [quantity] is signed: "+0.5" found, "-200" missing.
  Future<void> adjust(int ingredientId, String quantity, String unitCode, String reason, {String? note}) =>
      _call(() => _api.dio.post<dynamic>('/inventory/adjustments', data: {
            'ingredient_id': ingredientId,
            'quantity': quantity,
            'unit_code': unitCode,
            'reason': reason,
            'note': note,
          }));

  Future<StockAlerts> alerts() => _call(() async {
        final res = await _api.dio.get<Map<String, dynamic>>('/inventory/alerts');
        return StockAlerts.fromJson(res.data!);
      });
}
