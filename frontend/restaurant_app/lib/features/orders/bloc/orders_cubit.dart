import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/api/api_client.dart';
import '../../../shared/models/load_status.dart';
import '../data/order.dart';
import '../data/orders_api.dart';

class OrdersState extends Equatable {
  const OrdersState({this.status = LoadStatus.loading, this.orders = const [], this.error});
  final LoadStatus status;
  final List<Order> orders; // active orders, oldest first
  final String? error;

  List<Order> get pending => orders.where((o) => o.status == OrderStatus.pending).toList();
  List<Order> get inProgress => orders.where((o) => o.status != OrderStatus.pending).toList();

  @override
  List<Object?> get props => [status, orders, error];
}

/// Active orders for the waiter board. Polls until WebSocket push arrives in phase 4.7.
class OrdersCubit extends Cubit<OrdersState> {
  OrdersCubit(this.api, {this.pollEvery = const Duration(seconds: 10)}) : super(const OrdersState());

  final OrdersApi api;
  final Duration pollEvery;
  Timer? _timer;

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
  void _put(Order o) => emit(OrdersState(status: LoadStatus.ready, orders: [
        for (final x in state.orders)
          if (x.id != o.id) x else if (!o.status.isClosed) o,
        if (!state.orders.any((x) => x.id == o.id) && !o.status.isClosed) o,
      ]));

  Future<void> accept(int id) async => _put(await api.accept(id));
  Future<void> reject(int id, String reason) async => _put(await api.reject(id, reason));
  Future<void> cancel(int id, String reason) async => _put(await api.cancel(id, reason));
  Future<void> served(int id) async => _put(await api.served(id));
  Future<void> editItems(int id, List<Map<String, dynamic>> lines) async => _put(await api.editItems(id, lines));
  Future<Order> place(int tableId, List<Map<String, dynamic>> lines, {String? note}) async {
    final o = await api.place(tableId, lines, note: note);
    _put(o);
    return o;
  }

  @override
  Future<void> close() {
    _timer?.cancel();
    return super.close();
  }
}
