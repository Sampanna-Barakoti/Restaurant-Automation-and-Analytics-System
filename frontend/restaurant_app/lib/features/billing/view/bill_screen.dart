import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/api/api_client.dart';
import '../../../core/utils/money.dart';
import '../../../shared/widgets/feedback.dart';
import '../../../shared/widgets/state_views.dart';
import '../data/billing_api.dart';

/// A table visit's bill: breakdown, payments, and the actions the role allows.
/// Opened with [sessionId] it creates (or refreshes) the bill; with [billId] it only shows it.
class BillScreen extends StatefulWidget {
  const BillScreen({super.key, required this.api, required this.isAdmin, this.sessionId, this.billId})
      : assert((sessionId == null) != (billId == null));

  final BillingApi api;
  final bool isAdmin;
  final int? sessionId, billId;

  @override
  State<BillScreen> createState() => _BillScreenState();
}

class _BillScreenState extends State<BillScreen> {
  Bill? _bill;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final b = widget.sessionId != null && (_bill?.payments.isEmpty ?? true)
          ? await widget.api.generate(widget.sessionId!)
          : await widget.api.get(_bill?.id ?? widget.billId!);
      if (mounted) setState(() => _bill = b);
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    }
  }

  Future<void> _apply(Future<Bill> Function() f, String success) async {
    Bill? updated;
    final ok = await runAction(context, () async => updated = await f(), success: success);
    if (ok && mounted) setState(() => _bill = updated);
  }

  @override
  Widget build(BuildContext context) {
    final b = _bill;
    return Scaffold(
      appBar: AppBar(title: Text(b == null ? 'Bill' : 'Bill #${b.id} · Table ${b.tableNumber}')),
      body: b == null
          ? (_error == null ? const LoadingView() : ErrorView(message: _error!, onRetry: _load))
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: ListView(padding: const EdgeInsets.all(16), children: [
                  _Receipt(bill: b),
                  const SizedBox(height: 16),
                  ..._actions(b),
                ]),
              ),
            ),
    );
  }

  List<Widget> _actions(Bill b) {
    final noPayments = b.payments.isEmpty;
    return [
      if (b.open)
        FilledButton.icon(
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
          icon: const Icon(Icons.payments_outlined),
          label: Text('Take payment · ${Money.format(b.due)} due'),
          onPressed: () async {
            final p = await showDialog<_PaymentInput>(context: context, builder: (_) => _PaymentDialog(due: b.due));
            if (p == null) return;
            final full = p.amount == b.due;
            await _apply(
              () => widget.api.pay(b.id, p.method, p.amount, reference: p.reference),
              full ? 'Paid in full. Table ${b.tableNumber} is set to cleaning.' : 'Payment recorded',
            );
          },
        ),
      if (b.open && noPayments) ...[
        const SizedBox(height: 8),
        OutlinedButton.icon(
          icon: const Icon(Icons.refresh),
          label: const Text('Refresh bill (include newly served orders)'),
          onPressed: _load,
        ),
      ],
      if (widget.isAdmin && b.open && noPayments) ...[
        const SizedBox(height: 8),
        OutlinedButton.icon(
          icon: const Icon(Icons.percent),
          label: Text(b.discount > 0 ? 'Change discount' : 'Add discount'),
          onPressed: () async {
            final d = await showDialog<_DiscountInput>(context: context, builder: (_) => _DiscountDialog(subtotal: b.subtotal));
            if (d == null) return;
            await _apply(
              () => widget.api.discount(b.id, amountPaisa: d.amountPaisa, percent: d.percent, reason: d.reason),
              'Discount applied',
            );
          },
        ),
      ],
      if (widget.isAdmin && b.paid > 0) ...[
        const SizedBox(height: 8),
        TextButton.icon(
          icon: const Icon(Icons.undo),
          label: const Text('Refund'),
          onPressed: () async {
            final r = await showDialog<_PaymentInput>(
                context: context, builder: (_) => _PaymentDialog(due: b.paid, refund: true));
            if (r == null) return;
            await _apply(() => widget.api.refund(b.id, r.method, r.amount, r.reference!), 'Refund recorded');
          },
        ),
      ],
    ];
  }
}

class _Receipt extends StatelessWidget {
  const _Receipt({required this.bill});
  final Bill bill;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final b = bill;
    Widget row(String label, int paisa, {bool bold = false, bool negative = false}) {
      final style = bold ? theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800) : null;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          Expanded(child: Text(label, style: style)),
          Text('${negative ? '− ' : ''}${Money.format(paisa)}', style: style),
        ]),
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text(DateFormat.yMMMd().add_jm().format(b.generatedAt), style: theme.textTheme.bodySmall)),
            Chip(label: Text(b.status.label), visualDensity: VisualDensity.compact),
          ]),
          const Divider(),
          for (final l in b.lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(children: [
                Expanded(child: Text('${l.quantity} × ${l.name}')),
                Text(Money.format(l.totalPaisa)),
              ]),
            ),
          const Divider(),
          row('Subtotal', b.subtotal),
          if (b.discount > 0) row('Discount${b.discountReason != null ? ' (${b.discountReason})' : ''}', b.discount, negative: true),
          row(b.serviceLabel, b.serviceCharge),
          row(b.vatLabel, b.tax),
          const Divider(),
          row('Total', b.total, bold: true),
          if (b.paid > 0 || b.payments.isNotEmpty) ...[
            row('Paid', b.paid),
            if (b.open) row('Due', b.due, bold: true),
          ],
          if (b.payments.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text('Payments', style: theme.textTheme.titleSmall),
            for (final p in b.payments)
              Text(
                '${p.isRefund ? 'Refund' : p.method.label} · ${Money.format(p.amountPaisa)} · '
                '${DateFormat.jm().format(p.at)} · ${p.by}${p.reference != null && !p.isRefund ? ' · ${p.reference}' : ''}'
                '${p.isRefund && p.reference != null ? ' · ${p.reference!.replaceFirst('Refund: ', '')}' : ''}',
                style: theme.textTheme.bodySmall,
              ),
          ],
        ]),
      ),
    );
  }
}

class _PaymentInput {
  const _PaymentInput(this.method, this.amount, this.reference);
  final PaymentMethod method;
  final int amount;
  final String? reference;
}

/// Payment (or refund) entry. For cash it works out the change from what the guest handed over.
class _PaymentDialog extends StatefulWidget {
  const _PaymentDialog({required this.due, this.refund = false});
  final int due; // for refunds: the most that can be refunded
  final bool refund;

  @override
  State<_PaymentDialog> createState() => _PaymentDialogState();
}

class _PaymentDialogState extends State<_PaymentDialog> {
  var _method = PaymentMethod.cash;
  late final _amount = TextEditingController(text: widget.refund ? '' : Money.toApi(widget.due));
  final _received = TextEditingController();
  final _reference = TextEditingController();

  int? get _amountPaisa {
    final v = Money.tryParseInput(_amount.text.trim());
    return v == null || v <= 0 || v > widget.due ? null : v;
  }

  @override
  Widget build(BuildContext context) {
    final amount = _amountPaisa;
    final received = Money.tryParseInput(_received.text.trim());
    final change = amount != null && received != null ? received - amount : null;
    final needsReason = widget.refund && _reference.text.trim().isEmpty;

    return AlertDialog(
      title: Text(widget.refund ? 'Refund' : 'Take payment'),
      content: SizedBox(
        width: 380,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SegmentedButton<PaymentMethod>(
            segments: [
              for (final m in PaymentMethod.values) ButtonSegment(value: m, label: Text(m.label.split(' ').first)),
            ],
            selected: {_method},
            onSelectionChanged: (s) => setState(() => _method = s.first),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: widget.refund ? 'Refund amount' : 'Amount',
              prefixText: 'Rs. ',
              helperText: '${widget.refund ? 'Paid so far' : 'Due'}: ${Money.format(widget.due)}',
              errorText: _amount.text.isNotEmpty && amount == null
                  ? 'Enter an amount up to ${Money.format(widget.due)}'
                  : null,
            ),
            onChanged: (_) => setState(() {}),
          ),
          if (!widget.refund && _method == PaymentMethod.cash) ...[
            const SizedBox(height: 8),
            TextField(
              controller: _received,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: 'Cash received (optional)',
                prefixText: 'Rs. ',
                helperText: change != null && change >= 0 ? 'Change to give: ${Money.format(change)}' : null,
                errorText: change != null && change < 0 ? 'Less than the amount' : null,
              ),
              onChanged: (_) => setState(() {}),
            ),
          ],
          if (widget.refund || _method != PaymentMethod.cash) ...[
            const SizedBox(height: 8),
            TextField(
              controller: _reference,
              maxLength: widget.refund ? 100 : 120,
              decoration: InputDecoration(
                labelText: widget.refund ? 'Reason' : 'Reference (card slip / transaction id)',
              ),
              onChanged: (_) => setState(() {}),
            ),
          ],
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Back')),
        FilledButton(
          onPressed: amount == null || needsReason || (change != null && change < 0)
              ? null
              : () => Navigator.pop(
                    context,
                    _PaymentInput(_method, amount, _reference.text.trim().isEmpty ? null : _reference.text.trim()),
                  ),
          child: Text(widget.refund ? 'Refund' : 'Record payment'),
        ),
      ],
    );
  }
}

class _DiscountInput {
  const _DiscountInput({this.amountPaisa, this.percent, required this.reason});
  final int? amountPaisa;
  final String? percent;
  final String reason;
}

class _DiscountDialog extends StatefulWidget {
  const _DiscountDialog({required this.subtotal});
  final int subtotal;

  @override
  State<_DiscountDialog> createState() => _DiscountDialogState();
}

class _DiscountDialogState extends State<_DiscountDialog> {
  var _byPercent = true;
  final _value = TextEditingController();
  final _reason = TextEditingController();

  /// The discount in paisa, or null when the input is invalid.
  int? get _paisa {
    final v = Money.tryParseInput(_value.text.trim()); // percent also has at most 2 decimals
    if (v == null) return null;
    final paisa = _byPercent ? (widget.subtotal * v / 10000).round() : v;
    if (_byPercent && v > 10000) return null;
    return paisa > widget.subtotal ? null : paisa;
  }

  @override
  Widget build(BuildContext context) {
    final paisa = _paisa;
    return AlertDialog(
      title: const Text('Discount'),
      content: SizedBox(
        width: 360,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: true, label: Text('Percent')),
              ButtonSegment(value: false, label: Text('Amount')),
            ],
            selected: {_byPercent},
            onSelectionChanged: (s) => setState(() => _byPercent = s.first),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _value,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: _byPercent ? 'Percent of subtotal' : 'Amount',
              prefixText: _byPercent ? null : 'Rs. ',
              suffixText: _byPercent ? '%' : null,
              helperText: paisa != null ? 'Discount: ${Money.format(paisa)} (0 removes it)' : null,
              errorText: _value.text.isNotEmpty && paisa == null ? 'Not more than the subtotal' : null,
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _reason,
            maxLength: 300,
            decoration: const InputDecoration(labelText: 'Reason (shown on the bill)'),
            onChanged: (_) => setState(() {}),
          ),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Back')),
        FilledButton(
          onPressed: paisa == null || _reason.text.trim().isEmpty
              ? null
              : () => Navigator.pop(
                    context,
                    _byPercent
                        ? _DiscountInput(percent: _value.text.trim(), reason: _reason.text.trim())
                        : _DiscountInput(amountPaisa: paisa, reason: _reason.text.trim()),
                  ),
          child: const Text('Apply'),
        ),
      ],
    );
  }
}
