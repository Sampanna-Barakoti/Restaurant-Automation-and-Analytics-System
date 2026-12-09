import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/api/api_client.dart';
import '../../../core/utils/money.dart';
import '../../../core/utils/quantity.dart';
import '../../../shared/widgets/feedback.dart';
import '../../../shared/widgets/state_views.dart';
import '../../inventory/data/inventory_api.dart';
import '../../menu/data/menu_api.dart';
import '../data/waste_api.dart';

/// Waste for a date range: what, why and what it cost; plus recording new waste.
/// The cost summary is shown to admins ([showSummary]); the kitchen sees the list and records.
class WasteScreen extends StatefulWidget {
  const WasteScreen({super.key, required this.api, required this.inventory, required this.menu, this.showSummary = true});
  final WasteApi api;
  final InventoryApi inventory;
  final MenuApi menu;
  final bool showSummary;

  @override
  State<WasteScreen> createState() => _WasteScreenState();
}

class _WasteScreenState extends State<WasteScreen> {
  late var _range = DateTimeRange(start: DateUtils.dateOnly(DateTime.now()), end: DateUtils.dateOnly(DateTime.now()));
  List<WasteEntry>? _entries;
  WasteSummary? _summary;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _entries = null;
      _error = null;
    });
    try {
      final entries = await widget.api.list(from: _range.start, to: _range.end);
      final summary = widget.showSummary ? await widget.api.summary(from: _range.start, to: _range.end) : null;
      if (mounted) {
        setState(() {
          _entries = entries;
          _summary = summary;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    }
  }

  Future<void> _record() async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => RecordWasteDialog(api: widget.api, inventory: widget.inventory, menu: widget.menu),
    );
    if (saved == true) _load();
  }

  @override
  Widget build(BuildContext context) {
    final f = DateFormat.yMMMd();
    final label = _range.start == _range.end ? f.format(_range.start) : '${f.format(_range.start)} – ${f.format(_range.end)}';
    final entries = _entries;
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _record,
        icon: const Icon(Icons.delete_sweep_outlined),
        label: const Text('Record waste'),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Row(children: [
            TextButton.icon(
              icon: const Icon(Icons.date_range),
              label: Text(label),
              onPressed: () async {
                final r = await showDateRangePicker(
                    context: context, firstDate: DateTime(2024), lastDate: DateTime.now(), initialDateRange: _range);
                if (r != null) {
                  _range = r;
                  _load();
                }
              },
            ),
          ]),
        ),
        Expanded(
          child: entries == null
              ? (_error == null ? const LoadingView() : ErrorView(message: _error!, onRetry: _load))
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 96), children: [
                    if (_summary != null && _summary!.records > 0) _SummaryCard(summary: _summary!),
                    if (entries.isEmpty)
                      const Padding(
                        padding: EdgeInsets.only(top: 48),
                        child: EmptyView(icon: Icons.eco_outlined, message: 'No waste recorded in this period.'),
                      ),
                    for (final e in entries)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(e.isFood ? Icons.restaurant : Icons.kitchen_outlined),
                        title: Text('${e.itemName} · ${formatQty(e.quantity)} ${e.unit}'),
                        subtitle: Text('${e.reason.label} · ${DateFormat.MMMd().add_jm().format(e.at)}'
                            '${e.by != null ? ' · ${e.by}' : ''}${e.note != null ? '\n${e.note}' : ''}'),
                        trailing: Text(Money.format(e.costPaisa)),
                      ),
                  ]),
                ),
        ),
      ]),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.summary});
  final WasteSummary summary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = summary;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Waste cost ${Money.format(s.totalPaisa)}', style: theme.textTheme.titleLarge),
          Text('${s.records} records · dishes ${Money.format(s.foodPaisa)} · ingredients ${Money.format(s.ingredientPaisa)}',
              style: theme.textTheme.bodySmall),
          const SizedBox(height: 12),
          Text('By reason', style: theme.textTheme.titleSmall),
          for (final r in s.byReason)
            Row(children: [
              Expanded(child: Text('${r.reason.label} (${r.records})')),
              Text(Money.format(r.costPaisa)),
            ]),
          const SizedBox(height: 12),
          Text('Most wasted (by cost)', style: theme.textTheme.titleSmall),
          for (final t in s.topItems.take(5))
            Row(children: [
              Expanded(child: Text('${t.name}${t.isFood ? ' (dish)' : ''} × ${t.records}')),
              Text(Money.format(t.costPaisa)),
            ]),
        ]),
      ),
    );
  }
}

/// Record waste of a dish (portions; its recipe comes out of stock) or of an ingredient.
class RecordWasteDialog extends StatefulWidget {
  const RecordWasteDialog({super.key, required this.api, required this.inventory, required this.menu});
  final WasteApi api;
  final InventoryApi inventory;
  final MenuApi menu;

  @override
  State<RecordWasteDialog> createState() => _RecordWasteDialogState();
}

class _RecordWasteDialogState extends State<RecordWasteDialog> {
  var _food = true;
  List<MenuItem> _dishes = const [];
  List<Ingredient> _ingredients = const [];
  List<Unit> _units = const [];
  MenuItem? _dish;
  Ingredient? _ingredient;
  String? _unit;
  WasteReason? _reason;
  final _qty = TextEditingController(), _note = TextEditingController();
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await (widget.menu.items(), widget.inventory.ingredients(), widget.inventory.units()).wait;
      if (mounted) {
        setState(() {
          _dishes = r.$1;
          _ingredients = r.$2.where((i) => i.isActive).toList();
          _units = r.$3;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    }
  }

  List<Unit> get _unitChoices {
    final i = _ingredient;
    if (i == null || _units.isEmpty) return const [];
    final dim = _units.firstWhere((u) => u.code == i.baseUnit).dimension;
    return _units.where((u) => u.dimension == dim).toList();
  }

  bool get _valid {
    final q = _qty.text.trim();
    if (_reason == null) return false;
    return _food
        ? _dish != null && RegExp(r'^[1-9]\d{0,3}$').hasMatch(q)
        : _ingredient != null && _unit != null && isValidQty(q);
  }

  Future<void> _save() async {
    final note = _note.text.trim().isEmpty ? null : _note.text.trim();
    final ok = await runAction(
      context,
      () => _food
          ? widget.api.recordFood(_dish!.id, int.parse(_qty.text.trim()), _reason!, note: note)
          : widget.api.recordIngredient(_ingredient!.id, _qty.text.trim(), _unit!, _reason!, note: note),
      success: 'Waste recorded',
    );
    if (ok && mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final reasons = _food ? WasteReason.forFood : WasteReason.forIngredient;
    return AlertDialog(
      title: const Text('Record waste'),
      content: SizedBox(
        width: 420,
        child: _error != null
            ? Text(_error!)
            : SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: true, label: Text('Dish'), icon: Icon(Icons.restaurant)),
                      ButtonSegment(value: false, label: Text('Ingredient'), icon: Icon(Icons.kitchen_outlined)),
                    ],
                    selected: {_food},
                    onSelectionChanged: (s) => setState(() {
                      _food = s.first;
                      _reason = null;
                    }),
                  ),
                  const SizedBox(height: 12),
                  if (_food)
                    DropdownButtonFormField<MenuItem>(
                      initialValue: _dish,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Dish'),
                      items: [for (final d in _dishes) DropdownMenuItem(value: d, child: Text(d.name))],
                      onChanged: (d) => setState(() => _dish = d),
                    )
                  else
                    DropdownButtonFormField<Ingredient>(
                      initialValue: _ingredient,
                      isExpanded: true,
                      decoration: const InputDecoration(labelText: 'Ingredient'),
                      items: [
                        for (final i in _ingredients)
                          DropdownMenuItem(value: i, child: Text('${i.name} (${formatQty(i.currentStock)} ${i.baseUnit})')),
                      ],
                      onChanged: (i) => setState(() {
                        _ingredient = i;
                        _unit = i?.baseUnit;
                      }),
                    ),
                  const SizedBox(height: 8),
                  Row(children: [
                    Expanded(
                      child: TextField(
                        controller: _qty,
                        keyboardType: TextInputType.numberWithOptions(decimal: !_food),
                        decoration: InputDecoration(labelText: _food ? 'Portions' : 'Quantity'),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    if (!_food && _ingredient != null) ...[
                      const SizedBox(width: 12),
                      DropdownButton<String>(
                        value: _unit,
                        items: [for (final u in _unitChoices) DropdownMenuItem(value: u.code, child: Text(u.code))],
                        onChanged: (v) => setState(() => _unit = v),
                      ),
                    ],
                  ]),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<WasteReason>(
                    key: ValueKey(_food), // reset when switching dish/ingredient
                    initialValue: _reason,
                    decoration: const InputDecoration(labelText: 'Reason'),
                    items: [for (final r in reasons) DropdownMenuItem(value: r, child: Text(r.label))],
                    onChanged: (r) => setState(() => _reason = r),
                  ),
                  TextField(controller: _note, maxLength: 500, decoration: const InputDecoration(labelText: 'Note (optional)')),
                  Text(
                    _food
                        ? "The dish's recipe is taken out of stock and costed at purchase prices."
                        : 'Taken out of stock earliest-expiry first and costed at purchase prices.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ]),
              ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _valid ? _save : null, child: const Text('Record')),
      ],
    );
  }
}
