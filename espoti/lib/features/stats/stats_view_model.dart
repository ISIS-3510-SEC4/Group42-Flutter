import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../core/analytics/analytics_event_factory.dart';
import '../../core/analytics/analytics_repository.dart';
import '../../core/offline/connectivity_service.dart';
import '../../core/services/meeting_repository.dart';
import 'stats_repository.dart';

enum StatsStatus { loading, ready, error }

/// ViewModel of the My Stats screen.
///
/// Refreshes automatically when connectivity comes back and invalidates the
/// cached stats whenever the user's meetings change.
class StatsViewModel extends ChangeNotifier {
  StatsViewModel({StatsRepository? repository})
      : _repository = repository ?? StatsRepository.instance;

  final StatsRepository _repository;

  StatsStatus _status = StatsStatus.loading;
  StatsResult? _result;
  String? _error;
  bool _started = false;
  bool _disposed = false;
  bool _wasOnline = true;
  bool _loading = false;
  bool _reloadQueued = false;

  StatsStatus get status => _status;
  String? get error => _error;
  bool get hasData => _result != null;
  Map<String, dynamic> get stats => _result?.stats ?? const {};
  bool get stale => _result?.stale ?? false;
  bool get fromCache => _result?.fromCache ?? false;

  /// "HH:mm" of the last computation, or null.
  String? get savedAtLabel {
    final at = _result?.computedAt;
    if (at == null) return null;
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(at.hour)}:${two(at.minute)}';
  }

  int get totalMeetings =>
      ((stats['totals'] as Map?)?['total'] as num?)?.toInt() ?? 0;

  void start() {
    if (_started) return;
    _started = true;
    final online = ConnectivityService.instance.isOnline;
    _wasOnline = online.value;
    online.addListener(_onConnectivityChange);
    MeetingRepository.instance.changes.addListener(_onMeetingsChange);
    _logOpened();
    load();
  }

  Future<void> refresh() => load(force: true);

  Future<void> retry() => load(force: true);

  Future<void> load({bool force = false}) async {
    if (_loading) {
      // Reload once the current load finishes.
      _reloadQueued = true;
      return;
    }
    _loading = true;
    if (_result == null) {
      _status = StatsStatus.loading;
      _notify();
    }
    try {
      final result = await _repository.load(forceRefresh: force);
      if (result != null) _result = result;
      _error = null;
      _status = StatsStatus.ready;
    } catch (e) {
      debugPrint('StatsViewModel load failed: $e');
      _error = 'Your stats could not be loaded.';
      _status = StatsStatus.error;
    }
    _loading = false;
    _notify();
    if (_reloadQueued && !_disposed) {
      _reloadQueued = false;
      await load(force: true);
    }
  }

  // Eventual connectivity: recompute once the device is back online.
  void _onConnectivityChange() {
    final online = ConnectivityService.instance.isOnline.value;
    if (online && !_wasOnline) load(force: true);
    _wasOnline = online;
  }

  void _onMeetingsChange() {
    _repository.invalidate();
    load();
  }

  // One FEATURE_USED event per screen open (same as the Kotlin app).
  void _logOpened() {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    final event = AnalyticsEventFactory(sessionId: const Uuid().v4())
        .featureUsed(uid, feature: 'STATS');
    FirestoreAnalyticsRepository().saveEvent(event).catchError((Object error) {
      debugPrint('Analytics event not stored: $error');
    });
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    if (_started) {
      ConnectivityService.instance.isOnline
          .removeListener(_onConnectivityChange);
      MeetingRepository.instance.changes.removeListener(_onMeetingsChange);
    }
    super.dispose();
  }
}
