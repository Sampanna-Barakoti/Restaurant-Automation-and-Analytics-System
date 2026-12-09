import '../../../core/api/api_client.dart';
import '../../recommendations/data/suggestion.dart';
import 'order.dart';

/// Staff (waiter / kitchen / admin) order endpoints.
class OrdersApi {
  OrdersApi(this._api);
  final ApiClient _api;

  Future<T> _call<T>(Future<T> Function() f) async {
    try {
      return await f();
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<Order> _post(String path, [Object? data]) => _call(() async {
        final res = await _api.dio.post<Map<String, dynamic>>(path, data: data);
        return Order.fromJson(res.data!);
      });

  /// Active orders by default, oldest first.
  Future<List<Order>> list({List<OrderStatus>? statuses}) => _call(() async {
        final res = await _api.dio.get<List<dynamic>>('/orders',
            queryParameters: {if (statuses != null) 'status': [for (final s in statuses) s.name]});
        return res.data!.map((j) => Order.fromJson(j as Map<String, dynamic>)).toList();
      });

  Future<List<Suggestion>> recommendations(List<int> itemIds) => _call(() async {
        final res = await _api.dio.get<List<dynamic>>('/recommendations', queryParameters: {'items': itemIds});
        return [for (final j in res.data!) Suggestion.fromJson(j as Map<String, dynamic>)];
      });

  Future<Order> place(int tableId, List<Map<String, dynamic>> lines, {String? note}) =>
      _post('/orders', {'table_id': tableId, 'items': lines, 'special_instructions': note});

  Future<Order> accept(int id) => _post('/orders/$id/accept');
  Future<Order> reject(int id, String reason) => _post('/orders/$id/reject', {'reason': reason});
  Future<Order> cancel(int id, String reason) => _post('/orders/$id/cancel', {'reason': reason});
  Future<Order> served(int id) => _post('/orders/$id/served');
  Future<Order> startCooking(int id) => _post('/orders/$id/start');
  Future<Order> ready(int id) => _post('/orders/$id/ready');

  Future<Order> editItems(int id, List<Map<String, dynamic>> lines) => _call(() async {
        final res = await _api.dio.put<Map<String, dynamic>>('/orders/$id/items', data: {'items': lines});
        return Order.fromJson(res.data!);
      });
}
