import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:equatable/equatable.dart';

import '../../../core/api/api_client.dart';
import '../../../core/constants/api_config.dart';

/// A promotion shown to customers. Information only: it never changes a price or a bill.
class Offer extends Equatable {
  const Offer({
    required this.id,
    required this.title,
    this.description,
    this.badge,
    this.imageUrl,
    this.startsOn,
    this.endsOn,
    this.displayOrder = 0,
    this.isActive = true,
  });

  final int id;
  final String title;
  final String? description;
  final String? badge;
  final String? imageUrl; // path on the API host
  final String? startsOn; // yyyy-MM-dd
  final String? endsOn;
  final int displayOrder;
  final bool isActive;

  String? get fullImageUrl => imageUrl == null ? null : '${ApiConfig.baseUrl}$imageUrl';

  /// "Until 31 Dec" style text from the end date, or null when the offer has no end.
  String? get validity => endsOn == null ? null : 'Until $endsOn';

  factory Offer.fromJson(Map<String, dynamic> j) => Offer(
        id: j['id'] as int,
        title: j['title'] as String,
        description: j['description'] as String?,
        badge: j['badge'] as String?,
        imageUrl: j['image_url'] as String?,
        startsOn: j['starts_on'] as String?,
        endsOn: j['ends_on'] as String?,
        displayOrder: j['display_order'] as int? ?? 0,
        isActive: j['is_active'] as bool? ?? true,
      );

  @override
  List<Object?> get props => [id, title, description, badge, imageUrl, startsOn, endsOn, displayOrder, isActive];
}

/// Customers read current offers without logging in; admins manage them.
class OffersApi {
  OffersApi(this._api);
  final ApiClient _api;

  Future<T> _call<T>(Future<T> Function() f) async {
    try {
      return await f();
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<List<Offer>> current() => _call(() async {
        final res = await _api.dio.get<List<dynamic>>('/offers', options: ApiClient.public);
        return [for (final j in res.data!) Offer.fromJson(j as Map<String, dynamic>)];
      });

  Future<List<Offer>> all() => _call(() async {
        final res = await _api.dio.get<List<dynamic>>('/offers', queryParameters: {'include_inactive': true});
        return [for (final j in res.data!) Offer.fromJson(j as Map<String, dynamic>)];
      });

  Future<Offer> save({int? id, required Map<String, dynamic> data}) => _call(() async {
        final res = id == null
            ? await _api.dio.post<Map<String, dynamic>>('/offers', data: data)
            : await _api.dio.patch<Map<String, dynamic>>('/offers/$id', data: data);
        return Offer.fromJson(res.data!);
      });

  Future<Offer> uploadImage(int id, Uint8List bytes, String filename) => _call(() async {
        final form = FormData.fromMap({'file': MultipartFile.fromBytes(bytes, filename: filename)});
        final res = await _api.dio.post<Map<String, dynamic>>('/offers/$id/image', data: form);
        return Offer.fromJson(res.data!);
      });
}
