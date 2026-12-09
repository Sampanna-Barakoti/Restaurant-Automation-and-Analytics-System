import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/api/api_client.dart';
import '../../../core/utils/quantity.dart';
import '../../../shared/widgets/feedback.dart';
import '../../../shared/widgets/state_views.dart';
import '../../waste/data/waste_api.dart';
import '../data/inventory_api.dart';

/// One ingredient: what's in stock batch by batch, the ledger, and stock-count corrections.
class IngredientDetailPage extends StatefulWidget {
  const IngredientDetailPage(
      {super.key, required this.api, required this.ingredient, required this.onEdit, this.waste});
  final InventoryApi api;
  final WasteApi? waste; // enables "Write off" on expired batches
  final Ingredient ingredient;
  final VoidCallback onEdit;

  @override
  State<IngredientDetailPage> createState() => _IngredientDetailPageState();
}

class _IngredientDetailPageState extends State<IngredientDetailPage> {
  List<StockBatch>? _batches;
  List<StockMovement>? _ledger;
  String? _error;
  late String _stock = widget.ingredient.currentStock;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final id = widget.ingredient.id;
      final (batches, ledger) = (await widget.api.batches(id), await widget.api.movements(id));
      if (mounted) {
        setState(() {
          _batches = batches;
          _ledger = ledger;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    }
  }

  Future<void> _adjust() async {
    final ing = widget.ingredient;
    final units = await widget.api.units();
    if (!mounted) return;
    final base = units.firstWhere((u) => u.code == ing.baseUnit);
    final done = await showDialog<bool>(
      context: context,
      builder: (_) => _AdjustDialog(
        api: widget.api,
        ingredient: ing,
        units: units.where((u) => u.dimension == base.dimension).toList(),
      ),
    );
    if (done == true) await _refreshStock();
  }

  Future<void> _refreshStock() async {
    final fresh = (await widget.api.ingredients()).where((i) => i.id == widget.ingredient.id).firstOrNull;
    if (fresh != null && mounted) setState(() => _stock = fresh.currentStock);
    await _load();
  }

  Future<void> _writeOff(StockBatch b) async {
    final yes = await confirm(context,
        title: 'Write off this batch?',
        message: '${formatQty(b.remainingQty)} ${b.baseUnit} of ${b.ingredientName} will be recorded as expired waste.',
        action: 'Write off');
    if (!yes || !mounted) return;
    final ok = await runAction(
      context,
      () => widget.waste!.recordIngredient(b.ingredientId, b.remainingQty, b.baseUnit, WasteReason.expired, batchId: b.id),
      success: 'Batch written off',
    );
    if (ok) await _refreshStock();
  }

  @override
  Widget build(BuildContext context) {
    final ing = widget.ingredient;
    final theme = Theme.of(context);
    final today = DateTime.now();
    return Scaffold(
      appBar: AppBar(
        title: Text(ing.name),
        actions: [
          TextButton.icon(onPressed: widget.onEdit, icon: const Icon(Icons.edit_outlined), label: const Text('Edit')),
          const SizedBox(width: 8),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _adjust,
        icon: const Icon(Icons.tune),
        label: const Text('Adjust stock'),
      ),
      body: _batches == null
          ? (_error == null ? const LoadingView() : ErrorView(message: _error!, onRetry: _load))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 96), children: [
                Text('${formatQty(_stock)} ${ing.baseUnit} in stock', style: theme.textTheme.headlineSmall),
                Text('Minimum ${formatQty(ing.minStockLevel)} ${ing.baseUnit}', style: theme.textTheme.bodySmall),
                const SizedBox(height: 16),
                Text('Batches (used earliest-expiry first)', style: theme.textTheme.titleMedium),
                if (_batches!.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('No stock on hand.')),
                for (final b in _batches!)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: _ExpiryBadge(days: b.daysLeft(today)),
                    title: Text('${formatQty(b.remainingQty)} of ${formatQty(b.receivedQty)} ${b.baseUnit} left'),
                    subtitle: Text('Received ${DateFormat.yMMMd().format(b.receivedAt)} · '
                        '${unitCostLabel(b.unitCost, b.baseUnit)}'
                        '${b.expiryDate != null ? ' · expires ${DateFormat.yMMMd().format(b.expiryDate!)}' : ''}'),
                    trailing: widget.waste != null && (b.daysLeft(today) ?? 0) < 0
                        ? TextButton(onPressed: () => _writeOff(b), child: const Text('Write off'))
                        : null,
                  ),
                const SizedBox(height: 16),
                Text('Ledger', style: theme.textTheme.titleMedium),
                if (_ledger!.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('No stock movements yet.')),
                for (final m in _ledger!)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text('${_typeLabel(m.type)} · ${m.quantity.startsWith('-') ? '' : '+'}'
                        '${formatQty(m.quantity)} ${m.baseUnit}'),
                    subtitle: Text('${DateFormat.yMMMd().add_jm().format(m.at)}'
                        '${m.by != null ? ' · ${m.by}' : ''}${m.note != null ? ' · ${m.note}' : ''}'),
                  ),
              ]),
            ),
    );
  }

  static String _typeLabel(String t) => switch (t) {
        'purchase' => 'Purchase',
        'consumption' => 'Used in cooking',
        'waste' => 'Waste',
        'adjustment' => 'Adjustment',
        'reversal' => 'Reversal',
        _ => t,
      };
}

class _ExpiryBadge extends StatelessWidget {
  const _ExpiryBadge({required this.days});
  final int? days;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final d = days;
    final (text, color) = d == null
        ? ('—', scheme.onSurfaceVariant)
        : d < 0
            ? ('Expired', scheme.error)
            : d <= 3
                ? ('${d}d', scheme.error)
                : ('${d}d', scheme.primary);
    return SizedBox(
      width: 56,
      child: Text(text, textAlign: TextAlign.center, style: TextStyle(color: color, fontWeight: FontWeight.w700)),
    );
  }
}

class _AdjustDialog extends StatefulWidget {
  const _AdjustDialog({required this.api, required this.ingredient, required this.units});
  final InventoryApi api;
  final Ingredient ingredient;
  final List<Unit> units;

  @override
  State<_AdjustDialog> createState() => _AdjustDialogState();
}

class _AdjustDialogState extends State<_AdjustDialog> {
  var _found = false; // false = missing (remove), true = found (add)
  late var _unit = widget.ingredient.baseUnit;
  var _reason = 'stock_count';
  final _qty = TextEditingController(), _note = TextEditingController();

  @override
  Widget build(BuildContext context) {
    final valid = isValidQty(_qty.text);
    return AlertDialog(
      title: Text('Adjust ${widget.ingredient.name}'),
      content: SizedBox(
        width: 380,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Missing'), icon: Icon(Icons.remove)),
              ButtonSegment(value: true, label: Text('Found'), icon: Icon(Icons.add)),
            ],
            selected: {_found},
            onSelectionChanged: (s) => setState(() => _found = s.first),
          ),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _qty,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'Quantity',
                  errorText: _qty.text.isNotEmpty && !valid ? 'Positive, up to 3 decimals' : null,
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SizedBox(width: 12),
            DropdownButton<String>(
              value: _unit,
              items: [for (final u in widget.units) DropdownMenuItem(value: u.code, child: Text(u.code))],
              onChanged: (v) => setState(() => _unit = v!),
            ),
          ]),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _reason,
            decoration: const InputDecoration(labelText: 'Reason'),
            items: const [
              DropdownMenuItem(value: 'stock_count', child: Text('Stock count')),
              DropdownMenuItem(value: 'correction', child: Text('Correction')),
              DropdownMenuItem(value: 'other', child: Text('Other')),
            ],
            onChanged: (v) => setState(() => _reason = v!),
          ),
          const SizedBox(height: 8),
          TextField(controller: _note, maxLength: 500, decoration: const InputDecoration(labelText: 'Note (optional)')),
          Text(
            _found
                ? 'Found stock is added as a new batch at the latest purchase price.'
                : 'Missing stock is removed earliest-expiry first.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Back')),
        FilledButton(
          onPressed: !valid
              ? null
              : () async {
                  final ok = await runAction(
                    context,
                    () => widget.api.adjust(widget.ingredient.id, '${_found ? '' : '-'}${_qty.text.trim()}', _unit,
                        _reason, note: _note.text.trim().isEmpty ? null : _note.text.trim()),
                    success: 'Stock adjusted',
                  );
                  if (ok && context.mounted) Navigator.pop(context, true);
                },
          child: const Text('Save'),
        ),
      ],
    );
  }
}
