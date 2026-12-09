import 'package:flutter/material.dart';

import '../../../core/api/api_client.dart';
import '../../../shared/widgets/feedback.dart';
import '../../../shared/widgets/state_views.dart';
import '../data/purchasing_api.dart';

class SuppliersScreen extends StatefulWidget {
  const SuppliersScreen({super.key, required this.api});
  final PurchasingApi api;

  @override
  State<SuppliersScreen> createState() => _SuppliersScreenState();
}

class _SuppliersScreenState extends State<SuppliersScreen> {
  List<Supplier>? _items;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final s = await widget.api.suppliers(includeInactive: true);
      if (mounted) setState(() => _items = s);
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    }
  }

  Future<void> _edit([Supplier? s]) async {
    final saved = await showDialog<bool>(context: context, builder: (_) => _SupplierDialog(api: widget.api, supplier: s));
    if (saved == true) _load();
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _edit,
        icon: const Icon(Icons.add),
        label: const Text('Add supplier'),
      ),
      body: items == null
          ? (_error == null ? const LoadingView() : ErrorView(message: _error!, onRetry: _load))
          : items.isEmpty
              ? const EmptyView(icon: Icons.local_shipping_outlined, message: 'No suppliers yet.')
              : ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 96), children: [
                  for (final s in items)
                    Opacity(
                      opacity: s.isActive ? 1 : 0.55,
                      child: Card(
                        child: ListTile(
                          leading: const Icon(Icons.local_shipping_outlined),
                          title: Text(s.isActive ? s.name : '${s.name} (inactive)'),
                          subtitle: Text([s.contactPerson, s.phone, s.email].whereType<String>().join(' · ')),
                          onTap: () => _edit(s),
                        ),
                      ),
                    ),
                ]),
    );
  }
}

class _SupplierDialog extends StatefulWidget {
  const _SupplierDialog({required this.api, this.supplier});
  final PurchasingApi api;
  final Supplier? supplier;

  @override
  State<_SupplierDialog> createState() => _SupplierDialogState();
}

class _SupplierDialogState extends State<_SupplierDialog> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.supplier?.name);
  late final _contact = TextEditingController(text: widget.supplier?.contactPerson);
  late final _phone = TextEditingController(text: widget.supplier?.phone);
  late final _email = TextEditingController(text: widget.supplier?.email);
  late final _address = TextEditingController(text: widget.supplier?.address);
  late var _active = widget.supplier?.isActive ?? true;

  String? _opt(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.supplier == null ? 'Add supplier' : 'Edit supplier'),
      content: SizedBox(
        width: 420,
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextFormField(
                controller: _name,
                decoration: const InputDecoration(labelText: 'Name'),
                validator: (v) => (v ?? '').trim().isEmpty ? 'Required' : null,
              ),
              TextFormField(controller: _contact, decoration: const InputDecoration(labelText: 'Contact person')),
              TextFormField(controller: _phone, decoration: const InputDecoration(labelText: 'Phone')),
              TextFormField(controller: _email, decoration: const InputDecoration(labelText: 'Email')),
              TextFormField(controller: _address, decoration: const InputDecoration(labelText: 'Address'), maxLines: 2),
              if (widget.supplier != null)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Active'),
                  value: _active,
                  onChanged: (v) => setState(() => _active = v),
                ),
            ]),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: () async {
            if (!_form.currentState!.validate()) return;
            final ok = await runAction(
              context,
              () => widget.api.saveSupplier(id: widget.supplier?.id, data: {
                'name': _name.text.trim(),
                'contact_person': _opt(_contact),
                'phone': _opt(_phone),
                'email': _opt(_email),
                'address': _opt(_address),
                if (widget.supplier != null) 'is_active': _active,
              }),
              success: 'Supplier saved',
            );
            if (ok && context.mounted) Navigator.pop(context, true);
          },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
