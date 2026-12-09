import 'package:equatable/equatable.dart';

import '../../../core/utils/money.dart';

/// "Goes well with": a dish the market basket model links to what is already in the cart.
class Suggestion extends Equatable {
  const Suggestion({required this.menuItemId, required this.name, required this.pricePaisa, required this.because});
  final int menuItemId;
  final String name;
  final int pricePaisa;
  final List<String> because; // dishes in the cart that point to this one

  factory Suggestion.fromJson(Map<String, dynamic> j) => Suggestion(
    menuItemId: j['menu_item_id'] as int,
    name: j['name'] as String,
    pricePaisa: Money.parsePaisa(j['price'] as String),
    because: List<String>.from(j['because'] as List),
  );

  @override
  List<Object?> get props => [menuItemId, name, pricePaisa, because];
}

/// Asks the server for dishes that go with these menu item ids. May fail or return nothing; suggestions are optional.
typedef SuggestFn = Future<List<Suggestion>> Function(List<int> itemIds);
