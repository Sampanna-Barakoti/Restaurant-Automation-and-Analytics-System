import 'package:equatable/equatable.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../menu/data/menu_api.dart';

class CartLine extends Equatable {
  const CartLine({required this.item, required this.quantity, this.note = ''});
  final MenuItem item;
  final int quantity;
  final String note;

  int get totalPaisa => item.pricePaisa * quantity;

  CartLine copyWith({int? quantity, String? note}) =>
      CartLine(item: item, quantity: quantity ?? this.quantity, note: note ?? this.note);

  @override
  List<Object?> get props => [item, quantity, note];
}

class CartState extends Equatable {
  const CartState({this.lines = const [], this.note = ''});
  final List<CartLine> lines;
  final String note;

  int get count => lines.fold(0, (n, l) => n + l.quantity);
  int get totalPaisa => lines.fold(0, (n, l) => n + l.totalPaisa);
  int quantityOf(int itemId) => lines.where((l) => l.item.id == itemId).firstOrNull?.quantity ?? 0;

  /// Request body for the API. Prices are not sent: the server uses its own.
  List<Map<String, dynamic>> toApiLines() => [
        for (final l in lines)
          {
            'menu_item_id': l.item.id,
            'quantity': l.quantity,
            'special_instructions': l.note.trim().isEmpty ? null : l.note.trim(),
          },
      ];

  @override
  List<Object?> get props => [lines, note];
}

class CartCubit extends Cubit<CartState> {
  CartCubit([List<CartLine> lines = const []]) : super(CartState(lines: lines));

  static const maxPerItem = 50; // matches the backend limit

  void add(MenuItem item) => setQuantity(item, state.quantityOf(item.id) + 1);

  void setQuantity(MenuItem item, int quantity) {
    final q = quantity.clamp(0, maxPerItem);
    final exists = state.lines.any((l) => l.item.id == item.id);
    final lines = q == 0
        ? state.lines.where((l) => l.item.id != item.id).toList()
        : exists
            ? [for (final l in state.lines) l.item.id == item.id ? l.copyWith(quantity: q) : l]
            : [...state.lines, CartLine(item: item, quantity: q)];
    emit(CartState(lines: lines, note: state.note));
  }

  void setLineNote(int itemId, String note) => emit(CartState(
        lines: [for (final l in state.lines) l.item.id == itemId ? l.copyWith(note: note) : l],
        note: state.note,
      ));

  void setNote(String note) => emit(CartState(lines: state.lines, note: note));

  void clear() => emit(const CartState());
}
