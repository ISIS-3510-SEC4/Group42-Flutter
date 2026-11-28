import 'package:flutter/material.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_dimensions.dart';
import '../../core/widgets/espoti_top_bar.dart';
import 'analytics_dashboard_widgets.dart';
import 'feature_usage_view_model.dart';

/// Screen for Business Question Type 3:
/// "Which core functionality is used the least per week?"
class FeatureUsagePage extends StatefulWidget {
  const FeatureUsagePage({super.key});

  @override
  State<FeatureUsagePage> createState() => _FeatureUsagePageState();
}

class _FeatureUsagePageState extends State<FeatureUsagePage> {
  final _vm = FeatureUsageViewModel()..start();

  @override
  void dispose() {
    _vm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppDimensions.paddingL,
                vertical: AppDimensions.paddingM,
              ),
              child: EspotiTopBar(
                title: 'Analytics',
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.refresh,
                          color: AppColors.primaryBrown),
                      tooltip: 'Refresh',
                      onPressed: _vm.refresh,
                    ),
                    IconButton(
                      icon: const Icon(Icons.arrow_back,
                          color: AppColors.primaryBrown),
                      tooltip: 'Back',
                      onPressed: () => Navigator.maybePop(context),
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 1, color: AppColors.mauve30),
            Expanded(
              child: ListenableBuilder(
                listenable: _vm,
                builder: (context, _) {
                  if (_vm.status == FeatureUsageStatus.loading &&
                      !_vm.hasData) {
                    return const Center(
                      child: CircularProgressIndicator(
                          color: AppColors.primaryBrown),
                    );
                  }
                  if (_vm.status == FeatureUsageStatus.error && !_vm.hasData) {
                    return DashboardMessage(
                      icon: Icons.error_outline,
                      message: _vm.error ?? 'Could not load metrics.',
                      onRetry: _vm.retry,
                    );
                  }
                  final total =
                      (_vm.data['sampleCount'] as num?)?.toInt() ?? 0;
                  if (!_vm.hasData || total == 0) {
                    return const DashboardMessage(
                      icon: Icons.bar_chart_outlined,
                      message:
                          'No feature usage recorded yet.\nCreate a meeting, vote or write a note to view metrics.',
                    );
                  }
                  return _buildMetrics(_vm.data);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMetrics(Map<String, dynamic> data) {
    final total = (data['sampleCount'] as num?)?.toInt() ?? 0;
    final weekCount = (data['weekCount'] as num?)?.toInt() ?? 0;
    final least = data['leastUsedFeature'] as String?;
    final leastAvg = (data['leastUsedWeeklyAverage'] as num?)?.toDouble() ?? 0;
    final averages = Map<String, dynamic>.from(
        (data['weeklyAverages'] as Map?) ?? const {});
    final totals =
        Map<String, dynamic>.from((data['totals'] as Map?) ?? const {});
    final byWeek =
        Map<String, dynamic>.from((data['byWeek'] as Map?) ?? const {});
    final weeks = byWeek.keys.toList()..sort((a, b) => b.compareTo(a));

    // Lowest average first: the answer is at the top.
    final ranked = averages.entries.toList()
      ..sort((a, b) => (a.value as num).compareTo(b.value as num));

    return ListView(
      padding: const EdgeInsets.all(AppDimensions.paddingL),
      children: [
        const QuestionBanner(
          label: 'Business Question Type 3',
          question: 'Which core functionality is used the least per week?',
        ),
        const SizedBox(height: AppDimensions.paddingL),
        StatTileGrid(tiles: [
          StatTile(label: 'Least used feature', value: _label(least ?? '-')),
          StatTile(
              label: 'Its uses per week', value: leastAvg.toStringAsFixed(1)),
          StatTile(label: 'Weeks analyzed', value: '$weekCount'),
          StatTile(label: 'Total uses', value: '$total'),
        ]),
        const SectionHeader('Average uses per week (lowest first)'),
        BarList(
          rows: [
            for (final e in ranked)
              (
                _label(e.key),
                (e.value as num).toDouble(),
                '${(e.value as num).toStringAsFixed(1)} / week (${totals[e.key] ?? 0} total)',
              ),
          ],
        ),
        const SectionHeader('Least used feature by week'),
        for (final w in weeks.take(8))
          _WeekRow(week: w, counts: Map<String, dynamic>.from(byWeek[w] as Map),
              features: averages.keys.toList(), label: _label),
      ],
    );
  }

  static String _label(String key) => switch (key) {
        'CREATE_MEETING' => 'Create meeting',
        'VOTE' => 'Vote place',
        'RECOMMENDATIONS' => 'Recommendations',
        'FILTERS' => 'Filters',
        'STATS' => 'My stats',
        'CALENDAR' => 'Add to calendar',
        _ => key,
      };
}

/// One ISO week with its least used feature (zero uses count).
class _WeekRow extends StatelessWidget {
  final String week;
  final Map<String, dynamic> counts;
  final List<String> features;
  final String Function(String) label;

  const _WeekRow({
    required this.week,
    required this.counts,
    required this.features,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    final all = {...features, ...counts.keys}.toList()..sort();
    String? least;
    var leastCount = 0;
    for (final f in all) {
      final c = (counts[f] as num?)?.toInt() ?? 0;
      if (least == null || c < leastCount) {
        least = f;
        leastCount = c;
      }
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          SizedBox(
            width: 90,
            child: Text(week,
                style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
          Expanded(
            child: Text('${label(least ?? '-')} ($leastCount uses)',
                style: const TextStyle(color: AppColors.textSecondary)),
          ),
        ],
      ),
    );
  }
}
