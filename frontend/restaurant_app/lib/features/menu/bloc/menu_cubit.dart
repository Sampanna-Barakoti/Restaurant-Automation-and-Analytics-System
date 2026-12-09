import 'dart:typed_data';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/api/api_client.dart';
import '../../../shared/models/load_status.dart';
import '../data/menu_api.dart';

enum VegFilter { all, veg, nonVeg }

class MenuState extends Equatable {
  const MenuState({
    this.status = LoadStatus.loading,
    this.categories = const [],
    this.items = const [],
    this.error,
    this.query = '',
    this.categoryId,
    this.veg = VegFilter.all,
  });

  final LoadStatus status;
  final List<MenuCategory> categories;
  final List<MenuItem> items;
  final String? error;
  final String query;
  final int? categoryId;
  final VegFilter veg;

  /// Filtering is local: a restaurant menu is small, and this keeps search instant.
  List<MenuItem> get visibleItems {
    final q = query.trim().toLowerCase();
    return items.where((i) {
      if (categoryId != null && i.categoryId != categoryId) return false;
      if (veg == VegFilter.veg && !i.isVegetarian) return false;
      if (veg == VegFilter.nonVeg && i.isVegetarian) return false;
      return q.isEmpty || i.name.toLowerCase().contains(q) || (i.description ?? '').toLowerCase().contains(q);
    }).toList();
  }

  MenuCategory? category(int id) => categories.where((c) => c.id == id).firstOrNull;

  MenuState copyWith({
    LoadStatus? status,
    List<MenuCategory>? categories,
    List<MenuItem>? items,
    String? error,
    String? query,
    int? Function()? categoryId,
    VegFilter? veg,
  }) =>
      MenuState(
        status: status ?? this.status,
        categories: categories ?? this.categories,
        items: items ?? this.items,
        error: error,
        query: query ?? this.query,
        categoryId: categoryId != null ? categoryId() : this.categoryId,
        veg: veg ?? this.veg,
      );

  @override
  List<Object?> get props => [status, categories, items, error, query, categoryId, veg];
}

/// Used by the admin menu manager (includeInactive) and the kitchen availability list.
/// Action methods throw [ApiException]; screens report it through `runAction`.
class MenuCubit extends Cubit<MenuState> {
  MenuCubit(this._api, {this.includeInactive = false}) : super(const MenuState());

  final MenuApi _api;
  final bool includeInactive;

  Future<void> load() async {
    emit(state.copyWith(status: state.items.isEmpty ? LoadStatus.loading : state.status));
    try {
      final results = await Future.wait([
        _api.categories(includeInactive: includeInactive),
        _api.items(includeInactive: includeInactive),
      ]);
      emit(state.copyWith(
        status: LoadStatus.ready,
        categories: results[0] as List<MenuCategory>,
        items: results[1] as List<MenuItem>,
      ));
    } catch (e) {
      emit(state.copyWith(status: LoadStatus.failure, error: ApiException.from(e).message));
    }
  }

  void search(String q) => emit(state.copyWith(query: q));
  void filterCategory(int? id) => emit(state.copyWith(categoryId: () => id));
  void filterVeg(VegFilter v) => emit(state.copyWith(veg: v));

  void _putItem(MenuItem item) {
    final exists = state.items.any((i) => i.id == item.id);
    emit(state.copyWith(
      items: exists ? [for (final i in state.items) i.id == item.id ? item : i] : [...state.items, item],
    ));
  }

  Future<void> setAvailability(MenuItem item, bool available) async =>
      _putItem(await _api.setAvailability(item.id, available));

  Future<void> saveCategory({int? id, required Map<String, dynamic> data}) async {
    await _api.saveCategory(id: id, data: data);
    await load(); // category order/visibility affects the whole list
  }

  /// Saves fields, then the image if one was picked. If only the image fails, the item is still saved.
  Future<void> saveItem({int? id, required Map<String, dynamic> data, Uint8List? image, String? imageName}) async {
    var item = await _api.saveItem(id: id, data: data);
    _putItem(item);
    if (image != null) {
      item = await _api.uploadImage(item.id, image, imageName ?? 'image.jpg');
      _putItem(item);
    }
  }
}
