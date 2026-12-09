import 'package:equatable/equatable.dart';
import 'package:intl/intl.dart';

import '../../../core/api/api_client.dart';
import '../../../core/utils/money.dart';

/// What the dashboard is looking at: inclusive local dates plus optional category / dish.
class AnalyticsFilter extends Equatable {
  const AnalyticsFilter({required this.from, required this.to, this.categoryId, this.itemId});
  final DateTime from, to;
  final int? categoryId, itemId;

  int get days => to.difference(from).inDays + 1;

  /// Day points up to a month, weeks up to ~6 months, months beyond.
  String get granularity => days <= 31 ? 'day' : (days <= 186 ? 'week' : 'month');

  static final _day = DateFormat('yyyy-MM-dd');

  Map<String, dynamic> get query => {
    'from': _day.format(from),
    'to': _day.format(to),
    if (categoryId != null) 'category': categoryId,
    if (itemId != null) 'item': itemId,
  };

  AnalyticsFilter copyWith({DateTime? from, DateTime? to, int? Function()? categoryId, int? Function()? itemId}) =>
      AnalyticsFilter(
        from: from ?? this.from,
        to: to ?? this.to,
        categoryId: categoryId == null ? this.categoryId : categoryId(),
        itemId: itemId == null ? this.itemId : itemId(),
      );

  @override
  List<Object?> get props => [from, to, categoryId, itemId];
}

int _p(Object? v) => Money.parsePaisa(v as String);

class AnalyticsSummary {
  AnalyticsSummary.fromJson(Map<String, dynamic> j)
    : orders = j['orders'] as int,
      itemsSold = j['items_sold'] as int,
      revenue = _p(j['revenue']),
      ingredientCost = _p(j['ingredient_cost']),
      grossProfit = _p(j['gross_profit']),
      marginPct = j['gross_margin_pct'] == null ? null : double.parse(j['gross_margin_pct'] as String),
      avgOrder = j['avg_order_value'] == null ? null : _p(j['avg_order_value']),
      vegItems = (j['veg'] as Map)['items'] as int,
      vegRevenue = _p((j['veg'] as Map)['revenue']),
      nonVegItems = (j['non_veg'] as Map)['items'] as int,
      nonVegRevenue = _p((j['non_veg'] as Map)['revenue']),
      uncostedLines = j['uncosted_lines'] as int,
      discounts = _p(j['discounts']),
      refunds = _p(j['refunds']),
      wasteCost = _p(j['waste_cost']);

  final int orders, itemsSold, uncostedLines, vegItems, nonVegItems;
  final int revenue, ingredientCost, grossProfit, vegRevenue, nonVegRevenue, discounts, refunds, wasteCost; // paisa
  final int? avgOrder;
  final double? marginPct;
}

class TrendPoint {
  TrendPoint.fromJson(Map<String, dynamic> j)
    : period = DateTime.parse(j['period'] as String),
      orders = j['orders'] as int,
      revenue = _p(j['revenue']),
      grossProfit = _p(j['gross_profit']),
      wasteCost = _p(j['waste_cost']);
  final DateTime period;
  final int orders, revenue, grossProfit, wasteCost;
}

class DishStats {
  DishStats.fromJson(Map<String, dynamic> j)
    : id = j['menu_item_id'] as int,
      name = j['name'] as String,
      category = j['category_name'] as String,
      isVeg = j['is_vegetarian'] as bool,
      quantity = j['quantity'] as int,
      orders = j['orders'] as int,
      revenue = _p(j['revenue']),
      ingredientCost = _p(j['ingredient_cost']),
      grossProfit = _p(j['gross_profit']),
      uncostedLines = j['uncosted_lines'] as int;
  final int id, quantity, orders, revenue, ingredientCost, grossProfit, uncostedLines;
  final String name, category;
  final bool isVeg;
}

class CategoryStats {
  CategoryStats.fromJson(Map<String, dynamic> j)
    : name = j['category_name'] as String,
      quantity = j['quantity'] as int,
      vegQuantity = j['veg_quantity'] as int,
      revenue = _p(j['revenue']),
      grossProfit = _p(j['gross_profit']);
  final String name;
  final int quantity, vegQuantity, revenue, grossProfit;
}

class IngredientStats {
  IngredientStats.fromJson(Map<String, dynamic> j)
    : name = j['name'] as String,
      unit = j['unit'] as String,
      usedQty = j['used_qty'] as String,
      usedCost = _p(j['used_cost']),
      wastedQty = j['wasted_qty'] as String,
      wastedCost = _p(j['wasted_cost']);
  final String name, unit, usedQty, wastedQty;
  final int usedCost, wastedCost;
}

/// Everything one dashboard view needs, fetched together.
class AnalyticsReport {
  const AnalyticsReport(this.summary, this.trend, this.dishes, this.categories, this.ingredients);
  final AnalyticsSummary summary;
  final List<TrendPoint> trend;
  final List<DishStats> dishes; // best seller first
  final List<CategoryStats> categories;
  final List<IngredientStats> ingredients;
}

class AnalyticsApi {
  AnalyticsApi(this._api);
  final ApiClient _api;

  Future<dynamic> _get(String path, Map<String, dynamic> query) async =>
      (await _api.dio.get<dynamic>('/analytics/$path', queryParameters: query)).data;

  List<T> _list<T>(dynamic data, T Function(Map<String, dynamic>) f) => [
    for (final j in (data as List).cast<Map<String, dynamic>>()) f(j),
  ];

  Future<AnalyticsReport> report(AnalyticsFilter f) async {
    try {
      final q = f.query;
      final r = await Future.wait([
        _get('summary', q),
        _get('trend', {...q, 'granularity': f.granularity}),
        _get('items', q),
        _get('categories', q),
        _get('ingredients', q),
      ]);
      return AnalyticsReport(
        AnalyticsSummary.fromJson(r[0] as Map<String, dynamic>),
        _list(r[1], TrendPoint.fromJson),
        _list(r[2], DishStats.fromJson),
        _list(r[3], CategoryStats.fromJson),
        _list(r[4], IngredientStats.fromJson),
      );
    } catch (e) {
      throw ApiException.from(e);
    }
  }
}
