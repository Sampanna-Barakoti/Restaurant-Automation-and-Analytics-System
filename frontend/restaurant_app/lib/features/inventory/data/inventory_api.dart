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
}
