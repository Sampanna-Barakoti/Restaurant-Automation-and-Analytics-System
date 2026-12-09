import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_app/core/api/api_client.dart';
import 'package:restaurant_app/features/admin/bloc/users_cubit.dart';
import 'package:restaurant_app/features/admin/data/users_api.dart';
import 'package:restaurant_app/features/admin/view/staff_screen.dart';
import 'package:restaurant_app/features/auth/bloc/auth_bloc.dart';
import 'package:restaurant_app/features/tables/bloc/tables_cubit.dart';
import 'package:restaurant_app/features/tables/data/tables_api.dart';
import 'package:restaurant_app/features/tables/view/tables_screen.dart';
import 'package:restaurant_app/shared/models/user.dart';

import 'fakes.dart';

DiningTable table(int id, {int? waiter, TableStatus status = TableStatus.available}) => DiningTable(
      id: id,
      number: id,
      capacity: 4,
      status: status,
      isActive: true,
      qrUrl: 'http://localhost:5000/#/t/tok$id',
      assignedWaiterId: waiter,
      assignedWaiterName: waiter == null ? null : 'Sita Sharma',
    );

class FakeTablesApi implements TablesApi {
  FakeTablesApi(this.tables);
  List<DiningTable> tables;
  final calls = <String>[];

  DiningTable _swap(int id, DiningTable Function(DiningTable) f) {
    final t = f(tables.firstWhere((x) => x.id == id));
    tables = [for (final x in tables) x.id == id ? t : x];
    return t;
  }

  @override
  Future<List<DiningTable>> list({bool includeInactive = false}) async => tables;

  @override
  Future<DiningTable> create({required int number, required int capacity, int? waiterId}) async {
    if (tables.any((t) => t.number == number)) throw ApiException('Table $number already exists', statusCode: 409);
    final t = table(number);
    tables = [...tables, t];
    return t;
  }

  @override
  Future<DiningTable> setStatus(int id, TableStatus status) async {
    calls.add('status $id ${status.apiValue}');
    return _swap(id, (t) => DiningTable(
        id: t.id, number: t.number, capacity: t.capacity, status: status, isActive: true, qrUrl: t.qrUrl,
        assignedWaiterId: t.assignedWaiterId, assignedWaiterName: t.assignedWaiterName));
  }

  @override
  Future<void> openVisit(int id) async => calls.add('open $id');
  @override
  Future<void> closeEmptyVisit(int id) async => calls.add('close $id');
  @override
  Future<DiningTable> regenerateQr(int id) async => throw UnimplementedError();
  @override
  Future<DiningTable> update(int id, Map<String, dynamic> changes) async => throw UnimplementedError();
}

class FakeUsersApi implements UsersApi {
  final users = <User>[waiter];
  final updates = <Map<String, dynamic>>[];

  @override
  Future<List<User>> list({UserRole? role}) async => users.where((u) => role == null || u.role == role).toList();

  @override
  Future<User> create({required String fullName, required String email, required String password,
      required UserRole role, String? phone}) async {
    final u = User(id: users.length + 10, fullName: fullName, email: email, role: role, phone: phone);
    users.add(u);
    return u;
  }

  @override
  Future<User> update(int id, Map<String, dynamic> changes) async {
    updates.add(changes);
    final old = users.firstWhere((u) => u.id == id);
    final u = User(id: id, fullName: changes['full_name'] ?? old.fullName, email: old.email,
        role: changes['role'] != null ? UserRole.parse(changes['role']) : old.role,
        isActive: changes['is_active'] ?? old.isActive);
    users[users.indexOf(old)] = u;
    return u;
  }
}

Future<void> pumpWithAuth(WidgetTester tester, Widget child, {User user = waiter}) async {
  tester.view.physicalSize = const Size(1200, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final auth = AuthBloc(FakeAuthRepository(session: user))..add(const AuthStarted());
  await tester.pumpWidget(MultiRepositoryProvider(
    providers: [RepositoryProvider<ApiClient>.value(value: offlineApi())],
    child: BlocProvider.value(value: auth, child: MaterialApp(home: child)),
  ));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('waiter filters own tables and changes a status', (tester) async {
    final api = FakeTablesApi([table(1, waiter: waiter.id), table(2)]);
    await pumpWithAuth(
        tester, BlocProvider(create: (_) => TablesCubit(api)..load(), child: const TablesScreen(canManage: false)));

    expect(find.text('T1'), findsOneWidget);
    expect(find.text('T2'), findsOneWidget);
    expect(find.text('Add table'), findsNothing); // waiters can't create tables

    await tester.tap(find.text('My tables'));
    await tester.pumpAndSettle();
    expect(find.text('T2'), findsNothing);

    await tester.tap(find.text('T1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mark as cleaning'));
    await tester.pumpAndSettle();
    expect(api.calls, ['status 1 cleaning']);
    expect(find.text('Cleaning'), findsOneWidget);
  });

  testWidgets('admin add-table form validates and reports conflicts', (tester) async {
    final api = FakeTablesApi([table(1)]);
    await pumpWithAuth(
        tester, BlocProvider(create: (_) => TablesCubit(api)..load(), child: const TablesScreen(canManage: true)));

    await tester.tap(find.text('Add table'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a whole number above 0'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextFormField, 'Table number'), '1');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Table 1 already exists'), findsOneWidget); // server error shown, dialog stays open

    await tester.enterText(find.widgetWithText(TextFormField, 'Table number'), '7');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('T7'), findsOneWidget);
  });

  testWidgets('admin creates staff and edits send only changed fields', (tester) async {
    final api = FakeUsersApi();
    await pumpWithAuth(tester, BlocProvider(create: (_) => UsersCubit(api)..load(), child: const StaffScreen()));

    await tester.tap(find.text('Add staff'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Full name'), 'Ram Cook');
    await tester.enterText(find.widgetWithText(TextFormField, 'Email (used to sign in)'), 'ram@example.com');
    await tester.enterText(find.widgetWithText(TextFormField, 'Password'), 'short');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('At least 8 characters'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextFormField, 'Password'), 'long-enough-1');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Ram Cook'), findsOneWidget);

    await tester.tap(find.text('Sita Sharma'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Account active'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(api.updates, [{'is_active': false}]);
    expect(find.text('Inactive'), findsOneWidget);
  });
}
