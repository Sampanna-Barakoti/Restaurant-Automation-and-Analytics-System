import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurant_app/core/api/api_client.dart';
import 'package:restaurant_app/features/analytics/data/insights_api.dart';
import 'package:restaurant_app/features/analytics/view/analytics_home.dart';
import 'package:restaurant_app/features/analytics/view/insights_screen.dart';

import 'analytics_test.dart' show FakeAnalyticsApi;
import 'menu_test.dart' show FakeMenuApi;
import 'tables_and_staff_test.dart' show pumpWithAuth;

Map<String, dynamic> runJson(
  String type, {
  String status = 'success',
  bool demo = true,
  Map<String, dynamic> metrics = const {},
  String? notes,
  int id = 1,
  int samples = 180,
}) => {
  'id': id,
  'model_type': type,
  'version': 'v$id',
  'data_source': demo ? 'demo' : 'real',
  'status': status,
  'trained_at': '2026-03-07T08:30:00Z',
  'train_from': '2025-09-08',
  'train_to': '2026-03-06',
  'n_samples': samples,
  'metrics': metrics,
  'params': <String, dynamic>{},
  'is_active': status == 'success',
  'notes': notes,
};

const _forecastMetrics = {'model_mae': 4230.0, 'baseline_mae': 6716.0, 'method': 'model', 'improvement_pct': 37.0};

SalesForecast salesForecast({Map<String, dynamic>? metrics}) => SalesForecast.fromJson({
  'run': runJson('sales_forecast', metrics: metrics ?? _forecastMetrics),
  'last_attempt': runJson('sales_forecast', metrics: metrics ?? _forecastMetrics),
  'history': [
    for (var i = 0; i < 28; i++)
      {'day': DateTime(2026, 2, 7 + i).toIso8601String().substring(0, 10), 'value': '${30000 + i * 100}.00'},
  ],
  'forecast': [
    for (var i = 0; i < 7; i++)
      {
        'day': DateTime(2026, 3, 7 + i).toIso8601String().substring(0, 10),
        'predicted': '33000.00',
        'lower': '28000.50',
        'upper': '38000.00',
      },
  ],
});

IngredientForecast ingredientForecast() => IngredientForecast.fromJson({
  'run': runJson('ingredient_forecast', metrics: {..._forecastMetrics, 'model_mae': 2.47, 'baseline_mae': 3.29}),
  'last_attempt': null,
  'items': [
    {
      'ingredient_id': 1,
      'name': 'Chicken',
      'unit': 'g',
      'current_stock': '2000.000',
      'needed': '9500.000',
      'daily': <dynamic>[],
      'runs_short_on': '2026-03-09',
      'shortfall': '7500.000',
    },
    {
      'ingredient_id': 2,
      'name': 'Rice',
      'unit': 'g',
      'current_stock': '50000.000',
      'needed': '8000.000',
      'daily': <dynamic>[],
      'runs_short_on': null,
      'shortfall': '0.000',
    },
  ],
});

BasketResult basket() => BasketResult.fromJson({
  'run': runJson('basket', metrics: {'baskets': 7794, 'multi_item_baskets': 5000, 'rules': 180, 'max_lift': 5.5}),
  'last_attempt': null,
  'rules': [
    {
      'antecedents': ['Paneer Tikka'],
      'consequents': ['Gulab Jamun'],
      'support': 0.031,
      'confidence': 0.62,
      'lift': 5.5,
    },
    {
      'antecedents': ['Dal Bhat', 'Lassi'],
      'consequents': ['Juju Dhau'],
      'support': 0.05,
      'confidence': 0.4,
      'lift': 2.25,
    },
  ],
});

Segmentation segmentation({String structure = 'moderate'}) => Segmentation.fromJson({
  'run': runJson('segmentation', samples: 7794, metrics: {'k': 2, 'visits': 7794, 'silhouette': 0.386}),
  'last_attempt': null,
  'structure': structure,
  'segments': [
    {
      'id': 1,
      'label': 'Mixed times, small orders, low spend',
      'visits': 5200,
      'share_pct': 66.7,
      'avg_spend': '607.00',
      'avg_portions': 3.0,
      'avg_hour': 15.0,
      'main_slot': 'Dinner',
      'main_slot_pct': 40.0,
      'veg_share_pct': 30.0,
      'avg_minutes': 45.0,
    },
  ],
});

class FakeInsightsApi implements InsightsApi {
  FakeInsightsApi({this.sales, this.ingredients, this.rules, this.groups, this.fail = false});
  SalesForecast? sales;
  IngredientForecast? ingredients;
  BasketResult? rules;
  Segmentation? groups;
  bool fail;
  final trained = <String>[];
  MlRun Function(String type) onTrain = (t) => MlRun.fromJson(runJson(t));

  SalesForecast get _emptySales =>
      SalesForecast.fromJson({'run': null, 'last_attempt': null, 'history': [], 'forecast': []});

  @override
  Future<SalesForecast> salesForecast() async => fail ? throw ApiException('down') : sales ?? _emptySales;
  @override
  Future<IngredientForecast> ingredientForecast() async =>
      ingredients ?? IngredientForecast.fromJson({'run': null, 'last_attempt': null, 'items': []});
  @override
  Future<BasketResult> basket() async =>
      rules ?? BasketResult.fromJson({'run': null, 'last_attempt': null, 'rules': []});
  @override
  Future<Segmentation> segmentation() async =>
      groups ?? Segmentation.fromJson({'run': null, 'last_attempt': null, 'structure': null, 'segments': []});

  Future<MlRun> _train(String t) async {
    trained.add(t);
    return onTrain(t);
  }

  @override
  Future<MlRun> trainBasket() => _train('basket');
  @override
  Future<MlRun> trainSalesForecast() => _train('sales_forecast');
  @override
  Future<MlRun> trainIngredientForecast() => _train('ingredient_forecast');
  @override
  Future<MlRun> trainSegmentation() => _train('segmentation');
}

/// A tall window, so the lazily built list has every card on screen.
Future<void> pumpInsights(WidgetTester tester, FakeInsightsApi api) async {
  await pumpWithAuth(tester, Scaffold(body: InsightsScreen(api: api)));
  tester.view.physicalSize = const Size(1200, 4000);
  await tester.pumpAndSettle();
}

void main() {
  test('results parse the way the backend sends them', () {
    final s = salesForecast();
    expect(s.run!.isDemo, isTrue);
    expect(s.run!.num_('model_mae'), 4230.0);
    expect((s.history.length, s.forecast.length), (28, 7));
    expect((s.forecast.first.value, s.forecast.first.lower, s.forecast.first.upper), (3300000, 2800050, 3800000));
    expect(ingredientForecast().items.first.runsShortOn, DateTime(2026, 3, 9));
    expect(ingredientForecast().items.last.runsShortOn, isNull);
    expect(basket().rules.first.antecedents, ['Paneer Tikka']);
    expect(segmentation().segments.single.avgSpend, 60700);
    expect(MlRun.fromJson(runJson('basket')).sampleUnit, 'orders');
  });

  testWidgets('every model shows its results, source and how it was tested', (tester) async {
    await pumpInsights(
      tester,
      FakeInsightsApi(
        sales: salesForecast(),
        ingredients: ingredientForecast(),
        rules: basket(),
        groups: segmentation(),
      ),
    );

    expect(find.text('DEMO DATA'), findsNWidgets(4));
    expect(find.text('Retrain'), findsNWidgets(4));
    expect(find.textContaining('Trained 7 Mar 2026'), findsWidgets);

    // Forecast: method and error against the baseline, as the server recorded them.
    expect(find.textContaining('random forest model, 37.0% less error'), findsNWidgets(2)); // sales and ingredients
    expect(
      find.textContaining('Typical daily error: Rs. 4,230.00 (the simple baseline: Rs. 6,716.00)'),
      findsOneWidget,
    );
    expect(find.text('Rs. 33,000.00'), findsWidgets);
    expect(find.text('Rs. 28,000.50 – Rs. 38,000.00'), findsWidgets);
    expect(find.text('Actual sales'), findsOneWidget);

    // Ingredient list says what it does not know.
    expect(find.text('1 ingredient(s) are forecast to run short. Shortages are listed first.'), findsOneWidget);
    expect(find.text('Yes, Mon 9 Mar'), findsOneWidget);
    expect(find.text('7500 g'), findsOneWidget);
    expect(find.textContaining('Open purchase orders are not counted'), findsOneWidget);

    // Rules.
    expect(find.text('Dal Bhat + Lassi'), findsOneWidget);
    expect(find.text('62%'), findsOneWidget);
    expect(find.text('5.5×'), findsOneWidget);
    expect(find.textContaining('Strongest 2 of 2 rules'), findsOneWidget);

    // Groups are visits, never people.
    expect(find.text('Mixed times, small orders, low spend'), findsOneWidget);
    expect(find.textContaining('groups of table visits, not of people'), findsOneWidget);
    expect(find.textContaining('moderately separated'), findsOneWidget);
  });

  testWidgets('a forecast that did not beat the baseline says the baseline is used', (tester) async {
    await pumpInsights(
      tester,
      FakeInsightsApi(
        sales: salesForecast(
          metrics: {'model_mae': 700.0, 'baseline_mae': 500.0, 'method': 'baseline', 'improvement_pct': -40.0},
        ),
      ),
    );
    expect(find.textContaining('"same weekday last week". The model did not beat it'), findsOneWidget);
    expect(find.textContaining('Typical daily error: Rs. 500.00 (the model: Rs. 700.00)'), findsOneWidget);
    expect(find.textContaining('random forest'), findsNothing);
  });

  testWidgets('weak group structure is flagged as a warning, not presented as customer types', (tester) async {
    await pumpInsights(
      tester,
      FakeInsightsApi(groups: segmentation(structure: 'weak: the groups overlap heavily, treat them as a convenience')),
    );
    expect(find.textContaining('Weak separation: the groups overlap heavily'), findsOneWidget);
    expect(find.byIcon(Icons.warning_amber), findsOneWidget);
  });

  testWidgets('untrained models offer Train; training reloads the results and reports the outcome', (tester) async {
    final api = FakeInsightsApi();
    await pumpInsights(tester, api);
    expect(find.text('Train'), findsNWidgets(4));
    expect(find.textContaining('Not trained yet'), findsNWidgets(4));
    expect(find.text('DEMO DATA'), findsNothing);

    api.rules = basket(); // what the server will hold after training
    await tester.tap(find.text('Train').first); // the first card is the sales forecast
    await tester.pumpAndSettle();
    expect(api.trained, ['sales_forecast']);
    expect(find.textContaining('trained on 180 days of history'), findsOneWidget);
    // The fake still holds no sales results, so that card stays untrained; now train the basket card.
    expect(find.text('Retrain'), findsNothing);
    await tester.tap(find.text('Train').at(2));
    await tester.pumpAndSettle();
    expect(api.trained, ['sales_forecast', 'basket']);
    expect(find.text('Retrain'), findsOneWidget);
    expect(find.text('Paneer Tikka'), findsOneWidget);
  });

  testWidgets('training that lacks data explains why and keeps the old results', (tester) async {
    final api = FakeInsightsApi(rules: basket())
      ..onTrain = ((t) => MlRun.fromJson(
        runJson(
          t,
          status: 'insufficient_data',
          id: 2,
          notes: 'Needs at least 100 orders with two or more dishes; found 12.',
        ),
      ));
    await pumpInsights(tester, api);
    await tester.tap(find.text('Retrain'));
    await tester.pump(); // not pumpAndSettle: that would run past the snackbar's lifetime
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      find.textContaining('Needs at least 100 orders with two or more dishes; found 12. Previous results are kept.'),
      findsOneWidget,
    );
    expect(find.text('Paneer Tikka'), findsOneWidget);
  });

  testWidgets('a failed load shows the error with a retry', (tester) async {
    final api = FakeInsightsApi(fail: true);
    await pumpInsights(tester, api);
    expect(find.text('down'), findsOneWidget);
    api.fail = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('down'), findsNothing);
  });

  testWidgets('a newer failed attempt is shown beside the results still in use', (tester) async {
    final good = runJson('basket', metrics: {'baskets': 10, 'multi_item_baskets': 10, 'rules': 1, 'max_lift': 2.0});
    final api = FakeInsightsApi(
      rules: BasketResult.fromJson({
        'run': good,
        'last_attempt': runJson('basket', status: 'failed', id: 2, notes: 'ValueError: boom'),
        'rules': [
          {
            'antecedents': ['A'],
            'consequents': ['B'],
            'support': 0.1,
            'confidence': 0.5,
            'lift': 2.0,
          },
        ],
      }),
    );
    await pumpInsights(tester, api);
    expect(find.textContaining('Last attempt: failed. ValueError: boom'), findsOneWidget);
    expect(find.text('A'), findsOneWidget);
  });

  testWidgets('fits a phone', (tester) async {
    await pumpInsights(
      tester,
      FakeInsightsApi(
        sales: salesForecast(),
        ingredients: ingredientForecast(),
        rules: basket(),
        groups: segmentation(),
      ),
    );
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    for (var i = 0; i < 6; i++) {
      await tester.drag(find.byType(ListView).first, const Offset(0, -800));
      await tester.pumpAndSettle();
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('Analytics has Dashboard and Insights tabs that keep their state', (tester) async {
    final analytics = FakeAnalyticsApi();
    final insights = FakeInsightsApi(rules: basket());
    await pumpWithAuth(
      tester,
      Scaffold(
        body: AnalyticsHome(api: analytics, menu: FakeMenuApi(), insights: insights),
      ),
    );
    expect(find.text('Rs. 870.00'), findsOneWidget); // dashboard first
    await tester.tap(find.text('Insights'));
    await tester.pumpAndSettle();
    expect(find.text('Dishes ordered together'), findsOneWidget);
    await tester.tap(find.text('Dashboard'));
    await tester.pumpAndSettle();
    expect(analytics.asked, hasLength(1)); // came back without refetching
  });
}
