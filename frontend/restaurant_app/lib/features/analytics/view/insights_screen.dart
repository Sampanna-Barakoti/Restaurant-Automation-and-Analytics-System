import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/api/api_client.dart';
import '../../../core/utils/money.dart';
import '../../../core/utils/quantity.dart';
import '../../../shared/widgets/feedback.dart';
import '../../../shared/widgets/state_views.dart';
import '../data/insights_api.dart';
import 'analytics_screen.dart' show InfoCard, LegendDot, dataTable, profitColor, revenueColor;

/// Admin "Insights": what each machine-learning model last learned, how well it did, and a button to retrain it.
/// Everything shown is computed by the server and labelled with the run it came from; nothing is calculated here.
class InsightsScreen extends StatelessWidget {
  const InsightsScreen({super.key, required this.api});
  final InsightsApi api;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.all(16),
    children: [
      Text(
        'Models learn only from completed orders and only when you press Train. '
        'Figures are estimates from past sales, not guarantees.',
        style: Theme.of(context).textTheme.bodyMedium,
      ),
      const SizedBox(height: 16),
      _ModelCard<SalesForecast>(
        title: 'Sales forecast',
        note: 'Expected sales for the next 7 days, with a likely range.',
        load: api.salesForecast,
        train: api.trainSalesForecast,
        facts: (r) => _forecastFacts(r, (v) => Money.format((v * 100).round()), 'Typical daily error'),
        body: (d) => _SalesForecastBody(d),
      ),
      const SizedBox(height: 16),
      _ModelCard<IngredientForecast>(
        title: 'Ingredient demand',
        note: 'Forecast use over the next 7 days against what is in stock now.',
        load: api.ingredientForecast,
        train: api.trainIngredientForecast,
        facts: (r) => _forecastFacts(r, (v) => '${v.toStringAsFixed(2)} portions', 'Typical error per dish per day'),
        body: (d) => _IngredientBody(d),
      ),
      const SizedBox(height: 16),
      _ModelCard<BasketResult>(
        title: 'Dishes ordered together',
        note: 'Market basket analysis. These rules power "Goes well with" for customers and waiters.',
        load: api.basket,
        train: api.trainBasket,
        facts: (r) => [
          if (r.metrics['baskets'] != null)
            '${r.metrics['baskets']} orders analysed (${r.metrics['multi_item_baskets']} with two or more dishes)',
          if (r.metrics['rules'] != null) '${r.metrics['rules']} rules found, strongest lift ${r.metrics['max_lift']}',
        ],
        body: (d) => _RulesBody(d),
      ),
      const SizedBox(height: 16),
      _ModelCard<Segmentation>(
        title: 'Visit groups',
        note: 'Table visits grouped by spend, size, time of day and time at the table.',
        load: api.segmentation,
        train: api.trainSegmentation,
        facts: (r) => [
          if (r.metrics['k'] != null) '${r.metrics['k']} groups from ${r.metrics['visits']} paid visits',
          if (r.metrics['silhouette'] != null) 'Separation score (silhouette): ${r.metrics['silhouette']}',
        ],
        body: (d) => _SegmentsBody(d),
      ),
    ],
  );
}

/// Lines describing a forecast run: which method was used and how it scored against the simple baseline.
List<String> _forecastFacts(MlRun r, String Function(double) err, String errLabel) {
  final model = r.num_('model_mae'), base = r.num_('baseline_mae');
  if (model == null || base == null) return const [];
  final usedModel = r.metrics['method'] == 'model';
  return [
    usedModel
        ? 'Method: random forest model, ${r.metrics['improvement_pct']}% less error than '
              '"same weekday last week" on the last 28 days.'
        : 'Method: "same weekday last week". The model did not beat it on the last 28 days, so it is not used.',
    '$errLabel: ${err(usedModel ? model : base)}'
        '${usedModel ? ' (the simple baseline: ${err(base)})' : ' (the model: ${err(model)})'}',
    'Tested on the last 28 days of history, which the model never saw while learning.',
  ];
}

/// One model: loads its results, shows where they came from, and retrains on request.
class _ModelCard<T extends MlResult> extends StatefulWidget {
  const _ModelCard({
    required this.title,
    required this.note,
    required this.load,
    required this.train,
    required this.facts,
    required this.body,
  });
  final String title, note;
  final Future<T> Function() load;
  final Future<MlRun> Function() train;
  final List<String> Function(MlRun) facts;
  final Widget Function(T) body;

  @override
  State<_ModelCard<T>> createState() => _ModelCardState<T>();
}

class _ModelCardState<T extends MlResult> extends State<_ModelCard<T>> {
  T? _data;
  String? _error;
  var _training = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final d = await widget.load();
      if (mounted) setState(() => _data = d);
    } catch (e) {
      if (mounted) setState(() => _error = ApiException.from(e).message);
    }
  }

  Future<void> _train() async {
    setState(() => _training = true);
    MlRun? run;
    final ok = await runAction(context, () async => run = await widget.train());
    if (!mounted) return;
    setState(() => _training = false);
    if (!ok) return;
    final r = run!;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          r.ok
              ? '${widget.title}: trained on ${r.nSamples} ${r.sampleUnit}.'
              : '${widget.title}: ${(r.notes ?? r.status).replaceFirst(RegExp(r'\.$'), '')}. Previous results are kept.',
        ),
      ),
    );
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    final run = d?.run;
    final last = d?.lastAttempt;
    final t = Theme.of(context).textTheme;
    final failedSince = last != null && !last.ok && last.id != run?.id;
    return InfoCard(
      title: widget.title,
      note: widget.note,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.tonalIcon(
                onPressed: _training ? null : _train,
                icon: _training
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.model_training),
                label: Text(_training ? 'Training…' : (run == null ? 'Train' : 'Retrain')),
              ),
              if (run != null) ...[
                if (run.isDemo)
                  const Chip(
                    avatar: Icon(Icons.science_outlined, size: 16),
                    label: Text('DEMO DATA'),
                    visualDensity: VisualDensity.compact,
                  ),
                Text(
                  'Trained ${DateFormat('d MMM y, HH:mm').format(run.trainedAt)} · ${run.nSamples} ${run.sampleUnit}',
                  style: t.bodySmall,
                ),
              ],
            ],
          ),
          if (run != null)
            for (final f in widget.facts(run)) Padding(padding: const EdgeInsets.only(top: 4), child: Text(f)),
          if (failedSince)
            _Notice(Icons.warning_amber, 'Last attempt: ${last.status.replaceAll('_', ' ')}. ${last.notes ?? ''}'),
          const SizedBox(height: 12),
          if (_error != null)
            ErrorView(message: _error!, onRetry: _load)
          else if (d == null)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (run == null)
            const Text('Not trained yet. Press Train to build this from your sales history.')
          else
            widget.body(d),
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice(this.icon, this.text);
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 18),
        const SizedBox(width: 8),
        Expanded(child: Text(text)),
      ],
    ),
  );
}

// ---------------------------------------------------------------- sales forecast

class _SalesForecastBody extends StatelessWidget {
  const _SalesForecastBody(this.d);
  final SalesForecast d;

  @override
  Widget build(BuildContext context) {
    if (d.forecast.isEmpty) return const Text('No forecast stored for this run.');
    final day = DateFormat.MMMd(), weekday = DateFormat('EEE d MMM');
    final all = [...d.history, ...d.forecast];
    final h = d.history.length;
    final muted = Theme.of(context).textTheme.bodySmall;
    final top = all.map((p) => math.max(p.upper ?? 0, p.value)).fold(0, math.max) / 100;
    final step = math.max(1, (all.length / 6).ceil());
    LineChartBarData line(List<FlSpot> spots, Color color, {bool dashed = false}) => LineChartBarData(
      spots: spots,
      color: color,
      barWidth: 2,
      dashArray: dashed ? [6, 4] : null,
      dotData: FlDotData(show: !dashed || spots.length <= 8),
    );
    LineChartBarData hidden(List<FlSpot> spots) =>
        LineChartBarData(spots: spots, color: Colors.transparent, barWidth: 0, dotData: const FlDotData(show: false));
    List<FlSpot> spots(List<DayMoney> ps, int from, int Function(DayMoney) v) => [
      for (var i = 0; i < ps.length; i++) FlSpot((from + i).toDouble(), v(ps[i]) / 100),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 16,
          children: [
            LegendDot(revenueColor, 'Actual sales'),
            LegendDot(profitColor, 'Forecast'),
            LegendDot(profitColor.withValues(alpha: 0.25), 'Likely range'),
          ],
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 240,
          child: LineChart(
            LineChartData(
              minY: 0,
              maxY: top * 1.1,
              gridData: const FlGridData(drawVerticalLine: false),
              borderData: FlBorderData(show: false),
              titlesData: FlTitlesData(
                topTitles: const AxisTitles(),
                rightTitles: const AxisTitles(),
                leftTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    reservedSize: 48,
                    getTitlesWidget: (v, meta) => SideTitleWidget(
                      meta: meta,
                      child: Text(NumberFormat.compact(locale: 'en_IN').format(v), style: muted),
                    ),
                  ),
                ),
                bottomTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    interval: step.toDouble(),
                    getTitlesWidget: (v, meta) {
                      final i = v.round();
                      if (v != i || i < 0 || i >= all.length) return const SizedBox.shrink();
                      return SideTitleWidget(
                        meta: meta,
                        child: Text(day.format(all[i].day), style: muted),
                      );
                    },
                  ),
                ),
              ),
              lineTouchData: LineTouchData(
                touchTooltipData: LineTouchTooltipData(
                  getTooltipItems: (touched) => [
                    for (final s in touched)
                      s.barIndex > 1
                          ? null
                          : LineTooltipItem(
                              '${weekday.format(all[s.x.toInt()].day)}\n${s.barIndex == 0 ? 'Actual' : 'Forecast'}: '
                              '${Money.format((s.y * 100).round())}',
                              TextStyle(color: s.bar.color, fontWeight: FontWeight.w600),
                            ),
                  ],
                ),
              ),
              lineBarsData: [
                line(spots(d.history, 0, (p) => p.value), revenueColor),
                line(spots(d.forecast, h, (p) => p.value), profitColor, dashed: true),
                hidden(spots(d.forecast, h, (p) => p.lower!)),
                hidden(spots(d.forecast, h, (p) => p.upper!)),
              ],
              betweenBarsData: [BetweenBarsData(fromIndex: 2, toIndex: 3, color: profitColor.withValues(alpha: 0.2))],
            ),
          ),
        ),
        const SizedBox(height: 12),
        dataTable(
          ['Day', 'Forecast', 'Likely range'],
          [
            for (final f in d.forecast)
              [weekday.format(f.day), Money.format(f.value), '${Money.format(f.lower!)} – ${Money.format(f.upper!)}'],
          ],
        ),
        const SizedBox(height: 8),
        Text(
          'The range covers about 80% of the days in the test period. Sales means before discount, service charge and VAT.',
          style: muted,
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- ingredients

class _IngredientBody extends StatelessWidget {
  const _IngredientBody(this.d);
  final IngredientForecast d;

  @override
  Widget build(BuildContext context) {
    if (d.items.isEmpty) return const Text('No ingredient needs were forecast (no dish with a recipe is selling).');
    final day = DateFormat('EEE d MMM');
    final short = d.items.where((i) => i.runsShortOn != null).length;
    String q(String v, String u) => '${formatQty(v)} $u';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Notice(
          short == 0 ? Icons.check_circle_outline : Icons.warning_amber,
          short == 0
              ? 'Current stock covers the forecast for every ingredient.'
              : '$short ingredient(s) are forecast to run short. Shortages are listed first.',
        ),
        const SizedBox(height: 8),
        dataTable(
          ['Ingredient', 'In stock', 'Needed (7 days)', 'Runs short', 'Short by'],
          [
            for (final i in d.items)
              [
                i.name,
                q(i.currentStock, i.unit),
                q(i.needed, i.unit),
                i.runsShortOn == null ? 'No' : 'Yes, ${day.format(i.runsShortOn!)}',
                i.runsShortOn == null ? '–' : q(i.shortfall, i.unit),
              ],
          ],
        ),
        const SizedBox(height: 8),
        Text(
          'Open purchase orders are not counted, so check Purchasing before ordering more. '
          'Only dishes with a recipe and sales in the last 4 weeks are included.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- basket rules

class _RulesBody extends StatelessWidget {
  const _RulesBody(this.d);
  final BasketResult d;
  static const shown = 20;

  @override
  Widget build(BuildContext context) {
    if (d.rules.isEmpty) return const Text('No dish pairs were ordered together often enough to form a rule.');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        dataTable(
          ['If the order has', 'it often also has', 'Confidence', 'Lift', 'Support'],
          [
            for (final r in d.rules.take(shown))
              [
                r.antecedents.join(' + '),
                r.consequents.join(' + '),
                '${(r.confidence * 100).round()}%',
                '${r.lift.toStringAsFixed(1)}×',
                '${(r.support * 100).toStringAsFixed(1)}%',
              ],
          ],
        ),
        const SizedBox(height: 8),
        Text(
          'Strongest ${math.min(shown, d.rules.length)} of ${d.rules.length} rules, by lift. '
          'Confidence: share of orders with the first dish that also had the second. '
          'Lift: how many times more often than chance. Support: share of all orders with both.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- visit groups

class _SegmentsBody extends StatelessWidget {
  const _SegmentsBody(this.d);
  final Segmentation d;

  @override
  Widget build(BuildContext context) {
    final weak = d.structure != null && d.structure != 'clear' && d.structure != 'moderate';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (d.structure != null)
          _Notice(weak ? Icons.warning_amber : Icons.info_outline, switch (d.structure) {
            'clear' => 'The groups are clearly separated.',
            'moderate' => 'The groups are moderately separated: useful as a rough guide.',
            final w => 'Weak separation: ${w!.replaceFirst('weak: ', '')}.',
          }),
        const _Notice(
          Icons.groups_outlined,
          'These are groups of table visits, not of people. Customers are anonymous, so one person can '
          'appear in different groups on different days.',
        ),
        const SizedBox(height: 8),
        dataTable(
          ['Group', 'Visits', 'Share', 'Avg spend', 'Portions', 'Minutes', 'Veg', 'Mostly'],
          [
            for (final s in d.segments)
              [
                s.label,
                '${s.visits}',
                '${s.sharePct.round()}%',
                Money.format(s.avgSpend),
                s.avgPortions.toStringAsFixed(1),
                s.avgMinutes.round().toString(),
                '${s.vegSharePct.round()}%',
                '${s.mainSlot} (${s.mainSlotPct.round()}%)',
              ],
          ],
        ),
        const SizedBox(height: 8),
        Text(
          'Spend is the bill subtotal before service charge and VAT. Portions are dishes per visit; '
          'Veg is the share of portions that are vegetarian; Mostly is the time of day when most of the group\'s visits start.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}
