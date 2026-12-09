import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/api/api_client.dart';
import '../../../core/utils/money.dart';
import '../../../shared/widgets/state_views.dart';
import '../data/billing_api.dart';
import 'bill_screen.dart';

/// Admin: bills for a day, with totals. Tap a bill to view, discount or refund it.
class BillsScreen extends StatefulWidget {
  const BillsScreen({super.key, required this.api});
  final BillingApi api;

  @override
  State<BillsScreen> createState() => _BillsScreenState();
}

class _BillsScreenState extends State<BillsScreen> {
  var _day = DateUtils.dateOnly(DateTime.now());
  List<Bill>? _bills;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _bills = null;
      _error = null;
    });
    try {
      final bills = await widget.api.list(from: _day, to: _day);
      if (mounted) setState(() => _bills = bills);
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bills = _bills;
    final collected = bills?.fold(0, (s, b) => s + b.paid) ?? 0;
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: Row(children: [
          IconButton(
            tooltip: 'Previous day',
            onPressed: () {
              _day = _day.subtract(const Duration(days: 1));
              _load();
            },
            icon: const Icon(Icons.chevron_left),
          ),
          TextButton(
            onPressed: () async {
              final picked = await showDatePicker(
                  context: context, initialDate: _day, firstDate: DateTime(2024), lastDate: DateTime.now());
              if (picked != null) {
                _day = picked;
                _load();
              }
            },
            child: Text(DateFormat.yMMMEd().format(_day)),
          ),
          IconButton(
            tooltip: 'Next day',
            onPressed: _day.isBefore(DateUtils.dateOnly(DateTime.now()))
                ? () {
                    _day = _day.add(const Duration(days: 1));
                    _load();
                  }
                : null,
            icon: const Icon(Icons.chevron_right),
          ),
          const Spacer(),
          if (bills != null)
            Flexible(
              child: Text('${bills.length} bills · collected ${Money.format(collected)}',
                  textAlign: TextAlign.end, overflow: TextOverflow.ellipsis),
            ),
        ]),
      ),
      Expanded(
        child: bills == null
            ? (_error == null ? const LoadingView() : ErrorView(message: _error!, onRetry: _load))
            : bills.isEmpty
                ? const EmptyView(icon: Icons.receipt_long_outlined, message: 'No bills on this day.')
                : ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    itemCount: bills.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final b = bills[i];
                      return ListTile(
                        title: Text('Bill #${b.id} · Table ${b.tableNumber}'),
                        subtitle: Text('${DateFormat.jm().format(b.generatedAt)} · ${b.status.label}'
                            '${b.discount > 0 ? ' · discount ${Money.format(b.discount)}' : ''}'),
                        trailing: Text(Money.format(b.total), style: Theme.of(context).textTheme.titleMedium),
                        onTap: () async {
                          await Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => BillScreen(api: widget.api, isAdmin: true, billId: b.id),
                          ));
                          _load();
                        },
                      );
                    },
                  ),
      ),
    ]);
  }
}
