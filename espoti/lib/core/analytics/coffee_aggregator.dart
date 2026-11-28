/// Sprint 4 · Business question (Type 4, Laura Sofia Vallejo):
/// "What is the contribution behavior of Espoti users, and how does it
/// evolve over time?"
///
/// Pure logic (no Firebase): receives plain analytics events (timestamps in
/// ms) and returns the metrics. It runs in the background worker isolate
/// (AnalyticsWorker) from the in-app dashboard, and the same rules are used
/// by analytics/coffee_contributions.js for the Looker Studio dashboard.
///
/// Counting rules:
///  - A contribution is "successful" ONLY with a COFFEE_PAYMENT_SUCCESS event
///    written by the backend (`metadata.verifiedBy` present). Success events
///    without it are not counted (reported in `ignoredUnverified`).
///  - Contributions are keyed by `metadata.contributionId`, so duplicates
///    (retries, offline replays) count once.
///  - Each initiated contribution ends in exactly one bucket: successful,
///    failed, cancelled or pending (no result yet). A verified success wins
///    over a cancel (the user may have paid and then tapped cancel).
///  - Days and months use Bogotá time (UTC-5, no daylight saving).
library;

const List<String> coffeeEventTypes = [
  'COFFEE_SUPPORT_VIEWED',
  'COFFEE_AMOUNT_SELECTED',
  'COFFEE_PAYMENT_INITIATED',
  'COFFEE_PAYMENT_SUCCESS',
  'COFFEE_PAYMENT_FAILED',
  'COFFEE_PAYMENT_CANCELLED',
];

/// Suggested amounts shown in the app (for the amount distribution).
const List<int> coffeeAmountBuckets = [3000, 5000, 10000, 20000];

const Duration _bogotaOffset = Duration(hours: -5);

Map<String, dynamic> _meta(Map<String, dynamic> e) =>
    e['metadata'] is Map ? Map<String, dynamic>.from(e['metadata'] as Map) : const {};

int? _int(Object? v) => v is num ? v.toInt() : (v is String ? int.tryParse(v) : null);

DateTime? _local(Object? ts) {
  final ms = _int(ts);
  if (ms == null) return null;
  return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true).add(_bogotaOffset);
}

String _two(int n) => n.toString().padLeft(2, '0');

double _rate(int part, int whole) => whole == 0 ? 0.0 : part / whole;

class _Contribution {
  String? userId;
  int? amountCop;
  DateTime? initiatedAt;
  DateTime? resultAt;
  String result = 'pending'; // successful | failed | cancelled | pending
}

/// Top-level so it can run in an isolate.
Map<String, dynamic> aggregateCoffeeContributions(List<Map<String, dynamic>> events) {
  var views = 0;
  final viewers = <String>{};
  var selections = 0;
  var ignoredUnverified = 0;
  final byId = <String, _Contribution>{};
  final byPlatform = <String, int>{};

  _Contribution contributionOf(String id) => byId.putIfAbsent(id, _Contribution.new);

  for (final e in events) {
    final type = e['eventType'];
    if (type is! String || !coffeeEventTypes.contains(type)) continue;
    final platform = e['platform'] is String ? e['platform'] as String : 'UNKNOWN';
    byPlatform[platform] = (byPlatform[platform] ?? 0) + 1;
    final meta = _meta(e);
    final userId = e['userId'] is String ? e['userId'] as String : null;
    final at = _local(e['timestamp']);
    final id = meta['contributionId'] is String ? meta['contributionId'] as String : null;
    final amount = _int(meta['amountCop']);

    switch (type) {
      case 'COFFEE_SUPPORT_VIEWED':
        views++;
        if (userId != null) viewers.add(userId);
      case 'COFFEE_AMOUNT_SELECTED':
        selections++;
      case 'COFFEE_PAYMENT_INITIATED':
        if (id == null) continue;
        final c = contributionOf(id);
        c.userId ??= userId;
        c.amountCop ??= amount;
        c.initiatedAt ??= at;
      case 'COFFEE_PAYMENT_SUCCESS':
        if (id == null) continue;
        if (meta['verifiedBy'] == null) {
          ignoredUnverified++;
          continue;
        }
        final c = contributionOf(id);
        c.userId ??= userId;
        c.amountCop = amount ?? c.amountCop;
        c.result = 'successful';
        c.resultAt = at;
        c.initiatedAt ??= at;
      case 'COFFEE_PAYMENT_FAILED':
        if (id == null || meta['verifiedBy'] == null) continue;
        final c = contributionOf(id);
        c.userId ??= userId;
        c.amountCop ??= amount;
        if (c.result != 'successful') {
          c.result = 'failed';
          c.resultAt = at;
        }
        c.initiatedAt ??= at;
      case 'COFFEE_PAYMENT_CANCELLED':
        if (id == null) continue;
        final c = contributionOf(id);
        c.userId ??= userId;
        c.amountCop ??= amount;
        if (c.result == 'pending') {
          c.result = 'cancelled';
          c.resultAt = at;
        }
        c.initiatedAt ??= at;
    }
  }

  final counts = {'successful': 0, 'failed': 0, 'cancelled': 0, 'pending': 0};
  final successAmounts = <int>[];
  final distribution = {for (final b in coffeeAmountBuckets) '$b': 0, 'other': 0};
  final successesByUser = <String, int>{};
  final monthly = <String, Map<String, int>>{};
  final daily = <String, Map<String, int>>{};

  Map<String, int> bucket(Map<String, Map<String, int>> map, String key) =>
      map.putIfAbsent(key, () => {
            'initiated': 0, 'successful': 0, 'failed': 0, 'cancelled': 0, 'totalCop': 0,
          });

  for (final c in byId.values) {
    counts[c.result] = counts[c.result]! + 1;
    final started = c.initiatedAt;
    if (started != null) {
      final m = bucket(monthly, '${started.year}-${_two(started.month)}');
      final d = bucket(daily, '${started.year}-${_two(started.month)}-${_two(started.day)}');
      m['initiated'] = m['initiated']! + 1;
      d['initiated'] = d['initiated']! + 1;
    }
    if (c.result == 'pending') continue;
    final when = c.resultAt ?? started;
    if (when == null) continue;
    final m = bucket(monthly, '${when.year}-${_two(when.month)}');
    final d = bucket(daily, '${when.year}-${_two(when.month)}-${_two(when.day)}');
    m[c.result] = m[c.result]! + 1;
    d[c.result] = d[c.result]! + 1;
    if (c.result == 'successful') {
      final amount = c.amountCop ?? 0;
      successAmounts.add(amount);
      m['totalCop'] = m['totalCop']! + amount;
      d['totalCop'] = d['totalCop']! + amount;
      final key = coffeeAmountBuckets.contains(amount) ? '$amount' : 'other';
      distribution[key] = distribution[key]! + 1;
      if (c.userId != null) {
        successesByUser[c.userId!] = (successesByUser[c.userId!] ?? 0) + 1;
      }
    }
  }

  successAmounts.sort();
  final total = successAmounts.fold<int>(0, (a, b) => a + b);
  final successful = counts['successful']!;
  final initiated = byId.length;
  final median = successAmounts.isEmpty
      ? 0
      : successAmounts.length.isOdd
          ? successAmounts[successAmounts.length ~/ 2]
          : ((successAmounts[successAmounts.length ~/ 2 - 1] +
                      successAmounts[successAmounts.length ~/ 2]) /
                  2)
              .round();

  List<Map<String, dynamic>> series(Map<String, Map<String, int>> map, String keyName) {
    final keys = map.keys.toList()..sort();
    return [for (final k in keys) {keyName: k, ...map[k]!}];
  }

  return {
    'views': views,
    'viewers': viewers.length,
    'amountSelections': selections,
    'initiated': initiated,
    'successful': successful,
    'failed': counts['failed'],
    'cancelled': counts['cancelled'],
    'pending': counts['pending'],
    'successRate': _rate(successful, initiated),
    'failedRate': _rate(counts['failed']!, initiated),
    'cancelledRate': _rate(counts['cancelled']!, initiated),
    'pendingRate': _rate(counts['pending']!, initiated),
    'viewToInitiateRate': _rate(initiated, views),
    'totalCop': total,
    'averageCop': successful == 0 ? 0 : (total / successful).round(),
    'medianCop': median,
    'distribution': distribution,
    'contributors': successesByUser.length,
    'repeatContributors': successesByUser.values.where((n) => n > 1).length,
    'monthly': series(monthly, 'month'),
    'daily': series(daily, 'day'),
    'eventsByPlatform': byPlatform,
    'ignoredUnverified': ignoredUnverified,
    'eventCount': events.length,
  };
}
