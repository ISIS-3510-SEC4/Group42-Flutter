import 'package:flutter/material.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_dimensions.dart';
import '../../core/widgets/espoti_top_bar.dart';
import '../../models/transit_mode.dart';
import '../analytics/analytics_dashboard_widgets.dart';
import 'stats_view_model.dart';

/// My Stats: personal summary built from the user's meeting history.
class MyStatsPage extends StatefulWidget {
  const MyStatsPage({super.key});

  @override
  State<MyStatsPage> createState() => _MyStatsPageState();
}

class _MyStatsPageState extends State<MyStatsPage> {
  final _vm = StatsViewModel()..start();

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
                title: 'My stats',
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
                  if (_vm.status == StatsStatus.loading && !_vm.hasData) {
                    return const Center(
                      child: CircularProgressIndicator(
                          color: AppColors.primaryBrown),
                    );
                  }
                  if (_vm.status == StatsStatus.error && !_vm.hasData) {
                    return DashboardMessage(
                      icon: Icons.error_outline,
                      message: _vm.error ?? 'Could not load your stats.',
                      onRetry: _vm.retry,
                    );
                  }
                  if (_vm.totalMeetings == 0) {
                    return RefreshIndicator(
                      onRefresh: _vm.refresh,
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: [
                          if (_vm.stale) _offlineBanner(),
                          const SizedBox(height: 120),
                          const DashboardMessage(
                            icon: Icons.bar_chart_outlined,
                            message:
                                'No meetings yet.\nCreate or join a meeting to see your stats.',
                          ),
                        ],
                      ),
                    );
                  }
                  return RefreshIndicator(
                    onRefresh: _vm.refresh,
                    child: _buildStats(_vm.stats),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _offlineBanner() {
    final at = _vm.savedAtLabel ?? '--:--';
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: AppDimensions.paddingM),
      padding: const EdgeInsets.all(AppDimensions.paddingM),
      decoration: BoxDecoration(
        color: AppColors.accent1,
        borderRadius: BorderRadius.circular(AppDimensions.radiusS),
      ),
      child: Row(
        children: [
          const Icon(Icons.cloud_off, color: AppColors.primaryBrown),
          const SizedBox(width: AppDimensions.paddingS),
          Expanded(
            child: Text(
              'Offline: showing stats saved at $at. They will refresh when you reconnect.',
              style: const TextStyle(fontSize: 13, color: AppColors.text),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStats(Map<String, dynamic> data) {
    final totals = _map(data['totals']);
    int t(String key) => (totals[key] as num?)?.toInt() ?? 0;
    final friends = _list(data['topFriends']);
    final places = _list(data['topPlaces']);
    final activities = _list(data['topActivities']);
    final months = _list(data['meetingsPerMonth']);
    final transit = _list(data['transitModes']);
    final areas = _list(data['topAreas']);

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(AppDimensions.paddingL),
      children: [
        if (_vm.stale) _offlineBanner(),
        StatTileGrid(tiles: [
          StatTile(label: 'Meetings attended', value: '${t('attended')}'),
          StatTile(label: 'Upcoming', value: '${t('upcoming')}'),
          StatTile(label: 'Organized by you', value: '${t('organized')}'),
          StatTile(label: 'Invited', value: '${t('invited')}'),
          StatTile(label: 'Canceled', value: '${t('canceled')}'),
          StatTile(label: 'Total meetings', value: '${t('total')}'),
        ]),
        const SectionHeader('Meetings in the last 6 months'),
        _MonthBars(months: months),
        const SectionHeader('Top friends'),
        _rankedOrEmpty(friends, 'No invitees yet.'),
        const SectionHeader('Top places'),
        _rankedOrEmpty(places, 'No places chosen yet.'),
        const SectionHeader('Top activities'),
        _rankedOrEmpty(activities, 'No activities yet.'),
        const SectionHeader('How you get there'),
        _rankedOrEmpty(
          [
            for (final m in transit)
              {
                'name': TransitMode.fromWire(m['name'])?.label ??
                    '${m['name']}',
                'count': m['count'],
              },
          ],
          'No transit mode recorded yet.',
        ),
        const SizedBox(height: AppDimensions.paddingL),
        const QuestionBanner(
          label: 'Most selected places (BQ Type 4)',
          question:
              "What are the most frequently selected meeting areas and locations according to users' historical meeting data?",
        ),
        const SizedBox(height: AppDimensions.paddingS),
        if (areas.isEmpty)
          _emptyText('No meeting places selected yet.')
        else
          BarList(rows: [
            for (final a in areas)
              (
                _areaLabel(a),
                (a['count'] as num?) ?? 0,
                '${a['count']}x',
              ),
          ]),
      ],
    );
  }

  String _areaLabel(Map<String, dynamic> area) {
    final place = '${area['placeName'] ?? ''}';
    final category = '${area['placeCategory'] ?? ''}';
    return category.isEmpty ? place : '$place ($category)';
  }

  Widget _rankedOrEmpty(List<Map<String, dynamic>> rows, String empty) {
    if (rows.isEmpty) return _emptyText(empty);
    return BarList(rows: [
      for (final r in rows)
        ('${r['name']}', (r['count'] as num?) ?? 0, '${r['count']}'),
    ]);
  }

  Widget _emptyText(String text) => Text(text,
      style: const TextStyle(
          color: AppColors.textSecondary, fontStyle: FontStyle.italic));

  static Map<String, dynamic> _map(Object? v) =>
      v is Map ? Map<String, dynamic>.from(v) : const {};

  static List<Map<String, dynamic>> _list(Object? v) => v is List
      ? [for (final e in v) if (e is Map) Map<String, dynamic>.from(e)]
      : const [];
}

/// Six vertical bars (one per month) built with plain Containers.
class _MonthBars extends StatelessWidget {
  const _MonthBars({required this.months});

  final List<Map<String, dynamic>> months;

  static const _names = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  static const double _maxHeight = 90;

  String _label(String key) {
    final month = int.tryParse(key.split('-').last) ?? 0;
    return month >= 1 && month <= 12 ? _names[month - 1] : key;
  }

  @override
  Widget build(BuildContext context) {
    final top = months.fold<int>(
        0, (m, e) => ((e['count'] as num?)?.toInt() ?? 0) > m
            ? (e['count'] as num).toInt()
            : m);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (final m in months)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('${m['count'] ?? 0}',
                      style: const TextStyle(
                          fontSize: 12, color: AppColors.textSecondary)),
                  const SizedBox(height: 4),
                  Container(
                    height: top == 0
                        ? 2
                        : 2 +
                            _maxHeight *
                                (((m['count'] as num?) ?? 0) / top),
                    decoration: BoxDecoration(
                      color: AppColors.orange,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(_label('${m['month']}'),
                      style:
                          const TextStyle(fontSize: 12, color: AppColors.text)),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
