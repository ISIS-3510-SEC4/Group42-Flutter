import 'package:espoti/core/analytics/coffee_aggregator.dart';
import 'package:flutter_test/flutter_test.dart';

/// Sprint 4 · Coffee business question (Type 4). Synthetic events only.
void main() {
  // 2026-11-27 15:00 UTC = 10:00 in Bogotá.
  final nov27 = DateTime.utc(2026, 11, 27, 15).millisecondsSinceEpoch;
  final dec02 = DateTime.utc(2026, 12, 2, 15).millisecondsSinceEpoch;

  Map<String, dynamic> ev(String type, {String? id, int? amount, String user = 'u1',
          int? ts, bool verified = false, String platform = 'FLUTTER'}) =>
      {
        'eventType': type,
        'userId': user,
        'platform': platform,
        'timestamp': ts ?? nov27,
        'metadata': {
          if (id != null) 'contributionId': id,
          if (amount != null) 'amountCop': amount,
          if (verified) 'verifiedBy': 'wompi-webhook',
        },
      };

  test('counts only verified successes and splits the rest', () {
    final r = aggregateCoffeeContributions([
      ev('COFFEE_SUPPORT_VIEWED'),
      ev('COFFEE_SUPPORT_VIEWED', user: 'u2'),
      ev('COFFEE_SUPPORT_VIEWED'),
      ev('COFFEE_AMOUNT_SELECTED', amount: 5000),
      // a: verified success
      ev('COFFEE_PAYMENT_INITIATED', id: 'a', amount: 5000),
      ev('COFFEE_PAYMENT_SUCCESS', id: 'a', amount: 5000, verified: true),
      // b: verified decline
      ev('COFFEE_PAYMENT_INITIATED', id: 'b', amount: 10000, user: 'u2'),
      ev('COFFEE_PAYMENT_FAILED', id: 'b', amount: 10000, user: 'u2', verified: true),
      // c: cancelled
      ev('COFFEE_PAYMENT_INITIATED', id: 'c', amount: 3000),
      ev('COFFEE_PAYMENT_CANCELLED', id: 'c', amount: 3000),
      // d: pending (no result yet)
      ev('COFFEE_PAYMENT_INITIATED', id: 'd', amount: 20000),
      // e: success WITHOUT backend verification -> not counted
      ev('COFFEE_PAYMENT_INITIATED', id: 'e', amount: 5000),
      ev('COFFEE_PAYMENT_SUCCESS', id: 'e', amount: 5000),
    ]);
    expect(r['views'], 3);
    expect(r['viewers'], 2);
    expect(r['initiated'], 5);
    expect(r['successful'], 1);
    expect(r['failed'], 1);
    expect(r['cancelled'], 1);
    expect(r['pending'], 2); // d and the unverified e
    expect(r['ignoredUnverified'], 1);
    expect(r['totalCop'], 5000);
    expect(r['successRate'], closeTo(0.2, 1e-9));
    expect(r['pendingRate'], closeTo(0.4, 1e-9));
  });

  test('duplicated events of one contribution count once', () {
    final r = aggregateCoffeeContributions([
      ev('COFFEE_PAYMENT_INITIATED', id: 'a', amount: 5000),
      ev('COFFEE_PAYMENT_INITIATED', id: 'a', amount: 5000),
      ev('COFFEE_PAYMENT_SUCCESS', id: 'a', amount: 5000, verified: true),
      ev('COFFEE_PAYMENT_SUCCESS', id: 'a', amount: 5000, verified: true),
    ]);
    expect(r['initiated'], 1);
    expect(r['successful'], 1);
    expect(r['totalCop'], 5000);
  });

  test('a verified success wins over a cancel of the same contribution', () {
    final r = aggregateCoffeeContributions([
      ev('COFFEE_PAYMENT_INITIATED', id: 'a', amount: 5000),
      ev('COFFEE_PAYMENT_CANCELLED', id: 'a', amount: 5000),
      ev('COFFEE_PAYMENT_SUCCESS', id: 'a', amount: 5000, verified: true),
    ]);
    expect(r['successful'], 1);
    expect(r['cancelled'], 0);
  });

  test('amount statistics, distribution and repeat contributors', () {
    final r = aggregateCoffeeContributions([
      for (final (id, amount, user) in [('a', 3000, 'u1'), ('b', 5000, 'u1'), ('c', 7000, 'u2')]) ...[
        ev('COFFEE_PAYMENT_INITIATED', id: id, amount: amount, user: user),
        ev('COFFEE_PAYMENT_SUCCESS', id: id, amount: amount, user: user, verified: true),
      ],
    ]);
    expect(r['totalCop'], 15000);
    expect(r['averageCop'], 5000);
    expect(r['medianCop'], 5000);
    expect(r['distribution'], {'3000': 1, '5000': 1, '10000': 0, '20000': 0, 'other': 1});
    expect(r['contributors'], 2);
    expect(r['repeatContributors'], 1);
  });

  test('evolution over time by month and day (Bogotá time)', () {
    final r = aggregateCoffeeContributions([
      ev('COFFEE_PAYMENT_INITIATED', id: 'a', amount: 5000, ts: nov27),
      ev('COFFEE_PAYMENT_SUCCESS', id: 'a', amount: 5000, ts: nov27, verified: true),
      ev('COFFEE_PAYMENT_INITIATED', id: 'b', amount: 10000, ts: dec02),
      ev('COFFEE_PAYMENT_SUCCESS', id: 'b', amount: 10000, ts: dec02, verified: true),
    ]);
    final monthly = (r['monthly'] as List).cast<Map>();
    expect(monthly.map((m) => m['month']), ['2026-11', '2026-12']);
    expect(monthly.first['totalCop'], 5000);
    expect(monthly.last['successful'], 1);
    final daily = (r['daily'] as List).cast<Map>();
    expect(daily.first['day'], '2026-11-27');
  });

  test('day boundary uses UTC-5', () {
    // 2026-11-28 03:00 UTC is still 2026-11-27 in Bogotá.
    final lateNight = DateTime.utc(2026, 11, 28, 3).millisecondsSinceEpoch;
    final r = aggregateCoffeeContributions([
      ev('COFFEE_PAYMENT_INITIATED', id: 'a', amount: 5000, ts: lateNight),
    ]);
    expect(((r['daily'] as List).first as Map)['day'], '2026-11-27');
  });

  test('empty input gives zeros, not errors', () {
    final r = aggregateCoffeeContributions(const []);
    expect(r['initiated'], 0);
    expect(r['successRate'], 0.0);
    expect(r['averageCop'], 0);
    expect(r['monthly'], isEmpty);
  });

  test('events from both apps are counted and reported by platform', () {
    final r = aggregateCoffeeContributions([
      ev('COFFEE_SUPPORT_VIEWED'),
      ev('COFFEE_SUPPORT_VIEWED', platform: 'KOTLIN', user: 'k1'),
    ]);
    expect(r['eventsByPlatform'], {'FLUTTER': 1, 'KOTLIN': 1});
  });
}
