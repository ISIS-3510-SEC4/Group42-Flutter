import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../models/analytics_event.dart';
import 'analytics_event_factory.dart';
import 'analytics_repository.dart';

/// Sprint 4 · Coffee business question: "What is the contribution behavior
/// of Espoti users, and how does it evolve over time?" (Type 4).
///
/// Capture (app side), reusing the existing pipeline (AnalyticsEventFactory
/// → FirestoreAnalyticsRepository → offline outbox → `analytics_events`):
///  - COFFEE_SUPPORT_VIEWED     each time the screen is opened (random id).
///  - COFFEE_AMOUNT_SELECTED    each amount choice (random id).
///  - COFFEE_PAYMENT_INITIATED  once per contribution: id
///                              `coffee_<contributionId>_initiated`.
///  - COFFEE_PAYMENT_CANCELLED  once per contribution: id
///                              `coffee_<contributionId>_cancelled`.
/// COFFEE_PAYMENT_SUCCESS / FAILED are written by the backend only, with id
/// `coffee_<contributionId>_result`, after verifying the payment
/// (functions/index.js). Deterministic ids + createOnce = no duplicates even
/// with retries or offline replays.
class CoffeeAnalyticsTracker {
  CoffeeAnalyticsTracker({
    AnalyticsRepository? repository,
    AnalyticsEventFactory? factory,
    String? Function()? currentUserId,
  })  : _repository = repository ?? FirestoreAnalyticsRepository(),
        _factory = factory ?? AnalyticsEventFactory(sessionId: const Uuid().v4()),
        _currentUserId =
            currentUserId ?? (() => FirebaseAuth.instance.currentUser?.uid);

  final AnalyticsRepository _repository;
  final AnalyticsEventFactory _factory;
  final String? Function() _currentUserId;

  void viewed({required bool paymentsConfigured}) => _emit(
        AnalyticsEventType.coffeeSupportViewed,
        metadata: {'paymentsConfigured': paymentsConfigured},
      );

  void amountSelected(int amountCop, {required bool suggested}) => _emit(
        AnalyticsEventType.coffeeAmountSelected,
        amountCop: amountCop,
        metadata: {'suggested': suggested},
      );

  void initiated(String contributionId, int amountCop, String provider) => _emit(
        AnalyticsEventType.coffeePaymentInitiated,
        contributionId: contributionId,
        amountCop: amountCop,
        metadata: {'provider': provider},
        id: 'coffee_${contributionId}_initiated',
      );

  void cancelled(String contributionId, int amountCop) => _emit(
        AnalyticsEventType.coffeePaymentCancelled,
        contributionId: contributionId,
        amountCop: amountCop,
        id: 'coffee_${contributionId}_cancelled',
      );

  // Analytics must never break the UI.
  void _emit(
    AnalyticsEventType type, {
    String? contributionId,
    int? amountCop,
    Map<String, Object?> metadata = const {},
    String? id,
  }) {
    final userId = _currentUserId();
    if (userId == null) return;
    final event = _factory.coffeeEvent(type, userId,
        contributionId: contributionId, amountCop: amountCop, metadata: metadata, id: id);
    _repository.saveEvent(event).catchError((Object e) {
      debugPrint('Coffee analytics event not stored: $e');
    });
  }
}
