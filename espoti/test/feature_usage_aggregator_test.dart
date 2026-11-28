import 'package:espoti/core/analytics/dashboard_aggregator.dart';
import 'package:flutter_test/flutter_test.dart';

int _ms(int y, int m, int d) =>
    DateTime.utc(y, m, d, 12).millisecondsSinceEpoch;

Map<String, dynamic> _feature(String f, int? ts) => {
      'eventType': 'FEATURE_USED',
      'timestamp': ts,
      'metadata': {'feature': f},
    };

Map<String, dynamic> _event(String type, int ts) =>
    {'eventType': type, 'timestamp': ts, 'metadata': <String, dynamic>{}};

void main() {
  group('isoWeekKey', () {
    test('handles year boundaries', () {
      expect(isoWeekKey(DateTime.utc(2026, 1, 1)), '2026-W01');
      expect(isoWeekKey(DateTime.utc(2027, 1, 1)), '2026-W53');
      expect(isoWeekKey(DateTime.utc(2024, 12, 30)), '2025-W01');
      expect(isoWeekKey(DateTime.utc(2026, 11, 23)), '2026-W48');
      expect(isoWeekKey(DateTime.utc(2026, 11, 29)), '2026-W48');
    });
  });

  group('aggregateFeatureUsageByWeek', () {
    test('empty input has no least used feature', () {
      final r = aggregateFeatureUsageByWeek(const []);
      expect(r['weekCount'], 0);
      expect(r['leastUsedFeature'], isNull);
    });

    test('counts feature and core events per week and finds least used', () {
      final w1 = _ms(2026, 11, 16);
      final w2 = _ms(2026, 11, 24);
      final events = [
        _event('MEETING_CREATED', w1),
        _event('MEETING_CREATED', w2),
        _event('RECOMMENDATION_SELECTED', w1),
        _event('RECOMMENDATION_SELECTED', w2),
        _event('RECOMMENDATION_DISPLAYED', w1),
        _event('RECOMMENDATION_DISPLAYED', w2),
        _feature('STATS', w1),
        _feature('STATS', w1),
        _feature('STATS', w2),
        _feature('CALENDAR', w2),
        _event('PLANNING_STEP_STARTED', w1), // not a core usage event
        _feature('STATS', null), // no timestamp: ignored
      ];
      final r = aggregateFeatureUsageByWeek(events);
      expect(r['weekCount'], 2);
      expect(r['weeks'], ['2026-W47', '2026-W48']);
      final totals = r['totals'] as Map<String, int>;
      expect(totals['CREATE_MEETING'], 2);
      expect(totals['VOTE'], 2);
      expect(totals['STATS'], 3);
      expect(totals['CALENDAR'], 1);
      final avg = r['weeklyAverages'] as Map<String, double>;
      expect(avg['STATS'], 1.5);
      expect(avg['CALENDAR'], 0.5);
      expect(r['leastUsedFeature'], 'CALENDAR');
      expect(r['ignoredEvents'], 1);
      expect(r['sampleCount'], 10);
    });

    test('a core feature with zero uses is the least used', () {
      final w = _ms(2026, 11, 24);
      final r = aggregateFeatureUsageByWeek([
        _event('MEETING_CREATED', w),
        _event('RECOMMENDATION_SELECTED', w),
        _event('RECOMMENDATION_DISPLAYED', w),
        _feature('STATS', w),
      ]);
      // CALENDAR has 0 uses.
      expect(r['leastUsedFeature'], 'CALENDAR');
      expect(r['leastUsedWeeklyAverage'], 0.0);
    });
  });
}
