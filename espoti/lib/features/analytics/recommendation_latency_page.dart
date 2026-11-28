import 'package:flutter/material.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_dimensions.dart';
import 'analytics_dashboard_widgets.dart';

/// Sección de la BQ tipo 1 (VV4) dentro del tablero único.
/// [data] lo calcula aggregateRecommendationLatency a partir de los eventos
/// RECOMMENDATION_DISPLAYED leídos en tiempo real de Firestore.
class RecommendationLatencyContent extends StatelessWidget {
  final Map<String, dynamic> data;
  const RecommendationLatencyContent({super.key, required this.data});

  @override
  Widget build(BuildContext context) {
    const i = AnalyticsData.intOf;
    final sample = i(data['sampleCount']);
    final buckets = data['buckets'] is List ? data['buckets'] as List : const [];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const QuestionBanner(
          label: 'BQ Type 1 (Viva Voce 4)',
          question:
              'What is the average time required for the app to calculate and display a meeting point recommendation?',
        ),
        const SizedBox(height: AppDimensions.paddingM),
        if (sample == 0)
          const DashboardMessage(
            icon: Icons.hourglass_empty,
            message: 'No recommendations have been displayed yet.',
          )
        else ...[
          Text('$sample recommendation lists analyzed',
              style: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.text)),
          const SizedBox(height: AppDimensions.paddingS),
          StatTileGrid(tiles: [
            StatTile(label: 'Average', value: _seconds(data['averageMs'])),
            StatTile(label: 'Median', value: _seconds(data['medianMs'])),
            StatTile(label: '90th percentile', value: _seconds(data['p90Ms'])),
            StatTile(label: 'Slowest', value: _seconds(data['maxMs'])),
          ]),
          const SectionHeader('Loads by time to display'),
          BarList(rows: [
            for (final bucket in buckets.map(AnalyticsData.mapOf))
              (
                bucket['label'] as String? ?? '',
                i(bucket['count']),
                '${i(bucket['count'])}',
              ),
          ]),
        ],
      ],
    );
  }

  static String _seconds(Object? ms) =>
      ms is num ? '${(ms / 1000).toStringAsFixed(2)} s' : '—';
}
