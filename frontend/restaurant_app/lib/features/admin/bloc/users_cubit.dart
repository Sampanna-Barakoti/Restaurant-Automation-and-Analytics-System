import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../core/api/api_client.dart';
import '../../../shared/models/load_status.dart';
import '../../../shared/models/user.dart';
import '../data/users_api.dart';

class UsersState extends Equatable {
  const UsersState({this.status = LoadStatus.loading, this.users = const [], this.roleFilter, this.error});

  final LoadStatus status;
  final List<User> users;
  final UserRole? roleFilter;
  final String? error;

  @override
  List<Object?> get props => [status, users, roleFilter, error];
}

/// Action methods throw [ApiException]; screens report it through `runAction`.
class UsersCubit extends Cubit<UsersState> {
  UsersCubit(this._api) : super(const UsersState());

  final UsersApi _api;

  Future<void> load({UserRole? role}) async {
    emit(UsersState(roleFilter: role, users: state.roleFilter == role ? state.users : const []));
    try {
      emit(UsersState(status: LoadStatus.ready, roleFilter: role, users: await _api.list(role: role)));
    } catch (e) {
      emit(UsersState(status: LoadStatus.failure, roleFilter: role, error: ApiException.from(e).message));
    }
  }

  Future<void> create({
    required String fullName,
    required String email,
    required String password,
    required UserRole role,
    String? phone,
  }) async {
    await _api.create(fullName: fullName, email: email, password: password, role: role, phone: phone);
    await load(role: state.roleFilter);
  }

  Future<void> update(int id, Map<String, dynamic> changes) async {
    final updated = await _api.update(id, changes);
    final filter = state.roleFilter;
    emit(UsersState(
      status: LoadStatus.ready,
      roleFilter: filter,
      users: [
        for (final u in state.users)
          if (u.id != id) u else if (filter == null || updated.role == filter) updated,
      ],
    ));
  }
}
