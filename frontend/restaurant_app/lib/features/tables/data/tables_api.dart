import 'package:equatable/equatable.dart';

import '../../../core/api/api_client.dart';

enum TableStatus {
  available('Available'),
  occupied('Occupied'),
  reserved('Reserved'),
  cleaning('Cleaning'),
  outOfService('Out of service');

  const TableStatus(this.label);
  final String label;

  String get apiValue => this == outOfService ? 'out_of_service' : name;

  static TableStatus parse(String v) => values.firstWhere((s) => s.apiValue == v);

  /// Statuses staff may set by hand ("occupied" follows from opening a visit).
  static const manual = [available, reserved, cleaning, outOfService];
}

class DiningTable extends Equatable {
  const DiningTable({
    required this.id,
    required this.number,
    required this.capacity,
    required this.status,
    required this.isActive,
    required this.qrUrl,
    this.assignedWaiterId,
    this.assignedWaiterName,
    this.openSessionId,
  });

  final int id;
  final int number;
  final int capacity;
  final TableStatus status;
  final bool isActive;
  final String qrUrl;
  final int? assignedWaiterId;
  final String? assignedWaiterName;
  final int? openSessionId;

  bool get hasOpenVisit => openSessionId != null;

  factory DiningTable.fromJson(Map<String, dynamic> j) => DiningTable(
        id: j['id'] as int,
        number: j['number'] as int,
        capacity: j['capacity'] as int,
        status: TableStatus.parse(j['status'] as String),
        isActive: j['is_active'] as bool,
        qrUrl: j['qr_url'] as String,
        assignedWaiterId: j['assigned_waiter_id'] as int?,
        assignedWaiterName: j['assigned_waiter_name'] as String?,
        openSessionId: j['open_session_id'] as int?,
      );

  @override
  List<Object?> get props =>
      [id, number, capacity, status, isActive, qrUrl, assignedWaiterId, assignedWaiterName, openSessionId];
}

class TablesApi {
  TablesApi(this._api);
  final ApiClient _api;

  Future<T> _call<T>(Future<T> Function() f) async {
    try {
      return await f();
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<DiningTable> _table(Future<dynamic> request) async =>
      DiningTable.fromJson((await request).data as Map<String, dynamic>);

  Future<List<DiningTable>> list({bool includeInactive = false}) => _call(() async {
        final res = await _api.dio.get<List<dynamic>>('/tables',
            queryParameters: {'include_inactive': includeInactive});
        return res.data!.map((j) => DiningTable.fromJson(j as Map<String, dynamic>)).toList();
      });

  Future<DiningTable> create({required int number, required int capacity, int? waiterId}) => _call(() =>
      _table(_api.dio.post('/tables',
          data: {'number': number, 'capacity': capacity, 'assigned_waiter_id': waiterId})));

  /// Only the given keys are sent, so `assigned_waiter_id: null` explicitly unassigns.
  Future<DiningTable> update(int id, Map<String, dynamic> changes) =>
      _call(() => _table(_api.dio.patch('/tables/$id', data: changes)));

  Future<DiningTable> regenerateQr(int id) =>
      _call(() => _table(_api.dio.post('/tables/$id/regenerate-qr')));

  Future<DiningTable> setStatus(int id, TableStatus status) =>
      _call(() => _table(_api.dio.patch('/tables/$id/status', data: {'status': status.apiValue})));

  Future<void> openVisit(int id) => _call(() => _api.dio.post('/tables/$id/sessions'));

  Future<void> closeEmptyVisit(int id) => _call(() => _api.dio.post('/tables/$id/sessions/close'));
}
