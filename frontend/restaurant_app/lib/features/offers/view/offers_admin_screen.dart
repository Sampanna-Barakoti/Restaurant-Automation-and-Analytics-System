import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/api/api_client.dart';
import '../../../shared/widgets/feedback.dart';
import '../../../shared/widgets/menu_widgets.dart';
import '../../../shared/widgets/state_views.dart';
import '../data/offers_api.dart';

/// Admin: write the offers customers see on the Home and Offers pages.
class OffersAdminScreen extends StatefulWidget {
  const OffersAdminScreen({super.key, required this.api});
  final OffersApi api;

  @override
  State<OffersAdminScreen> createState() => _OffersAdminScreenState();
}

class _OffersAdminScreenState extends State<OffersAdminScreen> {
  List<Offer>? _items;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final o = await widget.api.all();
      if (mounted) setState(() => _items = o);
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    }
  }

  Future<void> _edit([Offer? o]) async {
    final saved = await showDialog<bool>(context: context, builder: (_) => _OfferDialog(api: widget.api, offer: o));
    if (saved == true) _load();
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    final theme = Theme.of(context);
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _edit,
        icon: const Icon(Icons.add),
        label: const Text('Add offer'),
      ),
      body: items == null
          ? (_error == null ? const LoadingView() : ErrorView(message: _error!, onRetry: _load))
          : items.isEmpty
              ? const EmptyView(icon: Icons.local_offer_outlined, message: 'No offers yet. Customers see offers you add here')
              : ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 96), children: [
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text('Offers are shown to customers as information. They do not change prices or bills',
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                  ),
                  for (final o in items)
                    Opacity(
                      opacity: o.isActive ? 1 : 0.55,
                      child: Card(
                        margin: const EdgeInsets.only(bottom: 12),
                        child: ListTile(
                          leading: SizedBox(width: 56, height: 56, child: MenuImage(url: o.fullImageUrl, radius: 8)),
                          title: Text(o.isActive ? o.title : '${o.title} (off)'),
                          subtitle: Text([
                            if (o.badge != null) o.badge!,
                            if (o.startsOn != null) 'From ${o.startsOn}',
                            if (o.endsOn != null) 'Until ${o.endsOn}',
                          ].join(' · ')),
                          onTap: () => _edit(o),
                        ),
                      ),
                    ),
                ]),
    );
  }
}

class _OfferDialog extends StatefulWidget {
  const _OfferDialog({required this.api, this.offer});
  final OffersApi api;
  final Offer? offer;

  @override
  State<_OfferDialog> createState() => _OfferDialogState();
}

class _OfferDialogState extends State<_OfferDialog> {
  final _form = GlobalKey<FormState>();
  late final _title = TextEditingController(text: widget.offer?.title);
  late final _desc = TextEditingController(text: widget.offer?.description);
  late final _badge = TextEditingController(text: widget.offer?.badge);
  late String? _start = widget.offer?.startsOn;
  late String? _end = widget.offer?.endsOn;
  late var _active = widget.offer?.isActive ?? true;
  XFile? _image;

  String? _opt(TextEditingController c) => c.text.trim().isEmpty ? null : c.text.trim();
  String _fmt(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _pickDate(bool start) async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 3),
    );
    if (d != null) setState(() => start ? _start = _fmt(d) : _end = _fmt(d));
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final ok = await runAction(context, () async {
      final saved = await widget.api.save(id: widget.offer?.id, data: {
        'title': _title.text.trim(),
        'description': _opt(_desc),
        'badge': _opt(_badge),
        'starts_on': _start,
        'ends_on': _end,
        if (widget.offer != null) 'is_active': _active,
      });
      if (_image != null) await widget.api.uploadImage(saved.id, await _image!.readAsBytes(), _image!.name);
    }, success: 'Offer saved');
    if (ok && mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.offer == null ? 'Add offer' : 'Edit offer'),
      content: SizedBox(
        width: 420,
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              TextFormField(
                controller: _title,
                maxLength: 80,
                decoration: const InputDecoration(labelText: 'Title'),
                validator: (v) => (v ?? '').trim().isEmpty ? 'Required' : null,
              ),
              TextFormField(
                  controller: _badge, maxLength: 24, decoration: const InputDecoration(labelText: 'Badge, like Happy hour')),
              TextFormField(
                  controller: _desc, maxLines: 3, maxLength: 500, decoration: const InputDecoration(labelText: 'Details')),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: OutlinedButton(
                      onPressed: () => _pickDate(true), child: Text(_start == null ? 'Start date' : 'From $_start')),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                      onPressed: () => _pickDate(false), child: Text(_end == null ? 'End date' : 'Until $_end')),
                ),
              ]),
              if (_start != null || _end != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                      onPressed: () => setState(() => _start = _end = null), child: const Text('Clear dates')),
                ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () async {
                  final f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1600, imageQuality: 85);
                  if (f != null) setState(() => _image = f);
                },
                icon: const Icon(Icons.image_outlined),
                label: Text(_image != null
                    ? 'Photo: ${_image!.name}'
                    : widget.offer?.imageUrl != null
                        ? 'Change photo'
                        : 'Add photo'),
              ),
              if (widget.offer != null)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Show to customers'),
                  value: _active,
                  onChanged: (v) => setState(() => _active = v),
                ),
            ]),
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
