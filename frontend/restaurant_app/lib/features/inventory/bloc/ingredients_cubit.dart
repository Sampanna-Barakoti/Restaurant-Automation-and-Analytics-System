import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/api/api_client.dart';
import '../../../shared/models/load_status.dart';
import '../data/inventory_api.dart';

class IngredientsState extends Equatable {
  const IngredientsState({
    this.status = LoadStatus.loading,
    this.ingredients = const [],
    this.error,
    this.query = '',
    this.lowOnly = false,
  });

  final LoadStatus status;
  final List<Ingredient> ingredients;
  final String? error;
  final String query;
  final bool lowOnly;

  List<Ingredient> get visible {
    final q = query.trim().toLowerCase();
    return ingredients
        .where((i) => (!lowOnly || (i.isLowStock && i.isActive)) && (q.isEmpty || i.name.toLowerCase().contains(q)))
        .toList();
  }

  int get lowCount => ingredients.where((i) => i.isLowStock && i.isActive).length;

  IngredientsState copyWith({LoadStatus? status, List<Ingredient>? ingredients, String? error, String? query, bool? lowOnly}) =>
      IngredientsState(
        status: status ?? this.status,
        ingredients: ingredients ?? this.ingredients,
        error: error,
        query: query ?? this.query,
        lowOnly: lowOnly ?? this.lowOnly,
      );

  @override
  List<Object?> get props => [status, ingredients, error, query, lowOnly];
}

/// Action methods throw [ApiException]; screens report it through `runAction`.
class IngredientsCubit extends Cubit<IngredientsState> {
  IngredientsCubit(this._api) : super(const IngredientsState());

  final InventoryApi _api;
  InventoryApi get api => _api;

  Future<void> load() async {
    try {
      emit(state.copyWith(status: LoadStatus.ready, ingredients: await _api.ingredients(includeInactive: true)));
    } catch (e) {
      emit(state.copyWith(status: LoadStatus.failure, error: ApiException.from(e).message));
    }
  }

  void search(String q) => emit(state.copyWith(query: q));
  void showLowOnly(bool v) => emit(state.copyWith(lowOnly: v));

  Future<void> save({int? id, required Map<String, dynamic> data}) async {
    final saved = await _api.saveIngredient(id: id, data: data);
    final list = [...state.ingredients.where((i) => i.id != saved.id), saved]
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    emit(state.copyWith(ingredients: list));
  }
}
