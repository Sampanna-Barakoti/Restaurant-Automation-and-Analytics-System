import 'package:dio/dio.dart';

import '../../../core/api/api_client.dart';
import '../../../core/utils/money.dart';

int _p(Object? v) => Money.parsePaisa(v as String);
DateTime _d(Object? v) => DateTime.parse(v as String);
List<T> _list<T>(Object? data, T Function(Map<String, dynamic>) f) => [
  for (final j in (data as List).cast<Map<String, dynamic>>()) f(j),
];

/// One training attempt of any model. `metrics` is whatever that model recorded (see the backend modules).
class MlRun {
  MlRun.fromJson(Map<String, dynamic> j)
    : id = j['id'] as int,
      type = j['model_type'] as String,
      isDemo = j['data_source'] == 'demo',
      status = j['status'] as String,
      trainedAt = DateTime.parse(j['trained_at'] as String).toLocal(),
      nSamples = j['n_samples'] as int,
      metrics = (j['metrics'] as Map).cast<String, dynamic>(),
      notes = j['notes'] as String?;

  final int id, nSamples;
  final String type, status;
  final bool isDemo;
  final DateTime trainedAt;
  final Map<String, dynamic> metrics;
  final String? notes;

  bool get ok => status == 'success';

  /// What `nSamples` counts for this model.
  String get sampleUnit => switch (type) {
    'segmentation' => 'visits',
    'basket' => 'orders',
    _ => 'days of history',
  };
  double? num_(String key) => (metrics[key] as num?)?.toDouble();
}

/// Every result carries the run it came from, plus the newest attempt (which may have failed).
abstract class MlResult {
  MlResult(Map<String, dynamic> j)
    : run = j['run'] == null ? null : MlRun.fromJson(j['run'] as Map<String, dynamic>),
      lastAttempt = j['last_attempt'] == null ? null : MlRun.fromJson(j['last_attempt'] as Map<String, dynamic>);
  final MlRun? run, lastAttempt;
}

class Rule {
  Rule.fromJson(Map<String, dynamic> j)
    : antecedents = (j['antecedents'] as List).cast<String>(),
      consequents = (j['consequents'] as List).cast<String>(),
      support = (j['support'] as num).toDouble(),
      confidence = (j['confidence'] as num).toDouble(),
      lift = (j['lift'] as num).toDouble();
  final List<String> antecedents, consequents;
  final double support, confidence, lift;
}

class BasketResult extends MlResult {
  BasketResult.fromJson(super.j) : rules = _list(j['rules'], Rule.fromJson);
  final List<Rule> rules;
}

class DayMoney {
  DayMoney(this.day, this.value, [this.lower, this.upper]);
  final DateTime day;
  final int value; // paisa
  final int? lower, upper;
}

class SalesForecast extends MlResult {
  SalesForecast.fromJson(super.j)
    : history = _list(j['history'], (h) => DayMoney(_d(h['day']), _p(h['value']))),
      forecast = _list(
        j['forecast'],
        (f) => DayMoney(_d(f['day']), _p(f['predicted']), _p(f['lower']), _p(f['upper'])),
      );
  final List<DayMoney> history, forecast;
}

class IngredientNeed {
  IngredientNeed.fromJson(Map<String, dynamic> j)
    : name = j['name'] as String,
      unit = j['unit'] as String,
      currentStock = j['current_stock'] as String,
      needed = j['needed'] as String,
      shortfall = j['shortfall'] as String,
      runsShortOn = j['runs_short_on'] == null ? null : _d(j['runs_short_on']);
  final String name, unit, currentStock, needed, shortfall; // quantities as fixed-decimal strings
  final DateTime? runsShortOn;
}

class IngredientForecast extends MlResult {
  IngredientForecast.fromJson(super.j) : items = _list(j['items'], IngredientNeed.fromJson);
  final List<IngredientNeed> items; // shortages first
}

class Segment {
  Segment.fromJson(Map<String, dynamic> j)
    : label = j['label'] as String,
      visits = j['visits'] as int,
      sharePct = (j['share_pct'] as num).toDouble(),
      avgSpend = _p(j['avg_spend']),
      avgPortions = (j['avg_portions'] as num).toDouble(),
      mainSlot = j['main_slot'] as String,
      mainSlotPct = (j['main_slot_pct'] as num).toDouble(),
      vegSharePct = (j['veg_share_pct'] as num).toDouble(),
      avgMinutes = (j['avg_minutes'] as num).toDouble();
  final String label, mainSlot;
  final int visits, avgSpend;
  final double sharePct, avgPortions, mainSlotPct, vegSharePct, avgMinutes;
}

class Segmentation extends MlResult {
  Segmentation.fromJson(super.j)
    : structure = j['structure'] as String?,
      segments = _list(j['segments'], Segment.fromJson);
  final String? structure;
  final List<Segment> segments;
}

/// Admin-only ML results and the buttons that retrain each model.
class InsightsApi {
  InsightsApi(this._api);
  final ApiClient _api;

  Future<T> _get<T>(String path, T Function(Map<String, dynamic>) f) async {
    try {
      return f((await _api.dio.get<Map<String, dynamic>>(path)).data!);
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  /// Training reads the whole history, so allow far longer than a normal request.
  Future<MlRun> _train(String path) async {
    try {
      final res = await _api.dio.post<Map<String, dynamic>>(
        path,
        options: Options(receiveTimeout: const Duration(minutes: 5)),
      );
      return MlRun.fromJson(res.data!);
    } catch (e) {
      throw ApiException.from(e);
    }
  }

  Future<BasketResult> basket() => _get('/ml/basket', BasketResult.fromJson);
  Future<SalesForecast> salesForecast() => _get('/ml/sales-forecast', SalesForecast.fromJson);
  Future<IngredientForecast> ingredientForecast() => _get('/ml/ingredient-forecast', IngredientForecast.fromJson);
  Future<Segmentation> segmentation() => _get('/ml/segmentation', Segmentation.fromJson);

  Future<MlRun> trainBasket() => _train('/ml/basket/train');
  Future<MlRun> trainSalesForecast() => _train('/ml/sales-forecast/train');
  Future<MlRun> trainIngredientForecast() => _train('/ml/ingredient-forecast/train');
  Future<MlRun> trainSegmentation() => _train('/ml/segmentation/train');
}
