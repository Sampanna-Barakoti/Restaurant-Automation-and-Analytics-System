import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:equatable/equatable.dart';

import '../../../core/api/api_client.dart';
import '../../../core/constants/api_config.dart';
import '../../../core/utils/money.dart';

class MenuCategory extends Equatable {
  const MenuCategory({
    required this.id,
    required this.name,
    this.description,
    this.displayOrder = 0,
    this.isActive = true,
  });

  final int id;
  final String name;
  final String? description;
  final int displayOrder;
  final bool isActive;

  factory MenuCategory.fromJson(Map<String, dynamic> j) => MenuCategory(
        id: j['id'] as int,
        name: j['name'] as String,
        description: j['description'] as String?,
        displayOrder: j['display_order'] as int,
        isActive: j['is_active'] as bool,
      );

  @override
  List<Object?> get props => [id, name, description, displayOrder, isActive];
}

class MenuItem extends Equatable {
  const MenuItem({
    required this.id,
    required this.categoryId,
    required this.name,
    required this.pricePaisa,
    required this.isVegetarian,
    this.description,
    this.isAvailable = true,
    this.isActive = true,
    this.imageUrl,
    this.prepTimeMinutes,
  });

  final int id;
  final int categoryId;
  final String name;
  final String? description;
  final int pricePaisa;
  final bool isVegetarian;
  final bool isAvailable;
  final bool isActive;
  final String? imageUrl; // path on the API host
  final int? prepTimeMinutes;

  String? get fullImageUrl => imageUrl == null ? null : '${ApiConfig.baseUrl}$imageUrl';

  factory MenuItem.fromJson(Map<String, dynamic> j) => MenuItem(
        id: j['id'] as int,
        categoryId: j['category_id'] as int,
        name: j['name'] as String,
        description: j['description'] as String?,
        pricePaisa: Money.parsePaisa(j['price'] as String),
        isVegetarian: j['is_vegetarian'] as bool,
        isAvailable: j['is_available'] as bool,
        isActive: j['is_active'] as bool,
        imageUrl: j['image_url'] as String?,
        prepTimeMinutes: j['prep_time_minutes'] as int?,
      );

  @override
  List<Object?> get props =>
      [id, categoryId, name, description, pricePaisa, isVegetarian, isAvailable, isActive, imageUrl, prepTimeMinutes];
}

class MenuApi {
  MenuApi(this._api);
  final ApiClient _api;

  Future<T> _call<T>(Future<T> Function() f) async {
    try {
      return await f();
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<List<MenuCategory>> categories({bool includeInactive = false}) => _call(() async {
        final res = await _api.dio.get<List<dynamic>>('/menu/categories',
            queryParameters: {if (includeInactive) 'include_inactive': true});
        return res.data!.map((j) => MenuCategory.fromJson(j as Map<String, dynamic>)).toList();
      });

  Future<List<MenuItem>> items({bool includeInactive = false}) => _call(() async {
        final res = await _api.dio.get<List<dynamic>>('/menu/items',
            queryParameters: {if (includeInactive) 'include_inactive': true});
        return res.data!.map((j) => MenuItem.fromJson(j as Map<String, dynamic>)).toList();
      });

  Future<MenuCategory> saveCategory({int? id, required Map<String, dynamic> data}) => _call(() async {
        final res = id == null
            ? await _api.dio.post<Map<String, dynamic>>('/menu/categories', data: data)
            : await _api.dio.patch<Map<String, dynamic>>('/menu/categories/$id', data: data);
        return MenuCategory.fromJson(res.data!);
      });

  Future<MenuItem> saveItem({int? id, required Map<String, dynamic> data}) => _call(() async {
        final res = id == null
            ? await _api.dio.post<Map<String, dynamic>>('/menu/items', data: data)
            : await _api.dio.patch<Map<String, dynamic>>('/menu/items/$id', data: data);
        return MenuItem.fromJson(res.data!);
      });

  Future<MenuItem> setAvailability(int id, bool available) => _call(() async {
        final res = await _api.dio
            .patch<Map<String, dynamic>>('/menu/items/$id/availability', data: {'is_available': available});
        return MenuItem.fromJson(res.data!);
      });

  Future<MenuItem> uploadImage(int id, Uint8List bytes, String filename) => _call(() async {
        final form = FormData.fromMap({'file': MultipartFile.fromBytes(bytes, filename: filename)});
        final res = await _api.dio.post<Map<String, dynamic>>('/menu/items/$id/image', data: form);
        return MenuItem.fromJson(res.data!);
      });
}
