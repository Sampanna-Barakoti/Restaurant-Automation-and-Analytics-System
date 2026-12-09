import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/api/api_client.dart';
import '../../../shared/models/load_status.dart';
import '../data/tables_api.dart';

class TablesState extends Equatable {
  const TablesState({this.status = LoadStatus.loading, this.tables = const [], this.error});

  final LoadStatus status;
  final List<DiningTable> tables;
  final String? error;

  @override
  List<Object?> get props => [status, tables, error];
}

/// Action methods throw [ApiException]; screens report it through `runAction`.
class TablesCubit extends Cubit<TablesState> {
  TablesCubit(this._api, {this.includeInactive = false}) : super(const TablesState());

  final TablesApi _api;
  bool includeInactive;

  Future<void> load() async {
    if (state.tables.isEmpty) emit(const TablesState());
    try {
      emit(TablesState(status: LoadStatus.ready, tables: await _api.list(includeInactive: includeInactive)));
    } catch (e) {
      emit(TablesState(status: LoadStatus.failure, tables: state.tables, error: ApiException.from(e).message));
    }
  }

  Future<void> toggleInactive(bool value) {
    includeInactive = value;
    return load();
  }

  void _replace(DiningTable t) {
    final tables = [for (final x in state.tables) x.id == t.id ? t : x];
    if (!tables.contains(t)) tables.add(t);
    tables.sort((a, b) => a.number.compareTo(b.number));
    emit(TablesState(status: LoadStatus.ready, tables: tables));
  }

  Future<void> create({required int number, required int capacity, int? waiterId}) async =>
      _replace(await _api.create(number: number, capacity: capacity, waiterId: waiterId));

  Future<void> update(int id, Map<String, dynamic> changes) async {
    _replace(await _api.update(id, changes));
    if (changes['is_active'] == false && !includeInactive) await load();
  }

  Future<void> regenerateQr(int id) async => _replace(await _api.regenerateQr(id));

  Future<void> setStatus(int id, TableStatus status) async => _replace(await _api.setStatus(id, status));

  Future<void> openVisit(int id) async {
    await _api.openVisit(id);
    await load();
  }

  Future<void> closeEmptyVisit(int id) async {
    await _api.closeEmptyVisit(id);
    await load();
  }
}
