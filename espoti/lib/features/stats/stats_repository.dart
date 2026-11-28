import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import '../../core/cache/timed_cache.dart';
import '../../core/offline/connectivity_service.dart';
import '../../core/offline/local_store.dart';
import '../../core/services/meeting_repository.dart';
import '../../core/services/meeting_voting_service.dart';
import '../../models/meeting_record.dart';
import 'stats_aggregator.dart';

/// Aggregated stats plus where they came from.
class StatsResult {
  final Map<String, dynamic> stats;

  /// Served from memory or the persisted snapshot (no recomputation).
  final bool fromCache;

  /// Built without server access; may be outdated.
  final bool stale;

  /// When the stats were computed.
  final DateTime computedAt;

  const StatsResult(
    this.stats, {
    required this.computedAt,
    this.fromCache = false,
    this.stale = false,
  });

  StatsResult asCached() => StatsResult(stats,
      computedAt: computedAt, fromCache: true, stale: stale);
}

/// My Stats data source.
///
/// Read order: memory (TTL 5 min) -> persisted snapshot when offline ->
/// compute. Computing gathers own and invited meetings concurrently and
/// aggregates them on a background isolate with `compute`.
class StatsRepository {
  StatsRepository._();
  static final StatsRepository instance = StatsRepository._();

  static const Duration ttl = Duration(minutes: 5);
  static const Duration _loadTimeout = Duration(seconds: 15);

  final TimedCache<StatsResult> _memory = TimedCache(ttl: ttl);

  static String snapshotKey(String uid) => 'user_stats_v1_$uid';

  /// Drops the in-memory stats so the next load recomputes.
  void invalidate() => _memory.invalidate();

  Future<StatsResult?> load({bool forceRefresh = false}) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return null;
    final uid = user.uid;

    // 1) Memory cache.
    if (!forceRefresh) {
      final hit = _memory.get(uid);
      if (hit != null) return hit.asCached();
    }

    // 2) Offline: last persisted snapshot.
    final online = await ConnectivityService.instance.check();
    if (!online) {
      final snapshot = await _readSnapshot(uid);
      if (snapshot != null) {
        _memory.put(uid, snapshot);
        return snapshot;
      }
    }

    // 3) Compute from local/remote meetings.
    try {
      final result = await _compute(uid, user.email, online: online);
      _memory.put(uid, result);
      if (!result.stale) unawaited(_writeSnapshot(uid, result));
      return result;
    } catch (e) {
      debugPrint('StatsRepository compute failed: $e');
      final snapshot = await _readSnapshot(uid);
      if (snapshot != null) return snapshot;
      rethrow;
    }
  }

  Future<StatsResult> _compute(String uid, String? email,
      {required bool online}) async {
    final voting = MeetingVotingService.instance;
    // Own and invited meetings are gathered concurrently.
    final (own, invited) = await (
      MeetingRepository.instance.myMeetings(forceRefresh: online),
      voting
          .refresh()
          .timeout(_loadTimeout)
          .then((_) => voting.overview.value.invited)
          .catchError((Object e) {
        debugPrint('Stats: invited meetings not refreshed: $e');
        return voting.overview.value.invited;
      }),
    ).wait;

    // Merge by id; own meetings win.
    final byId = <String, MeetingRecord>{
      for (final m in invited) m.id: m,
      for (final m in own.meetings) m.id: m,
    };
    final now = DateTime.now();
    final input = <String, dynamic>{
      'uid': uid,
      'email': email ?? '',
      'nowMs': now.millisecondsSinceEpoch,
      'meetings': [for (final m in byId.values) m.toJson()],
    };

    // Aggregation runs on a background isolate.
    final stats = await compute(aggregateUserStats, input);
    return StatsResult(
      stats,
      computedAt: now,
      stale: !online || own.stale || voting.overview.value.offline,
    );
  }

  Future<StatsResult?> _readSnapshot(String uid) async {
    try {
      final raw = await LocalStore.instance.readJson(snapshotKey(uid));
      if (raw is! Map) return null;
      final payload = raw['payload'];
      final computedAt = (raw['computedAt'] as num?)?.toInt();
      if (payload is! Map || computedAt == null) return null;
      return StatsResult(
        Map<String, dynamic>.from(payload),
        computedAt: DateTime.fromMillisecondsSinceEpoch(computedAt),
        fromCache: true,
        stale: true,
      );
    } catch (e) {
      debugPrint('Stats snapshot not readable: $e');
      return null;
    }
  }

  Future<void> _writeSnapshot(String uid, StatsResult result) async {
    try {
      await LocalStore.instance.writeJson(snapshotKey(uid), {
        'payload': result.stats,
        'computedAt': result.computedAt.millisecondsSinceEpoch,
      });
    } catch (e) {
      debugPrint('Stats snapshot not saved: $e');
    }
  }
}
