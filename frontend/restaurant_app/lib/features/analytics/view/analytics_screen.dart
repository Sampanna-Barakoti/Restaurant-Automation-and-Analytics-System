import '../../../core/theme/app_theme.dart';
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/api/api_client.dart';
import '../../../core/utils/money.dart';
import '../../../core/utils/quantity.dart';
import '../../../shared/widgets/state_views.dart';
import '../../menu/data/menu_api.dart';
import '../data/analytics_api.dart';

// Chart colours (validated for colour-blind separation on the light surface).
const revenueColor = AppColors.ink;
const profitColor = AppColors.accent;
const vegColor = Color(0xFF008A17);
const nonVegColor = Color(0xFFEC4647);

enum _Preset { today, week, month, custom }

/// Admin analytics: sales, gross profit, best and worst sellers, veg split, categories and ingredient use.
/// Counts completed (paid) orders only; figures come from /analytics and are never computed here.
class AnalyticsScreen extends StatefulWidget {
  const AnalyticsScreen({super.key, required this.api, required this.menu, this.today});
  final AnalyticsApi api;
  final MenuApi menu;
  final DateTime? today; // for tests

  @override
  State<AnalyticsScreen> createState() => _AnalyticsScreenState();
}

class _AnalyticsScreenState extends State<AnalyticsScreen> {
  late final DateTime _today = DateUtils.dateOnly(widget.today ?? DateTime.now());
  late AnalyticsFilter _filter = AnalyticsFilter(from: _today.subtract(const Duration(days: 6)), to: _today);
  var _preset = _Preset.week;
  AnalyticsReport? _report;
  String? _error;
  var _loading = false;
  List<MenuCategory> _categories = const [];
  List<MenuItem> _dishes = const [];

  @override
  void initState() {
    super.initState();
    _load();
    // Filter choices only; the dashboard works without them.
    widget.menu
        .categories(includeInactive: true)
        .then((c) => mounted ? setState(() => _categories = c) : null, onError: (_) {});
    widget.menu.items(includeInactive: true).then((d) => mounted ? setState(() => _dishes = d) : null, onError: (_) {});
  }

  Future<void> _load() async {
    final filter = _filter;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final report = await widget.api.report(filter);
      if (mounted && filter == _filter) setState(() => _report = report);
    } catch (e) {
      if (mounted && filter == _filter) setState(() => _error = ApiException.from(e).message);
    } finally {
      if (mounted && filter == _filter) setState(() => _loading = false);
    }
  }

  void _apply(AnalyticsFilter f) {
    _filter = f;
    _load();
  }

  Future<void> _pickPreset(_Preset p) async {
    if (p == _Preset.custom) {
      final range = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2024),
        lastDate: _today,
        initialDateRange: DateTimeRange(start: _filter.from, end: _filter.to),
      );
      if (range == null) return;
      setState(() => _preset = p);
      return _apply(_filter.copyWith(from: range.start, to: range.end));
    }
    final days = switch (p) {
      _Preset.today => 1,
      _Preset.week => 7,
      _ => 30,
    };
    setState(() => _preset = p);
    _apply(
      _filter.copyWith(
        from: _today.subtract(Duration(days: days - 1)),
        to: _today,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final report = _report;
    return Column(
      children: [
        _filters(context),
        SizedBox(height: 4, child: _loading && report != null ? const LinearProgressIndicator() : null),
        Expanded(
          child: report == null
              ? (_error == null ? const LoadingView() : ErrorView(message: _error!, onRetry: _load))
              : RefreshIndicator(
                  onRefresh: _load,
                  child: _Dashboard(report: report, filter: _filter, error: _error),
                ),
        ),
      ],
    );
  }

  Widget _filters(BuildContext context) {
    final fmt = DateFormat.MMMd();
    final dishes = [
      for (final d in _dishes)
        if (_filter.categoryId == null || d.categoryId == _filter.categoryId) d,
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final (p, label) in [
            (_Preset.today, 'Today'),
            (_Preset.week, '7 days'),
            (_Preset.month, '30 days'),
            (
              _Preset.custom,
              _preset == _Preset.custom ? '${fmt.format(_filter.from)} – ${fmt.format(_filter.to)}' : 'Custom…',
            ),
          ])
            ChoiceChip(label: Text(label), selected: _preset == p, onSelected: (_) => _pickPreset(p)),
          if (_categories.isNotEmpty)
            DropdownButton<int?>(
              value: _filter.categoryId,
              hint: const Text('All categories'),
              items: [
                const DropdownMenuItem(value: null, child: Text('All categories')),
                for (final c in _categories) DropdownMenuItem(value: c.id, child: Text(c.name)),
              ],
              onChanged: (id) => setState(() => _apply(_filter.copyWith(categoryId: () => id, itemId: () => null))),
            ),
          if (dishes.isNotEmpty)
            DropdownButton<int?>(
              value: _filter.itemId,
              hint: const Text('All dishes'),
              items: [
                const DropdownMenuItem(value: null, child: Text('All dishes')),
                for (final d in dishes) DropdownMenuItem(value: d.id, child: Text(d.name)),
              ],
              onChanged: (id) => setState(() => _apply(_filter.copyWith(itemId: () => id))),
            ),
        ],
      ),
    );
  }
}

class _Dashboard extends StatelessWidget {
  const _Dashboard({required this.report, required this.filter, this.error});
  final AnalyticsReport report;
  final AnalyticsFilter filter;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final s = report.summary;
    final sold = report.dishes.where((d) => d.quantity > 0).toList();
    final least = report.dishes.reversed.take(5).toList();
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 900;
        final half = wide ? (box.maxWidth - 48) / 2 : box.maxWidth - 32;
        Widget card(String title, Widget child, {bool full = false, String? note}) => SizedBox(
          width: full ? box.maxWidth - 32 : half,
          child: InfoCard(title: title, note: note, child: child),
        );
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text('Could not refresh: $error', style: TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
            _Kpis(s),
            if (s.uncostedLines > 0)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  children: [
                    const Icon(Icons.info_outline, size: 18),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${s.uncostedLines} sold line(s) are for dishes without a recipe, so they have no '
                        'ingredient cost and their profit is overstated. Add recipes in Menu.',
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 16,
              runSpacing: 16,
              children: [
                card('Sales over time', _TrendChart(points: report.trend, granularity: filter.granularity), full: true),
                card('Most ordered', sold.isEmpty ? const NoData() : _RankBars(dishes: sold.take(5).toList())),
                card(
                  'Least ordered',
                  report.dishes.isEmpty ? const NoData() : _RankBars(dishes: least),
                  note: 'Includes dishes with no orders in this period.',
                ),
                card('Veg vs non-veg', _VegSplit(s)),
                card('Categories', report.categories.isEmpty ? const NoData() : _CategoryTable(report.categories)),
                card(
                  'Dish profitability',
                  sold.isEmpty ? const NoData() : _ProfitTable(sold),
                  full: true,
                  note: 'Gross profit = sales − actual ingredient cost. Net profit is not calculated.',
                ),
                card(
                  'Ingredient use',
                  _IngredientTable(report.ingredients),
                  full: true,
                  note: 'Used by paid orders in this period, and written off as waste.',
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class InfoCard extends StatelessWidget {
  const InfoCard({super.key, required this.title, required this.child, this.note});
  final String title;
  final Widget child;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: t.titleMedium),
            if (note != null) Text(note!, style: t.bodySmall),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }
}

class NoData extends StatelessWidget {
  const NoData({super.key});

  @override
  Widget build(BuildContext context) =>
      const Padding(padding: EdgeInsets.symmetric(vertical: 16), child: Text('No paid orders in this period'));
}

class _Kpis extends StatelessWidget {
  const _Kpis(this.s);
  final AnalyticsSummary s;

  @override
  Widget build(BuildContext context) {
    final tiles = [
      ('Sales', Money.format(s.revenue), 'before discount, service and VAT'),
      ('Orders', '${s.orders}', '${s.itemsSold} items'),
      ('Average order', s.avgOrder == null ? '–' : Money.format(s.avgOrder!), null),
      (
        'Gross profit',
        Money.format(s.grossProfit),
        s.marginPct == null ? null : '${s.marginPct!.toStringAsFixed(1)}% margin',
      ),
      ('Ingredient cost', Money.format(s.ingredientCost), null),
      ('Waste', Money.format(s.wasteCost), null),
      ('Discounts', Money.format(s.discounts), null),
      ('Refunds', Money.format(s.refunds), null),
    ];
    final t = Theme.of(context).textTheme;
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        for (final (label, value, sub) in tiles)
          SizedBox(
            width: 170,
            child: Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(label, style: t.labelMedium),
                    FittedBox(child: Text(value, style: t.titleLarge)),
                    if (sub != null) Text(sub, style: t.bodySmall, maxLines: 2),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

String _compactRs(double rupees) => NumberFormat.compact(locale: 'en_IN').format(rupees);

class _TrendChart extends StatelessWidget {
  const _TrendChart({required this.points, required this.granularity});
  final List<TrendPoint> points;
  final String granularity;

  @override
  Widget build(BuildContext context) {
    if (points.every((p) => p.revenue == 0 && p.grossProfit == 0)) return const NoData();
    final label = granularity == 'month' ? DateFormat('MMM yy') : DateFormat.MMMd();
    final t = Theme.of(context).textTheme;
    final muted = t.bodySmall;
    final minY = math.min(0.0, points.map((p) => p.grossProfit / 100).reduce(math.min));
    final step = math.max(1, (points.length / 6).ceil());
    LineChartBarData line(List<int> paisa, Color color) => LineChartBarData(
      spots: [for (var i = 0; i < paisa.length; i++) FlSpot(i.toDouble(), paisa[i] / 100)],
      color: color,
      barWidth: 2,
      dotData: FlDotData(show: points.length <= 31),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 16,
          children: [
            LegendDot(revenueColor, 'Sales'),
            LegendDot(profitColor, 'Gross profit'),
            if (granularity != 'day')
              Text('per ${granularity == 'week' ? 'week (from Monday)' : 'month'}', style: muted),
          ],
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 240,
          child: LineChart(
            LineChartData(
              minY: minY,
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
                      child: Text(_compactRs(v), style: muted),
                    ),
                  ),
                ),
                bottomTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    interval: step.toDouble(),
                    getTitlesWidget: (v, meta) {
                      final i = v.round();
                      if (v != i || i < 0 || i >= points.length) return const SizedBox.shrink();
                      return SideTitleWidget(
                        meta: meta,
                        child: Text(label.format(points[i].period), style: muted),
                      );
                    },
                  ),
                ),
              ),
              lineTouchData: LineTouchData(
                touchTooltipData: LineTouchTooltipData(
                  getTooltipItems: (spots) => [
                    for (final s in spots)
                      LineTooltipItem(
                        '${s.barIndex == 0 ? '${label.format(points[s.x.toInt()].period)}\nSales' : 'Gross profit'}: '
                        '${Money.format((s.y * 100).round())}',
                        TextStyle(color: s.bar.color, fontWeight: FontWeight.w600),
                      ),
                  ],
                ),
              ),
              lineBarsData: [
                line([for (final p in points) p.revenue], revenueColor),
                line([for (final p in points) p.grossProfit], profitColor),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class LegendDot extends StatelessWidget {
  const LegendDot(this.color, this.label, {super.key});
  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 12,
        height: 12,
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(4)),
      ),
      const SizedBox(width: 8),
      Flexible(child: Text(label)),
    ],
  );
}

/// Horizontal bars, one per dish, scaled to the largest quantity in the list.
class _RankBars extends StatelessWidget {
  const _RankBars({required this.dishes});
  final List<DishStats> dishes;

  @override
  Widget build(BuildContext context) {
    final most = dishes.map((d) => d.quantity).fold(0, math.max);
    final track = Theme.of(context).colorScheme.surfaceContainerHighest;
    return Column(
      children: [
        for (final d in dishes)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.circle, size: 10, color: d.isVeg ? vegColor : nonVegColor),
                    const SizedBox(width: 8),
                    Expanded(child: Text(d.name, overflow: TextOverflow.ellipsis)),
                    Text('${d.quantity} sold · ${Money.format(d.revenue)}'),
                  ],
                ),
                const SizedBox(height: 4),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: most == 0 ? 0 : d.quantity / most,
                    minHeight: 8,
                    color: revenueColor,
                    backgroundColor: track,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _VegSplit extends StatelessWidget {
  const _VegSplit(this.s);
  final AnalyticsSummary s;

  @override
  Widget build(BuildContext context) {
    final total = s.vegItems + s.nonVegItems;
    if (total == 0) return const NoData();
    String pct(int n) => '${(n * 100 / total).round()}%';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: SizedBox(
            height: 16,
            child: Row(
              children: [
                if (s.vegItems > 0)
                  Expanded(
                    flex: s.vegItems,
                    child: Container(color: vegColor),
                  ),
                if (s.vegItems > 0 && s.nonVegItems > 0) const SizedBox(width: 2),
                if (s.nonVegItems > 0)
                  Expanded(
                    flex: s.nonVegItems,
                    child: Container(color: nonVegColor),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        LegendDot(vegColor, 'Veg: ${s.vegItems} items (${pct(s.vegItems)}) · ${Money.format(s.vegRevenue)}'),
        const SizedBox(height: 8),
        LegendDot(
          nonVegColor,
          'Non-veg: ${s.nonVegItems} items (${pct(s.nonVegItems)}) · ${Money.format(s.nonVegRevenue)}',
        ),
      ],
    );
  }
}

Widget dataTable(List<String> headers, List<List<String>> rows) => SingleChildScrollView(
  scrollDirection: Axis.horizontal,
  child: DataTable(
    columnSpacing: 24,
    headingRowHeight: 40,
    dataRowMinHeight: 36,
    dataRowMaxHeight: 44,
    columns: [for (var i = 0; i < headers.length; i++) DataColumn(label: Text(headers[i]), numeric: i > 0)],
    rows: [
      for (final r in rows) DataRow(cells: [for (final c in r) DataCell(Text(c))]),
    ],
  ),
);

class _CategoryTable extends StatelessWidget {
  const _CategoryTable(this.rows);
  final List<CategoryStats> rows;

  @override
  Widget build(BuildContext context) => dataTable(
    ['Category', 'Items', 'Veg', 'Sales', 'Gross profit'],
    [
      for (final c in rows)
        [c.name, '${c.quantity}', '${c.vegQuantity}', Money.format(c.revenue), Money.format(c.grossProfit)],
    ],
  );
}

class _ProfitTable extends StatelessWidget {
  const _ProfitTable(this.dishes);
  final List<DishStats> dishes;

  @override
  Widget build(BuildContext context) {
    final rows = [...dishes]..sort((a, b) => b.grossProfit.compareTo(a.grossProfit));
    return dataTable(
      ['Dish', 'Sold', 'Sales', 'Ingredient cost', 'Gross profit', 'Margin'],
      [
        for (final d in rows)
          [
            '${d.name}${d.uncostedLines > 0 ? ' (no recipe)' : ''}',
            '${d.quantity}',
            Money.format(d.revenue),
            Money.format(d.ingredientCost),
            Money.format(d.grossProfit),
            d.revenue == 0 ? '–' : '${(d.grossProfit * 100 / d.revenue).toStringAsFixed(1)}%',
          ],
      ],
    );
  }
}

class _IngredientTable extends StatelessWidget {
  const _IngredientTable(this.rows);
  final List<IngredientStats> rows;

  @override
  Widget build(BuildContext context) {
    final active = rows.where(
      (r) => r.usedCost > 0 || r.wastedCost > 0 || r.usedQty != '0.000' || r.wastedQty != '0.000',
    );
    if (active.isEmpty) {
      return const Padding(padding: EdgeInsets.symmetric(vertical: 16), child: Text('No ingredients used or wasted'));
    }
    return dataTable(
      ['Ingredient', 'Used', 'Cost', 'Wasted', 'Waste cost'],
      [
        for (final r in active)
          [
            r.name,
            '${formatQty(r.usedQty)} ${r.unit}',
            Money.format(r.usedCost),
            '${formatQty(r.wastedQty)} ${r.unit}',
            Money.format(r.wastedCost),
          ],
      ],
    );
  }
}
