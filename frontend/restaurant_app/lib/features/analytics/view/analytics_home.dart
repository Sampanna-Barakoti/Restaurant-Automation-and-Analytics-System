import 'package:flutter/material.dart';

import '../../menu/data/menu_api.dart';
import '../data/analytics_api.dart';
import '../data/insights_api.dart';
import 'analytics_screen.dart';
import 'insights_screen.dart';

/// Admin Analytics: the sales dashboard and the machine-learning Insights, as two tabs.
class AnalyticsHome extends StatelessWidget {
  const AnalyticsHome({super.key, required this.api, required this.menu, required this.insights});
  final AnalyticsApi api;
  final MenuApi menu;
  final InsightsApi insights;

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 2,
    child: Column(
      children: [
        const TabBar(
          tabs: [
            Tab(text: 'Dashboard'),
            Tab(text: 'Insights'),
          ],
        ),
        Expanded(
          child: TabBarView(
            children: [
              _KeepAlive(AnalyticsScreen(api: api, menu: menu)),
              _KeepAlive(InsightsScreen(api: insights)),
            ],
          ),
        ),
      ],
    ),
  );
}

/// Keeps a tab's state (filters, loaded results) while the other tab is open.
class _KeepAlive extends StatefulWidget {
  const _KeepAlive(this.child);
  final Widget child;

  @override
  State<_KeepAlive> createState() => _KeepAliveState();
}

class _KeepAliveState extends State<_KeepAlive> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
