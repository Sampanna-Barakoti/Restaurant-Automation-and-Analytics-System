import 'package:flutter/material.dart';

import '../../../core/api/api_client.dart';
import '../../../shared/widgets/feedback.dart';
import '../../../shared/widgets/state_views.dart';
import '../../billing/data/billing_api.dart';

/// Admin: restaurant name, VAT and service-charge rates. New rates apply to bills created afterwards.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.api});
  final BillingApi api;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController(), _vat = TextEditingController(), _service = TextEditingController();
  RestaurantSettings? _saved;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      _show(await widget.api.settings());
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    }
  }

  void _show(RestaurantSettings s) {
    if (!mounted) return;
    setState(() => _saved = s);
    _name.text = s.name;
    _vat.text = s.vatRate;
    _service.text = s.serviceRate;
  }

  static String? _rate(String? v) {
    final d = double.tryParse(v?.trim() ?? '');
    if (d == null || d < 0 || d > 100 || !RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(v!.trim())) {
      return 'A percentage from 0 to 100, up to 2 decimals';
    }
    return null;
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final s = _saved!;
    final changes = {
      if (_name.text.trim() != s.name) 'name': _name.text.trim(),
      if (double.parse(_vat.text) != double.parse(s.vatRate)) 'vat_rate': _vat.text.trim(),
      if (double.parse(_service.text) != double.parse(s.serviceRate)) 'service_charge_rate': _service.text.trim(),
    };
    if (changes.isEmpty) return;
    await runAction(context, () async => _show(await widget.api.updateSettings(changes)), success: 'Settings saved');
  }

  @override
  Widget build(BuildContext context) {
    if (_saved == null) {
      return _error == null ? const LoadingView() : ErrorView(message: _error!, onRetry: _load);
    }
    return ListView(padding: const EdgeInsets.all(24), children: [
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Form(
            key: _form,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              TextFormField(
                controller: _name,
                decoration: const InputDecoration(labelText: 'Restaurant name'),
                validator: (v) => (v ?? '').trim().isEmpty ? 'Required' : null,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _service,
                decoration: const InputDecoration(labelText: 'Service charge', suffixText: '%'),
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                validator: _rate,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _vat,
                decoration: const InputDecoration(labelText: 'VAT', suffixText: '%'),
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                validator: _rate,
              ),
              const SizedBox(height: 8),
              Text('Currency: ${_saved!.currency}. New rates apply to bills created from now on; '
                  'existing bills keep the rates they were made with.',
                  style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 24),
              FilledButton(onPressed: _save, child: const Text('Save')),
            ]),
          ),
        ),
      ),
    ]);
  }
}
