import 'package:dio/dio.dart';

import '../../../core/api/api_client.dart';
import '../../orders/data/order.dart';
import '../../recommendations/data/suggestion.dart';

class CustomerVisit {
  const CustomerVisit({required this.token, required this.sessionId, required this.tableNumber});
  final String token;
  final int sessionId;
  final int tableNumber;
}

/// Customer calls authenticate with the anonymous visit token from the table QR, never a staff token.
class CustomerApi {
  CustomerApi(this._api);
  final ApiClient _api;
  String? _token;

  /// The visit token, once [startVisit] succeeded (used for live updates).
  String? get token => _token;

  Options get _auth => Options(extra: {'auth': false}, headers: {'Authorization': 'Bearer $_token'});

  Future<T> _call<T>(Future<T> Function() f) async {
    try {
      return await f();
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  /// Opens or joins the table's current visit. Safe to call on every page load.
  Future<CustomerVisit> startVisit(String qrToken) => _call(() async {
        final res = await _api.dio.post<Map<String, dynamic>>(
            '/public/tables/${Uri.encodeComponent(qrToken)}/session',
            options: ApiClient.public);
        final d = res.data!;
        _token = d['access_token'] as String;
        return CustomerVisit(token: _token!, sessionId: d['session_id'] as int, tableNumber: d['table_number'] as int);
      });

  Future<List<Order>> orders() => _call(() async {
        final res = await _api.dio.get<List<dynamic>>('/customer/orders', options: _auth);
        return res.data!.map((j) => Order.fromJson(j as Map<String, dynamic>)).toList();
      });

  /// lines: [{menu_item_id, quantity, special_instructions}]
  Future<Order> placeOrder(List<Map<String, dynamic>> lines, {String? note}) => _call(() async {
        final res = await _api.dio.post<Map<String, dynamic>>('/customer/orders',
            data: {'items': lines, 'special_instructions': note}, options: _auth);
        return Order.fromJson(res.data!);
      });

  Future<List<Suggestion>> recommendations(List<int> itemIds) => _call(() async {
        final res = await _api.dio.get<List<dynamic>>('/customer/recommendations',
            queryParameters: {'items': itemIds}, options: _auth);
        return [for (final j in res.data!) Suggestion.fromJson(j as Map<String, dynamic>)];
      });

  Future<Order> cancel(int orderId) => _call(() async {
        final res = await _api.dio.post<Map<String, dynamic>>('/customer/orders/$orderId/cancel', options: _auth);
        return Order.fromJson(res.data!);
      });
}
