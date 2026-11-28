import 'package:flutter/material.dart';

import '../../core/analytics/coffee_aggregator.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_dimensions.dart';
import '../coffee/coffee_config.dart';
import 'analytics_dashboard_widgets.dart';
import 'coffee_bq_view_model.dart';

/// Coffee business question section of the analytics dashboard.
class CoffeeContributionsContent extends StatelessWidget {
  final CoffeeBqViewModel viewModel;
  const CoffeeContributionsContent({super.key, required this.viewModel});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: viewModel,
      builder: (context, _) {
        final children = <Widget>[
          const QuestionBanner(
            label: 'BQ Type 4 · Sprint 4 (Buy Me a Coffee)',
            question:
                'What is the contribution behavior of Espoti users, and how does it evolve over time?',
          ),
          const SizedBox(height: AppDimensions.paddingM),
        ];
        if (viewModel.loading) {
          children.add(const Center(
              child: Padding(
            padding: EdgeInsets.all(AppDimensions.paddingL),
            child: CircularProgressIndicator(color: AppColors.primaryBrown),
          )));
        } else if (viewModel.error != null && viewModel.data.isEmpty) {
          children.add(DashboardMessage(
              icon: Icons.error_outline,
              message: viewModel.error!,
              onRetry: viewModel.retry));
        } else {
          children.addAll(_results(viewModel.data));
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: children);
      },
    );
  }

  List<Widget> _results(Map<String, dynamic> d) {
    final i = AnalyticsData.intOf;
    final r = AnalyticsData.doubleOf;
    if (i(d['initiated']) == 0 && i(d['views']) == 0) {
      return const [
        Text(
          'No contribution events yet. Open "Buy Me a Coffee" and make a sandbox contribution to see data here.',
          style: TextStyle(color: AppColors.textSecondary),
        ),
      ];
    }
    final distribution = AnalyticsData.mapOf(d['distribution']);
    final monthly = (d['monthly'] is List ? d['monthly'] as List : const [])
        .whereType<Map>()
        .toList();
    final daily = (d['daily'] is List ? d['daily'] as List : const [])
        .whereType<Map>()
        .toList();
    final recentDays = daily.length > 14 ? daily.sublist(daily.length - 14) : daily;
    return [
      StatTileGrid(tiles: [
        StatTile(label: 'Verified contributions', value: '${i(d['successful'])}'),
        StatTile(label: 'Total contributed', value: CoffeeConfig.formatCop(i(d['totalCop']))),
        StatTile(label: 'Average amount', value: CoffeeConfig.formatCop(i(d['averageCop']))),
        StatTile(label: 'Median amount', value: CoffeeConfig.formatCop(i(d['medianCop']))),
        StatTile(label: 'Contributors (repeat)', value: '${i(d['contributors'])} (${i(d['repeatContributors'])})'),
        StatTile(label: 'Screen views → started', value: '${i(d['views'])} → ${i(d['initiated'])}'),
      ]),
      const SectionHeader('Outcome of started contributions'),
      BarList(rows: [
        ('Successful (verified)', i(d['successful']), percent(r(d['successRate']))),
        ('Failed', i(d['failed']), percent(r(d['failedRate']))),
        ('Pending', i(d['pending']), percent(r(d['pendingRate']))),
        ('Cancelled', i(d['cancelled']), percent(r(d['cancelledRate']))),
      ]),
      const SectionHeader('Amount distribution (verified)'),
      BarList(rows: [
        for (final b in coffeeAmountBuckets)
          (CoffeeConfig.formatCop(b), i(distribution['$b']), '${i(distribution['$b'])}'),
        ('Other amount', i(distribution['other']), '${i(distribution['other'])}'),
      ]),
      const SectionHeader('Evolution by month'),
      if (monthly.isEmpty)
        const Text('—', style: TextStyle(color: AppColors.textSecondary))
      else
        BarList(rows: [
          for (final m in monthly)
            ('${m['month']}', i(m['totalCop']),
                '${i(m['successful'])} · ${CoffeeConfig.formatCop(i(m['totalCop']))}'),
        ]),
      const SectionHeader('Last days (started → verified)'),
      if (recentDays.isEmpty)
        const Text('—', style: TextStyle(color: AppColors.textSecondary))
      else
        BarList(rows: [
          for (final day in recentDays)
            ('${day['day']}', i(day['initiated']), '${i(day['initiated'])} → ${i(day['successful'])}'),
        ]),
      if (i(d['ignoredUnverified']) > 0)
        Padding(
          padding: const EdgeInsets.only(top: AppDimensions.paddingS),
          child: Text(
            '${i(d['ignoredUnverified'])} success event(s) without backend verification were ignored.',
            style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
          ),
        ),
      const Padding(
        padding: EdgeInsets.only(top: AppDimensions.paddingS),
        child: Text(
          'Only payments verified by the backend count as contributions. Pending, failed and cancelled are shown separately.',
          style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
        ),
      ),
    ];
  }
}
