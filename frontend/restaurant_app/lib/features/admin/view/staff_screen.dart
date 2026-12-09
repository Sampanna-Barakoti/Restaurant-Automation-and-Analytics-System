import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../shared/models/load_status.dart';
import '../../../shared/models/user.dart';
import '../../../shared/widgets/feedback.dart';
import '../../../shared/widgets/state_views.dart';
import '../bloc/users_cubit.dart';

/// Admin: create staff accounts, change roles, reset passwords, deactivate.
class StaffScreen extends StatelessWidget {
  const StaffScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<UsersCubit>();
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openForm(context),
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('Add staff'),
      ),
      body: BlocBuilder<UsersCubit, UsersState>(
        builder: (context, state) {
          return Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SegmentedButton<UserRole?>(
                  segments: [
                    const ButtonSegment(value: null, label: Text('All')),
                    for (final r in UserRole.values) ButtonSegment(value: r, label: Text(r.label)),
                  ],
                  selected: {state.roleFilter},
                  onSelectionChanged: (s) => cubit.load(role: s.first),
                ),
              ),
            ),
            Expanded(child: _body(context, state)),
          ]);
        },
      ),
    );
  }

  Widget _body(BuildContext context, UsersState state) {
    final cubit = context.read<UsersCubit>();
    if (state.status == LoadStatus.loading && state.users.isEmpty) {
      return const LoadingView(message: 'Loading staff…');
    }
    if (state.status == LoadStatus.failure) {
      return ErrorView(message: state.error!, onRetry: () => cubit.load(role: state.roleFilter));
    }
    if (state.users.isEmpty) {
      return const EmptyView(icon: Icons.people_outline, message: 'No staff accounts in this group.');
    }
    return RefreshIndicator(
      onRefresh: () => cubit.load(role: state.roleFilter),
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        itemCount: state.users.length,
        separatorBuilder: (_, _) => const SizedBox(height: 8),
        itemBuilder: (context, i) {
          final u = state.users[i];
          return Card(
            child: ListTile(
              leading: CircleAvatar(child: Text(u.fullName.isEmpty ? '?' : u.fullName[0].toUpperCase())),
              title: Text(u.fullName),
              subtitle: Text([u.email, if (u.phone != null && u.phone!.isNotEmpty) u.phone!].join(' · ')),
              trailing: Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Chip(label: Text(u.role.label)),
                if (!u.isActive)
                  Chip(
                    label: const Text('Inactive'),
                    backgroundColor: Theme.of(context).colorScheme.errorContainer,
                  ),
              ]),
              onTap: () => _openForm(context, user: u),
            ),
          );
        },
      ),
    );
  }

  void _openForm(BuildContext context, {User? user}) {
    showDialog<void>(
      context: context,
      builder: (_) => BlocProvider.value(value: context.read<UsersCubit>(), child: _StaffFormDialog(user: user)),
    );
  }
}

class _StaffFormDialog extends StatefulWidget {
  const _StaffFormDialog({this.user});
  final User? user;

  @override
  State<_StaffFormDialog> createState() => _StaffFormDialogState();
}

class _StaffFormDialogState extends State<_StaffFormDialog> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.user?.fullName ?? '');
  late final _email = TextEditingController(text: widget.user?.email ?? '');
  late final _phone = TextEditingController(text: widget.user?.phone ?? '');
  final _password = TextEditingController();
  late UserRole _role = widget.user?.role ?? UserRole.waiter;
  late bool _active = widget.user?.isActive ?? true;
  bool _saving = false;

  bool get _isNew => widget.user == null;

  @override
  void dispose() {
    for (final c in [_name, _email, _phone, _password]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    final cubit = context.read<UsersCubit>();
    final phone = _phone.text.trim().isEmpty ? null : _phone.text.trim();
    final u = widget.user;

    final ok = await runAction(
      context,
      () {
        if (u == null) {
          return cubit.create(
              fullName: _name.text.trim(),
              email: _email.text.trim(),
              password: _password.text,
              role: _role,
              phone: phone);
        }
        // Only send what changed: role/password/active changes sign the user out everywhere.
        final changes = <String, dynamic>{
          if (_name.text.trim() != u.fullName) 'full_name': _name.text.trim(),
          if (phone != u.phone) 'phone': phone,
          if (_role != u.role) 'role': _role.name,
          if (_active != u.isActive) 'is_active': _active,
          if (_password.text.isNotEmpty) 'password': _password.text,
        };
        return changes.isEmpty ? Future.value() : cubit.update(u.id, changes);
      },
      success: _isNew ? 'Account created' : 'Changes saved',
    );
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(_isNew ? 'Add staff account' : 'Edit ${widget.user!.fullName}'),
      content: SizedBox(
        width: 400,
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextFormField(
                controller: _name,
                autofocus: _isNew,
                decoration: const InputDecoration(labelText: 'Full name'),
                validator: (v) => (v ?? '').trim().length < 2 ? 'Enter the full name' : null,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _email,
                enabled: _isNew, // email is the login id; not editable afterwards
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'Email (used to sign in)'),
                validator: (v) => RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch((v ?? '').trim())
                    ? null
                    : 'Enter a valid email',
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'Phone (optional)'),
                validator: (v) => (v ?? '').length > 30 ? 'Too long' : null,
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<UserRole>(
                initialValue: _role,
                decoration: const InputDecoration(labelText: 'Role'),
                items: [for (final r in UserRole.values) DropdownMenuItem(value: r, child: Text(r.label))],
                onChanged: (v) => setState(() => _role = v!),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _password,
                obscureText: true,
                decoration: InputDecoration(
                  labelText: _isNew ? 'Password' : 'New password (leave empty to keep)',
                  helperText: 'At least 8 characters',
                ),
                validator: (v) {
                  final value = v ?? '';
                  if (_isNew && value.isEmpty) return 'Enter a password';
                  if (value.isNotEmpty && value.length < 8) return 'At least 8 characters';
                  return null;
                },
              ),
              if (!_isNew) ...[
                const SizedBox(height: 8),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Account active'),
                  subtitle: const Text('Inactive accounts cannot sign in'),
                  value: _active,
                  onChanged: (v) => setState(() => _active = v),
                ),
              ],
            ]),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _saving ? null : _save, child: Text(_saving ? 'Saving…' : 'Save')),
      ],
    );
  }
}
