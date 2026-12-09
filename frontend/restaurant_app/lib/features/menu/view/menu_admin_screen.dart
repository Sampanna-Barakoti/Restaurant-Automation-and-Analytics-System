import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/utils/money.dart';
import '../../../shared/models/load_status.dart';
import '../../../shared/widgets/feedback.dart';
import '../../../shared/widgets/menu_widgets.dart';
import '../../../shared/widgets/state_views.dart';
import '../../inventory/view/recipe_editor.dart';
import '../bloc/menu_cubit.dart';
import '../data/menu_api.dart';

/// Admin menu manager: categories, dishes, prices, images, veg marking, availability.
class MenuAdminScreen extends StatelessWidget {
  const MenuAdminScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<MenuCubit>();
    return Scaffold(
      floatingActionButton: BlocBuilder<MenuCubit, MenuState>(
        buildWhen: (a, b) => a.categories.isEmpty != b.categories.isEmpty,
        builder: (context, state) => state.categories.isEmpty
            ? const SizedBox.shrink()
            : FloatingActionButton.extended(
                onPressed: () => _openItemForm(context),
                icon: const Icon(Icons.add),
                label: const Text('Add dish'),
              ),
      ),
      body: BlocBuilder<MenuCubit, MenuState>(
        builder: (context, state) {
          if (state.status == LoadStatus.loading) return const LoadingView(message: 'Loading menu…');
          if (state.status == LoadStatus.failure && state.items.isEmpty && state.categories.isEmpty) {
            return ErrorView(message: state.error!, onRetry: cubit.load);
          }
          final items = state.visibleItems;
          return RefreshIndicator(
            onRefresh: cubit.load,
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                  sliver: SliverToBoxAdapter(child: _Filters(state: state)),
                ),
                if (state.categories.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyView(
                      icon: Icons.menu_book_outlined,
                      message: 'Start by adding a menu category, for example "Momo" or "Drinks".',
                      action: FilledButton.icon(
                        onPressed: () => _openCategoryForm(context),
                        icon: const Icon(Icons.add),
                        label: const Text('Add category'),
                      ),
                    ),
                  )
                else if (items.isEmpty)
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: EmptyView(icon: Icons.search_off, message: 'No dishes match these filters.'),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                    sliver: SliverGrid.builder(
                      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent: 280,
                        mainAxisExtent: 270,
                        crossAxisSpacing: 12,
                        mainAxisSpacing: 12,
                      ),
                      itemCount: items.length,
                      itemBuilder: (_, i) => _ItemCard(
                        item: items[i],
                        category: state.category(items[i].categoryId),
                        onTap: () => _openItemForm(context, item: items[i]),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

void _openCategoryForm(BuildContext context, {MenuCategory? category}) => showDialog<void>(
      context: context,
      builder: (_) => BlocProvider.value(value: context.read<MenuCubit>(), child: _CategoryForm(category: category)),
    );

void _openItemForm(BuildContext context, {MenuItem? item}) => showDialog<void>(
      context: context,
      builder: (_) => BlocProvider.value(value: context.read<MenuCubit>(), child: _ItemForm(item: item)),
    );

class _Filters extends StatelessWidget {
  const _Filters({required this.state});
  final MenuState state;

  @override
  Widget build(BuildContext context) {
    final cubit = context.read<MenuCubit>();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
        SizedBox(
          width: 280,
          child: TextField(
            decoration: const InputDecoration(
                hintText: 'Search dishes', prefixIcon: Icon(Icons.search), isDense: true),
            onChanged: cubit.search,
          ),
        ),
        SegmentedButton<VegFilter>(
          segments: const [
            ButtonSegment(value: VegFilter.all, label: Text('All')),
            ButtonSegment(value: VegFilter.veg, label: Text('Veg')),
            ButtonSegment(value: VegFilter.nonVeg, label: Text('Non-veg')),
          ],
          selected: {state.veg},
          onSelectionChanged: (s) => cubit.filterVeg(s.first),
        ),
      ]),
      const SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 8, children: [
        ChoiceChip(
          label: const Text('All categories'),
          selected: state.categoryId == null,
          onSelected: (_) => cubit.filterCategory(null),
        ),
        for (final c in state.categories)
          InputChip(
            label: Text(c.isActive ? c.name : '${c.name} (hidden)'),
            selected: state.categoryId == c.id,
            onSelected: (_) => cubit.filterCategory(c.id),
            onDeleted: () => _openCategoryForm(context, category: c),
            deleteIcon: const Icon(Icons.edit, size: 16),
            deleteButtonTooltipMessage: 'Edit ${c.name}',
          ),
        ActionChip(
          avatar: const Icon(Icons.add, size: 18),
          label: const Text('Category'),
          onPressed: () => _openCategoryForm(context),
        ),
      ]),
    ]);
  }
}

class _ItemCard extends StatelessWidget {
  const _ItemCard({required this.item, required this.category, required this.onTap});
  final MenuItem item;
  final MenuCategory? category;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hidden = !item.isActive || !(category?.isActive ?? true);
    return Opacity(
      opacity: hidden ? 0.55 : 1,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            MenuImage(url: item.fullImageUrl, height: 130, radius: 0),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  VegBadge(isVeg: item.isVegetarian),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(item.name,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium),
                  ),
                ]),
                const SizedBox(height: 4),
                Text(category?.name ?? '', style: theme.textTheme.bodySmall),
                const SizedBox(height: 8),
                Row(children: [
                  Text(Money.format(item.pricePaisa),
                      style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  const Spacer(),
                  if (hidden)
                    const _Tag('Hidden')
                  else if (!item.isAvailable)
                    const _Tag('Sold out'),
                ]),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: scheme.errorContainer, borderRadius: BorderRadius.circular(12)),
      child: Text(text, style: TextStyle(color: scheme.onErrorContainer, fontSize: 12)),
    );
  }
}

class _CategoryForm extends StatefulWidget {
  const _CategoryForm({this.category});
  final MenuCategory? category;

  @override
  State<_CategoryForm> createState() => _CategoryFormState();
}

class _CategoryFormState extends State<_CategoryForm> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.category?.name ?? '');
  late final _description = TextEditingController(text: widget.category?.description ?? '');
  late final _order = TextEditingController(text: '${widget.category?.displayOrder ?? 0}');
  late bool _active = widget.category?.isActive ?? true;
  bool _saving = false;

  @override
  void dispose() {
    for (final c in [_name, _description, _order]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    final data = {
      'name': _name.text.trim(),
      'description': _description.text.trim().isEmpty ? null : _description.text.trim(),
      'display_order': int.parse(_order.text),
      if (widget.category != null) 'is_active': _active,
    };
    final ok = await runAction(context,
        () => context.read<MenuCubit>().saveCategory(id: widget.category?.id, data: data),
        success: 'Category saved');
    if (!mounted) return;
    ok ? Navigator.pop(context) : setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.category == null ? 'Add category' : 'Edit category'),
      content: SizedBox(
        width: 380,
        child: Form(
          key: _form,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextFormField(
              controller: _name,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Name'),
              validator: (v) => (v ?? '').trim().isEmpty ? 'Enter a name' : null,
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _description,
              decoration: const InputDecoration(labelText: 'Description (optional)'),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _order,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                  labelText: 'Display order', helperText: 'Lower numbers appear first on the menu'),
              validator: (v) => int.tryParse(v ?? '') == null ? 'Enter a number' : null,
            ),
            if (widget.category != null)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Show on menu'),
                subtitle: const Text('Hidden categories hide all their dishes'),
                value: _active,
                onChanged: (v) => setState(() => _active = v),
              ),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _saving ? null : _save, child: Text(_saving ? 'Saving…' : 'Save')),
      ],
    );
  }
}

class _ItemForm extends StatefulWidget {
  const _ItemForm({this.item});
  final MenuItem? item;

  @override
  State<_ItemForm> createState() => _ItemFormState();
}

class _ItemFormState extends State<_ItemForm> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.item?.name ?? '');
  late final _description = TextEditingController(text: widget.item?.description ?? '');
  late final _price =
      TextEditingController(text: widget.item == null ? '' : Money.toApi(widget.item!.pricePaisa));
  late final _prep = TextEditingController(text: widget.item?.prepTimeMinutes?.toString() ?? '');
  late int? _categoryId = widget.item?.categoryId;
  late bool _veg = widget.item?.isVegetarian ?? true;
  late bool _available = widget.item?.isAvailable ?? true;
  late bool _active = widget.item?.isActive ?? true;
  Uint8List? _image;
  String? _imageName;
  bool _saving = false;

  @override
  void dispose() {
    for (final c in [_name, _description, _price, _prep]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pickImage() async {
    final file = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1200, imageQuality: 85);
    if (file == null) return;
    final bytes = await file.readAsBytes();
    setState(() {
      _image = bytes;
      _imageName = file.name;
    });
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    final data = {
      'name': _name.text.trim(),
      'category_id': _categoryId,
      'description': _description.text.trim().isEmpty ? null : _description.text.trim(),
      'price': Money.toApi(Money.tryParseInput(_price.text)!),
      'is_vegetarian': _veg,
      'is_available': _available,
      'prep_time_minutes': int.tryParse(_prep.text),
      if (widget.item != null) 'is_active': _active,
    };
    final ok = await runAction(
      context,
      () => context.read<MenuCubit>().saveItem(id: widget.item?.id, data: data, image: _image, imageName: _imageName),
      success: 'Dish saved',
    );
    if (!mounted) return;
    ok ? Navigator.pop(context) : setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final categories = context.read<MenuCubit>().state.categories;
    return AlertDialog(
      title: Text(widget.item == null ? 'Add dish' : 'Edit ${widget.item!.name}'),
      content: SizedBox(
        width: 460,
        child: Form(
          key: _form,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                SizedBox(
                  width: 96,
                  height: 96,
                  child: _image != null
                      ? ClipRRect(borderRadius: BorderRadius.circular(8), child: Image.memory(_image!, fit: BoxFit.cover))
                      : MenuImage(url: widget.item?.fullImageUrl, width: 96, height: 96),
                ),
                const SizedBox(width: 16),
                OutlinedButton.icon(
                  onPressed: _saving ? null : _pickImage,
                  icon: const Icon(Icons.photo_library_outlined),
                  label: Text(_image != null || widget.item?.imageUrl != null ? 'Change photo' : 'Add photo'),
                ),
              ]),
              const SizedBox(height: 16),
              TextFormField(
                controller: _name,
                decoration: const InputDecoration(labelText: 'Dish name'),
                validator: (v) => (v ?? '').trim().isEmpty ? 'Enter a name' : null,
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<int>(
                initialValue: categories.any((c) => c.id == _categoryId) ? _categoryId : null,
                decoration: const InputDecoration(labelText: 'Category'),
                items: [for (final c in categories) DropdownMenuItem(value: c.id, child: Text(c.name))],
                onChanged: (v) => setState(() => _categoryId = v),
                validator: (v) => v == null ? 'Choose a category' : null,
              ),
              const SizedBox(height: 16),
              Row(children: [
                Expanded(
                  child: TextFormField(
                    controller: _price,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(labelText: 'Price', prefixText: 'Rs. '),
                    validator: (v) => Money.tryParseInput(v ?? '') == null ? 'Enter a price like 250 or 250.50' : null,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: TextFormField(
                    controller: _prep,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(labelText: 'Prep time (min, optional)'),
                    validator: (v) {
                      if ((v ?? '').isEmpty) return null;
                      final n = int.tryParse(v!);
                      return n == null || n <= 0 || n > 240 ? '1–240 minutes' : null;
                    },
                  ),
                ),
              ]),
              const SizedBox(height: 16),
              TextFormField(
                controller: _description,
                maxLines: 3,
                decoration: const InputDecoration(labelText: 'Description (optional)'),
              ),
              const SizedBox(height: 8),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(value: true, label: Text('Vegetarian'), icon: VegBadge(isVeg: true, size: 14)),
                  ButtonSegment(value: false, label: Text('Non-vegetarian'), icon: VegBadge(isVeg: false, size: 14)),
                ],
                selected: {_veg},
                onSelectionChanged: (s) => setState(() => _veg = s.first),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Available today'),
                subtitle: const Text('Turn off when sold out'),
                value: _available,
                onChanged: (v) => setState(() => _available = v),
              ),
              if (widget.item != null)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Show on menu'),
                  subtitle: const Text('Turn off to remove the dish (order history is kept)'),
                  value: _active,
                  onChanged: (v) => setState(() => _active = v),
                ),
            ]),
          ),
        ),
      ),
      actions: [
        if (widget.item != null)
          TextButton.icon(
            onPressed: _saving
                ? null
                : () => openRecipeEditor(context, menuItemId: widget.item!.id, dishName: widget.item!.name),
            icon: const Icon(Icons.receipt_long_outlined),
            label: const Text('Recipe'),
          ),
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _saving ? null : _save, child: Text(_saving ? 'Saving…' : 'Save')),
      ],
    );
  }
}
