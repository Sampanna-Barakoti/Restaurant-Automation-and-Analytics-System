import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/api/api_client.dart';
import '../../../core/utils/quantity.dart';
import '../../../shared/models/load_status.dart';
import '../data/inventory_api.dart';

class DraftLine extends Equatable {
  DraftLine({this.ingredientId, this.quantity = '', this.unitCode, int? id}) : id = id ?? _nextId++;

  static int _nextId = 0;

  /// Stable identity for the row widget, so removing a line never shifts another line's typed text.
  final int id;
  final int? ingredientId;
  final String quantity;
  final String? unitCode;

  DraftLine copyWith({int? Function()? ingredientId, String? quantity, String? Function()? unitCode}) => DraftLine(
        id: id,
        ingredientId: ingredientId != null ? ingredientId() : this.ingredientId,
        quantity: quantity ?? this.quantity,
        unitCode: unitCode != null ? unitCode() : this.unitCode,
      );

  @override
  List<Object?> get props => [id, ingredientId, quantity, unitCode];
}

class RecipeState extends Equatable {
  const RecipeState({
    this.status = LoadStatus.loading,
    this.recipe,
    this.ingredients = const [],
    this.units = const [],
    this.lines = const [],
    this.error,
  });

  final LoadStatus status;
  final Recipe? recipe;
  final List<Ingredient> ingredients; // active only
  final List<Unit> units;
  final List<DraftLine> lines;
  final String? error;

  Ingredient? ingredient(int? id) => ingredients.where((i) => i.id == id).firstOrNull;
  Unit? unit(String? code) => units.where((u) => u.code == code).firstOrNull;

  /// Units valid for an ingredient: same dimension as its base unit (g -> g/kg, pcs -> pcs/dozen).
  List<Unit> unitsFor(int? ingredientId) {
    final base = unit(ingredient(ingredientId)?.baseUnit);
    return base == null ? const [] : units.where((u) => u.dimension == base.dimension).toList();
  }

  /// Live estimate for display while editing (the server recalculates on save).
  /// Null when the line is incomplete or the ingredient has no purchase price yet.
  double? lineCost(DraftLine line) {
    final ing = ingredient(line.ingredientId);
    final u = unit(line.unitCode), base = unit(ing?.baseUnit);
    if (ing?.latestUnitCost == null || u == null || base == null || !isValidQty(line.quantity)) return null;
    return double.parse(line.quantity) * u.factorToBase / base.factorToBase * double.parse(ing!.latestUnitCost!);
  }

  double? get totalCost {
    if (lines.isEmpty) return null;
    var total = 0.0;
    for (final l in lines) {
      final c = lineCost(l);
      if (c == null) return null;
      total += c;
    }
    return total;
  }

  RecipeState copyWith({
    LoadStatus? status,
    Recipe? recipe,
    List<Ingredient>? ingredients,
    List<Unit>? units,
    List<DraftLine>? lines,
    String? error,
  }) =>
      RecipeState(
        status: status ?? this.status,
        recipe: recipe ?? this.recipe,
        ingredients: ingredients ?? this.ingredients,
        units: units ?? this.units,
        lines: lines ?? this.lines,
        error: error,
      );

  @override
  List<Object?> get props => [status, recipe, ingredients, units, lines, error];
}

class RecipeCubit extends Cubit<RecipeState> {
  RecipeCubit(this._api, this.menuItemId) : super(const RecipeState());

  final InventoryApi _api;
  final int menuItemId;

  static List<DraftLine> _draft(Recipe r) => [
        for (final l in r.lines) DraftLine(ingredientId: l.ingredientId, quantity: formatQty(l.quantity), unitCode: l.unitCode)
      ];

  Future<void> load() async {
    emit(const RecipeState());
    try {
      final results = await Future.wait([_api.recipe(menuItemId), _api.ingredients(), _api.units()]);
      final recipe = results[0] as Recipe;
      emit(RecipeState(
        status: LoadStatus.ready,
        recipe: recipe,
        ingredients: results[1] as List<Ingredient>,
        units: results[2] as List<Unit>,
        lines: _draft(recipe),
      ));
    } catch (e) {
      emit(state.copyWith(status: LoadStatus.failure, error: ApiException.from(e).message));
    }
  }

  void addLine() => emit(state.copyWith(lines: [...state.lines, DraftLine()]));

  void removeLine(int index) => emit(state.copyWith(lines: [...state.lines]..removeAt(index)));

  void setIngredient(int index, int ingredientId) {
    // Default the unit to the ingredient's base unit; a unit of another dimension would be invalid.
    final base = state.ingredient(ingredientId)?.baseUnit;
    _setLine(index, state.lines[index].copyWith(ingredientId: () => ingredientId, unitCode: () => base));
  }

  void setQuantity(int index, String quantity) => _setLine(index, state.lines[index].copyWith(quantity: quantity));

  void setUnit(int index, String unitCode) => _setLine(index, state.lines[index].copyWith(unitCode: () => unitCode));

  void _setLine(int index, DraftLine line) => emit(state.copyWith(lines: [...state.lines]..[index] = line));

  /// Throws [ApiException]. Callers validate the form first.
  Future<void> save() async {
    final recipe = await _api.saveRecipe(menuItemId, [
      for (final l in state.lines)
        {'ingredient_id': l.ingredientId, 'quantity': l.quantity.trim(), 'unit_code': l.unitCode},
    ]);
    emit(state.copyWith(recipe: recipe, lines: _draft(recipe)));
  }
}
