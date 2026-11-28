import 'package:uuid/uuid.dart';

import '../../models/analytics_event.dart';

/// Factory Method: single place that builds every [AnalyticsEvent].
class AnalyticsEventFactory {
  AnalyticsEventFactory({
    required this.sessionId,
    DateTime Function()? clock,
    String Function()? idGenerator,
  })  : _clock = clock ?? DateTime.now,
        _idGenerator = idGenerator ?? (() => const Uuid().v4());

  final String sessionId;
  final DateTime Function() _clock;
  final String Function() _idGenerator;

  AnalyticsEvent _create(
    AnalyticsEventType type,
    String userId, {
    String? meetingId,
    String? placeId,
    String? step,
    int? durationMs,
    Map<String, Object?> metadata = const {},
    String? id,
  }) {
    return AnalyticsEvent(
      id: id ?? _idGenerator(),
      eventType: type,
      userId: userId,
      timestamp: _clock(),
      sessionId: sessionId,
      meetingId: meetingId,
      placeId: placeId,
      step: step,
      durationMs: durationMs,
      metadata: metadata,
    );
  }

  /// [durationMs]: time to calculate and display the list (BQ type 1).
  AnalyticsEvent recommendationDisplayed(
    String userId, {
    required String requestId,
    required int resultCount,
    String? meetingId,
    int? durationMs,
  }) =>
      _create(
        AnalyticsEventType.recommendationDisplayed,
        userId,
        meetingId: meetingId,
        durationMs: durationMs,
        metadata: {'requestId': requestId, 'resultCount': resultCount},
      );

  AnalyticsEvent recommendationViewed(
    String userId, {
    required String requestId,
    required String placeId,
    String? meetingId,
  }) =>
      _create(
        AnalyticsEventType.recommendationViewed,
        userId,
        meetingId: meetingId,
        placeId: placeId,
        metadata: {'requestId': requestId},
      );

  AnalyticsEvent recommendationSelected(
    String userId, {
    required String requestId,
    required String placeId,
    required int viewedCount,
    String? meetingId,
  }) =>
      _create(
        AnalyticsEventType.recommendationSelected,
        userId,
        meetingId: meetingId,
        placeId: placeId,
        metadata: {'requestId': requestId, 'viewedCount': viewedCount},
      );

  /// Business question type 1: one event per loaded list of recommendations,
  /// with the fallback data it used (empty when everything came live).
  AnalyticsEvent recommendationLoaded(
    String userId, {
    required List<String> fallbacks,
    String? meetingId,
  }) =>
      _create(
        AnalyticsEventType.recommendationLoaded,
        userId,
        meetingId: meetingId,
        metadata: {'fallbacks': fallbacks},
      );

  /// Meeting drafts: first local save of a draft. Id derived from the draft
  /// id so it is recorded once.
  AnalyticsEvent draftCreated(String userId, {required String draftId}) =>
      _create(
        AnalyticsEventType.draftCreated,
        userId,
        step: 'MEETING_DRAFTS',
        metadata: {'draftId': draftId},
        id: 'draft_created_$draftId',
      );

  /// Meeting drafts: a meeting was created from a draft.
  AnalyticsEvent draftCompleted(
    String userId, {
    required String draftId,
    required String meetingId,
  }) =>
      _create(
        AnalyticsEventType.draftCompleted,
        userId,
        meetingId: meetingId,
        step: 'MEETING_DRAFTS',
        metadata: {'draftId': draftId, 'meetingId': meetingId},
        id: 'draft_completed_$draftId',
    );
  
  /// Business question type 3: a core feature was used (e.g. CALENDAR, STATS).
  AnalyticsEvent featureUsed(
    String userId, {
    required String feature,
    String? meetingId,
    Map<String, Object?> extra = const {},
  }) =>
      _create(
        AnalyticsEventType.featureUsed,
        userId,
        meetingId: meetingId,
        metadata: {...extra, 'feature': feature},
      );

  /// Business question type 4. One event per meeting: the id is derived from
  /// the meeting id, so retries and edits never create a second event.
  AnalyticsEvent meetingCreated(
    String userId, {
    required String meetingId,
    required Map<String, Object?> metadata,
  }) =>
      _create(
        AnalyticsEventType.meetingCreated,
        userId,
        meetingId: meetingId,
        metadata: metadata,
        id: 'meeting_created_$meetingId',
      );

  /// Business question (VV2): planning funnel events. Every event carries the
  /// planning attempt id in `metadata.attemptId` so one attempt can be
  /// followed from its first step to its end (completed or abandoned).
  /// Pass [id] to make the event idempotent (e.g. one end event per attempt).
  AnalyticsEvent planningEvent(
    AnalyticsEventType type,
    String userId, {
    required String attemptId,
    required String step,
    String? meetingId,
    int? durationMs,
    Map<String, Object?> metadata = const {},
    String? id,
    DateTime? at,
  }) {
    final event = _create(
      type,
      userId,
      meetingId: meetingId,
      step: step,
      durationMs: durationMs,
      metadata: {'attemptId': attemptId, ...metadata},
      id: id,
    );
    if (at == null) return event;
    return AnalyticsEvent(
      id: event.id,
      eventType: event.eventType,
      userId: event.userId,
      timestamp: at,
      sessionId: event.sessionId,
      meetingId: event.meetingId,
      placeId: event.placeId,
      step: event.step,
      durationMs: event.durationMs,
      metadata: event.metadata,
    );
  }

  /// Sprint 4 · Buy Me a Coffee funnel event. `metadata.contributionId`
  /// links the events of one contribution. Pass [id] to make it idempotent
  /// (one INITIATED / CANCELLED per contribution). Never contains card data
  /// or personal data: only ids, the amount in COP and the provider.
  AnalyticsEvent coffeeEvent(
    AnalyticsEventType type,
    String userId, {
    String? contributionId,
    int? amountCop,
    Map<String, Object?> metadata = const {},
    String? id,
  }) =>
      _create(
        type,
        userId,
        metadata: {
          if (contributionId != null) 'contributionId': contributionId,
          if (amountCop != null) 'amountCop': amountCop,
          ...metadata,
        },
        id: id,
      );
}
