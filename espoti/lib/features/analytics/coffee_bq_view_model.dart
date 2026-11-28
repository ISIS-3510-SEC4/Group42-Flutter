import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';

import '../../core/analytics/coffee_aggregator.dart';
import '../../core/analytics/platform_scope.dart';
import '../../core/compat/firestore_compat.dart';
import '../../core/concurrency/analytics_worker.dart';

/// ViewModel (MVVM) of the coffee business question in the analytics
/// dashboard (Sprint 4 · Laura Sofia Vallejo).
///
/// Pipeline (same single database as the other BQs):
///  1. Capture: CoffeeAnalyticsTracker (app) and the payment backend (result
///     events) write to Firestore `analytics_events`.
///  2. Query: one real-time listener per platform of [PlatformScope]
///     (`platform == X` and `eventType in coffeeEventTypes`).
///  3. Processing/aggregation: [aggregateCoffeeContributions] in the
///     long-lived background isolate ([AnalyticsWorker.runLatest]): one
///     isolate for every snapshot, and an older result never overwrites a
///     newer one.
///  4. Presentation: CoffeeContributionsContent observes this notifier.
class CoffeeBqViewModel extends ChangeNotifier {
  CoffeeBqViewModel({
    FirebaseFirestore? firestore,
    PlatformScope scope = PlatformScope.all,
    AnalyticsWorker? worker,
  })  : _firestore = firestore,
        _scope = scope,
        _worker = worker ?? AnalyticsWorker.instance;

  static const String _channel = 'coffee_bq';

  final FirebaseFirestore? _firestore;
  final AnalyticsWorker _worker;
  PlatformScope _scope;

  final Map<String, StreamSubscription<QuerySnapshot<Map<String, dynamic>>>>
      _subscriptions = {};
  final Map<String, List<Map<String, dynamic>>> _docsByPlatform = {};
  final Map<String, bool> _fromCacheByPlatform = {};

  Map<String, dynamic> _data = const {};
  bool _loading = true;
  String? _error;
  bool _disposed = false;

  Map<String, dynamic> get data => _data;
  bool get loading => _loading;
  String? get error => _error;
  bool get fromCache => _fromCacheByPlatform.values.any((v) => v);
  PlatformScope get scope => _scope;

  Query<Map<String, dynamic>> _queryFor(String platform) =>
      (_firestore ?? FirebaseFirestore.instance)
          .collection('analytics_events')
          .where('platform', isEqualTo: platform)
          .where('eventType', whereIn: coffeeEventTypes);

  void start() {
    for (final platform in _scope.platforms) {
      _subscriptions[platform] ??= _queryFor(platform)
          .snapshots(includeMetadataChanges: true)
          .listen((snap) => _onSnapshot(platform, snap), onError: _onError);
    }
  }

  void setScope(PlatformScope scope) {
    if (scope == _scope) return;
    _scope = scope;
    _restart();
  }

  Future<void> refresh() async {
    try {
      await Future.wait([
        for (final platform in _scope.platforms)
          _queryFor(platform)
              .get(const GetOptions(source: Source.server))
              .timeout(const Duration(seconds: 15))
              .then((snap) => _onSnapshot(platform, snap)),
      ]);
    } catch (e) {
      _onError(e);
    }
  }

  Future<void> _onSnapshot(
      String platform, QuerySnapshot<Map<String, dynamic>> snap) async {
    _docsByPlatform[platform] = [
      for (final d in snap.docs) FirestoreCompat.plain(d.data()),
    ];
    _fromCacheByPlatform[platform] = snap.metadata.isFromCache;
    final events = [for (final p in _scope.platforms) ...?_docsByPlatform[p]];
    try {
      final result = await _worker.runLatest<List<Map<String, dynamic>>, Map<String, dynamic>>(
          _channel, aggregateCoffeeContributions, events);
      if (_disposed || result == null) return; // superseded by a newer snapshot
      _data = result;
      _loading = false;
      _error = null;
      _notify();
    } catch (e) {
      _onError(e);
    }
  }

  void _onError(Object error) {
    debugPrint('CoffeeBqViewModel: $error');
    _error = error is FirebaseException && error.code == 'permission-denied'
        ? 'No permission to read the coffee events. Publish the Sprint 4 Firestore rules.'
        : 'The contribution data could not be loaded.';
    _loading = false;
    _notify();
  }

  void _restart() {
    for (final s in _subscriptions.values) {
      s.cancel();
    }
    _subscriptions.clear();
    _docsByPlatform.clear();
    _fromCacheByPlatform.clear();
    _worker.invalidate(_channel);
    _loading = true;
    _notify();
    start();
  }

  void retry() => _restart();

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final s in _subscriptions.values) {
      s.cancel();
    }
    _worker.invalidate(_channel);
    super.dispose();
  }
}
