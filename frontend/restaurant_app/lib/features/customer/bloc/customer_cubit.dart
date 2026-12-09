import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/api/api_client.dart';
import '../../../core/api/live_updates.dart';
import '../../../shared/models/load_status.dart';
import '../../orders/data/order.dart';
import '../data/customer_api.dart';

class CustomerState extends Equatable {
  const CustomerState({this.status = LoadStatus.loading, this.visit, this.orders = const [], this.error});

  final LoadStatus status;
  final CustomerVisit? visit;
  final List<Order> orders;
  final String? error;

  int get activeOrders => orders.where((o) => !o.status.isClosed).length;

  @override
  List<Object?> get props => [status, visit?.sessionId, orders, error];
}

/// The customer's table visit and its orders. Status changes arrive live over [live];
/// a slow poll every [pollEvery] is the safety net.
class CustomerCubit extends Cubit<CustomerState> {
  CustomerCubit(this._api, this.qrToken, {this.live, this.pollEvery = const Duration(seconds: 30)})
      : super(const CustomerState()) {
    _liveSub = live?.events.listen(_onEvent);
  }

  final CustomerApi _api;
  final String qrToken;
  final LiveUpdates? live;
  final Duration pollEvery;
  Timer? _timer;
  StreamSubscription<Map<String, dynamic>>? _liveSub;
  var _liveStarted = false;

  void _onEvent(Map<String, dynamic> e) {
    if (e['type'] == 'connected') {
      refresh();
      return;
    }
    if (e['order'] is! Map || state.visit == null) return;
    final o = Order.fromJson((e['order'] as Map).cast<String, dynamic>());
    if (o.sessionId != state.visit!.sessionId) return;
    final known = state.orders.where((x) => x.id == o.id).firstOrNull;
    if (known != null && known.updatedAt.isAfter(o.updatedAt)) return;
    emit(CustomerState(
      status: LoadStatus.ready,
      visit: state.visit,
      orders: known == null ? [o, ...state.orders] : [for (final x in state.orders) x.id == o.id ? o : x],
    ));
  }

  Future<void> start() async {
    emit(const CustomerState());
    try {
      final visit = await _api.startVisit(qrToken);
      emit(CustomerState(status: LoadStatus.ready, visit: visit, orders: await _api.orders()));
      _timer?.cancel();
      _timer = Timer.periodic(pollEvery, (_) => refresh());
      if (!_liveStarted) {
        _liveStarted = true;
        live?.start(); // token is known now; reconnects fetch the current one
      }
    } catch (e) {
      emit(CustomerState(status: LoadStatus.failure, error: ApiException.from(e).message));
    }
  }

  Future<void> refresh() async {
    if (state.visit == null) return;
    try {
      emit(CustomerState(status: LoadStatus.ready, visit: state.visit, orders: await _api.orders()));
    } catch (e) {
      final err = ApiException.from(e);
      // 401 = the visit ended (bill settled). Rejoin through the QR so a new visit can start.
      if (err.statusCode == 401) await start();
    }
  }

  /// Throws [ApiException] (e.g. a dish just sold out) for the screen to report.
  Future<Order> place(List<Map<String, dynamic>> lines, {String? note}) async {
    final order = await _api.placeOrder(lines, note: note);
    emit(CustomerState(status: LoadStatus.ready, visit: state.visit, orders: [order, ...state.orders]));
    return order;
  }

  Future<void> cancel(int orderId) async {
    final order = await _api.cancel(orderId);
    emit(CustomerState(
      status: LoadStatus.ready,
      visit: state.visit,
      orders: [for (final o in state.orders) o.id == orderId ? order : o],
    ));
  }

  @override
  Future<void> close() {
    _timer?.cancel();
    _liveSub?.cancel();
    live?.close();
    return super.close();
  }
}
