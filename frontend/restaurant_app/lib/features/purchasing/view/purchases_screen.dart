import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/api/api_client.dart';
import '../../../core/utils/money.dart';
import '../../../core/utils/quantity.dart';
import '../../../shared/widgets/feedback.dart';
import '../../../shared/widgets/state_views.dart';
import '../../inventory/data/inventory_api.dart';
import '../data/purchasing_api.dart';

/// Purchase orders: draft → ordered → received (stock comes in) or cancelled.
class PurchasesScreen extends StatefulWidget {
  const PurchasesScreen({super.key, required this.api, required this.inventory});
  final PurchasingApi api;
  final InventoryApi inventory;

  @override
  State<PurchasesScreen> createState() => _PurchasesScreenState();
}

class _PurchasesScreenState extends State<PurchasesScreen> {
  List<Purchase>? _items;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final p = await widget.api.purchases();
      if (mounted) setState(() => _items = p);
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    }
  }

  Future<void> _new() async {
    final created = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => PurchaseFormPage(api: widget.api, inventory: widget.inventory),
    ));
    if (created == true) _load();
  }

  Future<void> _act(Future<Purchase> Function() f, String done) async {
    if (await runAction(context, f, success: done)) _load();
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _new,
        icon: const Icon(Icons.add_shopping_cart),
        label: const Text('New purchase'),
      ),
      body: items == null
          ? (_error == null ? const LoadingView() : ErrorView(message: _error!, onRetry: _load))
          : items.isEmpty
              ? const EmptyView(icon: Icons.shopping_cart_outlined, message: 'No purchases yet.')
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 96), children: [
                    for (final p in items) _PurchaseCard(purchase: p, onAct: _act, api: widget.api),
                  ]),
                ),
    );
  }
}

class _PurchaseCard extends StatelessWidget {
  const _PurchaseCard({required this.purchase, required this.onAct, required this.api});
  final Purchase purchase;
  final PurchasingApi api;
  final Future<void> Function(Future<Purchase> Function() f, String done) onAct;

  @override
  Widget build(BuildContext context) {
    final p = purchase;
    final theme = Theme.of(context);
    return Card(
      child: ExpansionTile(
        title: Text('#${p.id} · ${p.supplierName}'),
        subtitle: Text('${p.status.label} · ${DateFormat.yMMMd().format(p.orderDate)} · ${Money.format(p.totalPaisa)}'
            '${p.receivedAt != null ? ' · received ${DateFormat.yMMMd().format(p.receivedAt!)}' : ''}'),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        children: [
          for (final l in p.items)
            Row(children: [
              Expanded(
                child: Text('${l.ingredientName}: ${formatQty(l.quantity)} ${l.unitCode} × '
                    'Rs. ${double.parse(l.unitCost).toStringAsFixed(2)}'
                    '${l.expiryDate != null ? ' · exp ${DateFormat.yMMMd().format(l.expiryDate!)}' : ''}'),
              ),
              Text(Money.format(l.lineTotalPaisa)),
            ]),
          if (p.notes != null) Align(alignment: Alignment.centerLeft, child: Text(p.notes!, style: theme.textTheme.bodySmall)),
          if (p.status.open)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(alignment: WrapAlignment.end, spacing: 8, children: [
                TextButton(
                  onPressed: () async {
                    if (await confirm(context, title: 'Cancel purchase #${p.id}?', message: 'No stock will be added.',
                        action: 'Cancel purchase')) {
                      await onAct(() => api.setStatus(p.id, PurchaseStatus.cancelled), 'Purchase cancelled');
                    }
                  },
                  child: const Text('Cancel'),
                ),
                if (p.status == PurchaseStatus.draft)
                  OutlinedButton(
                    onPressed: () => onAct(() => api.setStatus(p.id, PurchaseStatus.ordered), 'Marked as ordered'),
                    child: const Text('Mark ordered'),
                  ),
                FilledButton(
                  onPressed: () async {
                    if (await confirm(context, title: 'Receive purchase #${p.id}?',
                        message: 'Every line is added to stock as a new batch.', action: 'Receive')) {
                      await onAct(() => api.receive(p.id), 'Stock received');
                    }
                  },
                  child: const Text('Receive into stock'),
                ),
              ]),
            ),
        ],
      ),
    );
  }
}

class _Line {
  Ingredient? ingredient;
  String unit = '';
  final qty = TextEditingController(), cost = TextEditingController();
  DateTime? expiry;
  final key = UniqueKey();
}

/// New purchase: supplier plus lines (ingredient, quantity, unit, price per unit, optional expiry).
class PurchaseFormPage extends StatefulWidget {
  const PurchaseFormPage({super.key, required this.api, required this.inventory});
  final PurchasingApi api;
  final InventoryApi inventory;

  @override
  State<PurchaseFormPage> createState() => _PurchaseFormPageState();
}

class _PurchaseFormPageState extends State<PurchaseFormPage> {
  List<Supplier>? _suppliers;
  List<Ingredient> _ingredients = const [];
  List<Unit> _units = const [];
  Supplier? _supplier;
  final _lines = [_Line()];
  final _notes = TextEditingController();
  String? _error;
  var _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await (widget.api.suppliers(), widget.inventory.ingredients(), widget.inventory.units()).wait;
      if (mounted) {
        setState(() {
          _suppliers = r.$1;
          _ingredients = r.$2.where((i) => i.isActive).toList();
          _units = r.$3;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    }
  }

  List<Unit> _unitsFor(Ingredient? i) {
    if (i == null) return const [];
    final dim = _units.firstWhere((u) => u.code == i.baseUnit).dimension;
    return _units.where((u) => u.dimension == dim).toList();
  }

  bool get _valid =>
      _supplier != null &&
      _lines.every((l) =>
          l.ingredient != null && isValidQty(l.qty.text) && RegExp(r'^\d{1,10}(\.\d{1,4})?$').hasMatch(l.cost.text.trim()));

  int get _totalPaisa => _lines.fold(0, (s, l) {
        final q = double.tryParse(l.qty.text) ?? 0, c = double.tryParse(l.cost.text) ?? 0;
        return s + (q * c * 100).round();
      });

  Future<void> _save() async {
    setState(() => _saving = true);
    final f = DateFormat('yyyy-MM-dd');
    final ok = await runAction(
      context,
      () => widget.api.create(
        _supplier!.id,
        [
          for (final l in _lines)
            {
              'ingredient_id': l.ingredient!.id,
              'quantity': l.qty.text.trim(),
              'unit_code': l.unit,
              'unit_cost': l.cost.text.trim(),
              if (l.expiry != null) 'expiry_date': f.format(l.expiry!),
            },
        ],
        notes: _notes.text.trim().isEmpty ? null : _notes.text.trim(),
      ),
      success: 'Purchase saved as draft',
    );
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true);
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_suppliers == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('New purchase')),
        body: _error == null ? const LoadingView() : ErrorView(message: _error!, onRetry: _load),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('New purchase')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (_suppliers!.isEmpty) const Text('Add a supplier first (Suppliers tab).'),
        DropdownButtonFormField<Supplier>(
          initialValue: _supplier,
          decoration: const InputDecoration(labelText: 'Supplier'),
          items: [for (final s in _suppliers!) DropdownMenuItem(value: s, child: Text(s.name))],
          onChanged: (s) => setState(() => _supplier = s),
        ),
        const SizedBox(height: 16),
        for (final l in _lines)
          Card(
            key: l.key,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
                SizedBox(
                  width: 220,
                  child: DropdownButtonFormField<Ingredient>(
                    initialValue: l.ingredient,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Ingredient'),
                    items: [for (final i in _ingredients) DropdownMenuItem(value: i, child: Text(i.name))],
                    onChanged: (i) => setState(() {
                      l.ingredient = i;
                      final options = _unitsFor(i);
                      // Default to the unit people buy in: kg / l rather than g / ml.
                      l.unit = options.any((u) => u.code == 'kg')
                          ? 'kg'
                          : options.any((u) => u.code == 'l')
                              ? 'l'
                              : i!.baseUnit;
                    }),
                  ),
                ),
                SizedBox(
                  width: 110,
                  child: TextField(
                    controller: l.qty,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Quantity'),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                if (l.ingredient != null)
                  DropdownButton<String>(
                    value: l.unit,
                    items: [for (final u in _unitsFor(l.ingredient)) DropdownMenuItem(value: u.code, child: Text(u.code))],
                    onChanged: (v) => setState(() => l.unit = v!),
                  ),
                SizedBox(
                  width: 140,
                  child: TextField(
                    controller: l.cost,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(labelText: 'Price per ${l.unit.isEmpty ? 'unit' : l.unit}', prefixText: 'Rs. '),
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.event_outlined),
                  label: Text(l.expiry == null ? 'Expiry date' : 'Expires ${DateFormat.yMMMd().format(l.expiry!)}'),
                  onPressed: () async {
                    final d = await showDatePicker(
                      context: context,
                      initialDate: l.expiry ?? DateTime.now().add(const Duration(days: 7)),
                      firstDate: DateTime.now().subtract(const Duration(days: 1)),
                      lastDate: DateTime.now().add(const Duration(days: 3650)),
                    );
                    if (d != null) setState(() => l.expiry = d);
                  },
                ),
                if (_lines.length > 1)
                  IconButton(
                    tooltip: 'Remove line',
                    onPressed: () => setState(() => _lines.remove(l)),
                    icon: const Icon(Icons.delete_outline),
                  ),
              ]),
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => setState(() => _lines.add(_Line())),
            icon: const Icon(Icons.add),
            label: const Text('Add line'),
          ),
        ),
        TextField(controller: _notes, maxLength: 1000, decoration: const InputDecoration(labelText: 'Notes (optional)')),
        const SizedBox(height: 8),
        Text('Total ${Money.format(_totalPaisa)} (estimate; the server computes the exact total)',
            style: Theme.of(context).textTheme.titleMedium),
      ]),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton(
            onPressed: _valid && !_saving ? _save : null,
            child: Text(_saving ? 'Saving…' : 'Save as draft'),
          ),
        ),
      ),
    );
  }
}
