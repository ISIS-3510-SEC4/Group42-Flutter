enum AnalyticsEventType {
  recommendationRequested('RECOMMENDATION_REQUESTED'),
  recommendationDisplayed('RECOMMENDATION_DISPLAYED'),
  recommendationViewed('RECOMMENDATION_VIEWED'),
  recommendationSelected('RECOMMENDATION_SELECTED'),
  recommendationDecision('RECOMMENDATION_DECISION'),
  recommendationLoaded('RECOMMENDATION_LOADED'),
  planningStepStarted('PLANNING_STEP_STARTED'),
  planningStepCompleted('PLANNING_STEP_COMPLETED'),
  planningFlowAbandoned('PLANNING_FLOW_ABANDONED'),
  planningFlowCompleted('PLANNING_FLOW_COMPLETED'),
  featureUsed('FEATURE_USED'),
  filterUsed('FILTER_USED'),
  meetingCreated('MEETING_CREATED'),

  // Sprint 4 · Buy Me a Coffee business question. The app writes the funnel
  // events; SUCCESS and FAILED are written ONLY by the payment backend after
  // verifying the transaction (firestore.rules does not let clients create
  // them), so they always correspond to a verified result.
  coffeeSupportViewed('COFFEE_SUPPORT_VIEWED'),
  coffeeAmountSelected('COFFEE_AMOUNT_SELECTED'),
  coffeePaymentInitiated('COFFEE_PAYMENT_INITIATED'),
  coffeePaymentSuccess('COFFEE_PAYMENT_SUCCESS'),
  coffeePaymentFailed('COFFEE_PAYMENT_FAILED'),
  coffeePaymentCancelled('COFFEE_PAYMENT_CANCELLED'),
  draftCreated('DRAFT_CREATED'),
  draftCompleted('DRAFT_COMPLETED');

  const AnalyticsEventType(this.wireName);

  /// Name stored in Firestore, shared with the Kotlin app.
  final String wireName;
}

/// Same shape as the Kotlin AnalyticsEvent so both apps write to one collection.
class AnalyticsEvent {
  final String id;
  final AnalyticsEventType eventType;
  final String userId;
  final DateTime timestamp;
  final String sessionId;
  final String platform;
  final String? meetingId;
  final String? placeId;
  final String? step;
  final int? durationMs;
  final Map<String, Object?> metadata;

  const AnalyticsEvent({
    required this.id,
    required this.eventType,
    required this.userId,
    required this.timestamp,
    required this.sessionId,
    this.platform = 'FLUTTER',
    this.meetingId,
    this.placeId,
    this.step,
    this.durationMs,
    this.metadata = const {},
  });

  Map<String, Object?> toMap() => {
        'id': id,
        'eventType': eventType.wireName,
        'userId': userId,
        'timestamp': timestamp,
        'sessionId': sessionId,
        'platform': platform,
        'meetingId': meetingId,
        'placeId': placeId,
        'step': step,
        'durationMs': durationMs,
        'metadata': metadata,
      };
}
