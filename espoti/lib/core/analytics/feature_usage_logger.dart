import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import 'analytics_event_factory.dart';
import 'analytics_repository.dart';

/// Logs FEATURE_USED events (BQ Type 3). Fire-and-forget: analytics must
/// never break the UI, and Firestore queues the write while offline.
class FeatureUsageLogger {
  FeatureUsageLogger._();

  static final FeatureUsageLogger instance = FeatureUsageLogger._();

  static const String calendar = 'CALENDAR';

  final AnalyticsEventFactory _factory =
      AnalyticsEventFactory(sessionId: const Uuid().v4());

  void log(String feature,
      {String? meetingId, Map<String, Object?> extra = const {}}) {
    final String? uid;
    try {
      uid = FirebaseAuth.instance.currentUser?.uid;
    } catch (_) {
      return; // Firebase not initialized (e.g. tests).
    }
    if (uid == null) return;
    final event = _factory.featureUsed(uid,
        feature: feature, meetingId: meetingId, extra: extra);
    try {
      FirestoreAnalyticsRepository().saveEvent(event).catchError((Object e) {
        debugPrint('Analytics event not stored: $e');
      });
    } catch (e) {
      debugPrint('Analytics event not stored: $e');
    }
  }
}
