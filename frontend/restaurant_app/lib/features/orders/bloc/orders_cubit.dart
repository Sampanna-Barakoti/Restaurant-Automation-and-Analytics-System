import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/live_updates.dart';
import '../../../shared/models/load_status.dart';
import '../data/order.dart';
import '../../recommendations/data/suggestion.dart';
import '../data/orders_api.dart';

class OrdersState extends Equatable {
  const OrdersState({this.status = LoadStatus.loading, this.orders = const [], this.error, this.notice});
  final LoadStatus status;
  final List<Order> orders; // active orders, oldest first
  final String? error;

  /// A pushed change worth announcing ("New order from Table 3"), shown once by the screen.
  final String? notice;

  List<Order> get pending => orders.where((o) => o.status == OrderStatus.pending).toList();
  List<Order> get inProgress => orders.where((o) => o.status != OrderStatus.pending).toList();

  @override
  List<Object?> get props => [status, orders, error, notice];
}

/// Active orders, shared by the waiter board and the kitchen display. Changes arrive live over
/// [live]; a slow poll is the safety net if the socket is down.
class OrdersCubit extends Cubit<OrdersState> {
  OrdersCubit(this.api, {this.live, this.pollEvery = const Duration(seconds: 30)}) : super(const OrdersState()) {
    _liveSub = live?.events.listen(_onEvent);
    live?.start();
  }

  final OrdersApi api;
  final LiveUpdates? live;
  final Duration pollEvery;
  Timer? _timer;
  StreamSubscription<Map<String, dynamic>>? _liveSub;

  void _onEvent(Map<String, dynamic> e) {
    if (e['type'] == 'connected') {
      if (state.status != LoadStatus.loading) load(); // catch up on anything missed while offline
      return;
    }
    if (e['order'] is! Map) return;
    final o = Order.fromJson((e['order'] as Map).cast<String, dynamic>());
    final known = state.orders.where((x) => x.id == o.id).firstOrNull;
    if (known != null && known.updatedAt.isAfter(o.updatedAt)) return; // stale push, already newer
    final notice = switch (o.status) {
      OrderStatus.pending when e['type'] == 'order.created' => 'New order from Table ${o.tableNumber}',
      OrderStatus.ready when known?.status != OrderStatus.ready => 'Table ${o.tableNumber}: order #${o.id} is ready',
      _ => null,
    };
    _put(o, notice: notice);
  }

  Future<void> load() async {
    try {
      emit(OrdersState(status: LoadStatus.ready, orders: await api.list()));
    } catch (e) {
      // Keep showing the last list if a background refresh fails.
      emit(OrdersState(
          status: state.orders.isEmpty ? LoadStatus.failure : LoadStatus.ready,
          orders: state.orders,
          error: ApiException.from(e).message));
    }
    _timer ??= Timer.periodic(pollEvery, (_) => load());
  }

  /// Replaces the order in the list; closed orders drop off the board.
  void _put(Order o, {String? notice}) => emit(OrdersState(status: LoadStatus.ready, notice: notice, orders: [
        for (final x in state.orders)
          if (x.id != o.id) x else if (!o.status.isClosed) o,
        if (!state.orders.any((x) => x.id == o.id) && !o.status.isClosed) o,
      ]));

  Future<void> accept(int id) async => _put(await api.accept(id));
  Future<void> reject(int id, String reason) async => _put(await api.reject(id, reason));
  Future<void> cancel(int id, String reason) async => _put(await api.cancel(id, reason));
  Future<void> served(int id) async => _put(await api.served(id));
  Future<void> startCooking(int id) async => _put(await api.startCooking(id));
  Future<void> ready(int id) async => _put(await api.ready(id));
  Future<List<Suggestion>> suggest(List<int> itemIds) => api.recommendations(itemIds);

  Future<void> editItems(int id, List<Map<String, dynamic>> lines) async => _put(await api.editItems(id, lines));
  Future<Order> place(int tableId, List<Map<String, dynamic>> lines, {String? note}) async {
    final o = await api.place(tableId, lines, note: note);
    _put(o);
    return o;
  }

  @override
  Future<void> close() {
    _timer?.cancel();
    _liveSub?.cancel();
    live?.close();
    return super.close();
  }
}
