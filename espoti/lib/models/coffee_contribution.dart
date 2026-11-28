import '../core/compat/firestore_compat.dart';

/// State of a "Buy Me a Coffee" contribution (Sprint 4).
///
/// Only the payment backend (after verifying the transaction with the
/// provider) may set [approved], [declined], [voided] or [error] in
/// Firestore. The app sets [created], [checkoutOpened] and [cancelled] (the
/// user gave up before paying). A local value is never promoted to a final
/// state: see [CoffeeContribution.merge].
enum CoffeeStatus {
  /// Registered (locally and/or in Firestore); the payment page was not
  /// opened yet.
  created('CREATED'),

  /// The provider's checkout was opened. The result is unknown until the
  /// backend verifies it: shown to the user as "pending verification".
  checkoutOpened('CHECKOUT_OPENED'),

  /// Verified as paid by the backend (the only "successful" state).
  approved('APPROVED'),
  declined('DECLINED'),
  voided('VOIDED'),
  error('ERROR'),

  /// The user cancelled before paying (set by the app).
  cancelled('CANCELLED');

  const CoffeeStatus(this.wireName);

  /// Value stored in Firestore / SQLite (also used by the Kotlin app).
  final String wireName;

  /// No further change is expected.
  bool get isFinal =>
      this == approved ||
      this == declined ||
      this == voided ||
      this == error ||
      this == cancelled;

  /// Final states that only the backend may write.
  bool get isServerVerified =>
      this == approved || this == declined || this == voided || this == error;

  static CoffeeStatus fromWire(Object? value) {
    final normalized = value is String ? value.trim().toUpperCase() : '';
    for (final status in CoffeeStatus.values) {
      if (status.wireName == normalized) return status;
    }
    // PENDING is what the provider reports before a final state.
    if (normalized == 'PENDING') return checkoutOpened;
    return created;
  }
}

/// Where the current [CoffeeContribution.status] comes from.
enum StatusSource {
  /// Written by this device (not verified).
  local,

  /// Read from Firestore, where only the backend writes final states.
  server,
}

/// One voluntary contribution in COP.
///
/// Firestore: `coffee_contributions/{id}`. SQLite: table
/// `coffee_contributions`. No card data, payment credentials or personal
/// data other than the user's uid is stored.
class CoffeeContribution {
  /// uuid v4 generated on the device. It is also the payment reference and
  /// the idempotency key: retries always target the same document and the
  /// same provider reference, so one tap can never create two payments.
  final String id;
  final String userId;

  /// Whole Colombian pesos (COP has no cents in practice; the provider
  /// receives [amountInCents]).
  final int amountCop;
  final String currency;
  final CoffeeStatus status;
  final StatusSource statusSource;

  /// Payment provider, e.g. `WOMPI_SANDBOX`.
  final String provider;

  /// Provider transaction id, known only after the backend verifies it.
  final String? transactionId;
  final int createdAt;
  final int updatedAt;

  /// When the backend confirmed the final state (ms).
  final int? confirmedAt;

  /// Last time the app asked Firestore for the status (ms).
  final int? lastCheckedAt;
  final String? lastError;

  static const String copCurrency = 'COP';

  const CoffeeContribution({
    required this.id,
    required this.userId,
    required this.amountCop,
    this.currency = copCurrency,
    this.status = CoffeeStatus.created,
    this.statusSource = StatusSource.local,
    required this.provider,
    this.transactionId,
    required this.createdAt,
    required this.updatedAt,
    this.confirmedAt,
    this.lastCheckedAt,
    this.lastError,
  });

  /// Reference sent to the provider (same as [id]).
  String get reference => id;
  int get amountInCents => amountCop * 100;

  /// Verified successful payment. A local record never satisfies this.
  bool get isVerifiedSuccess =>
      status == CoffeeStatus.approved && statusSource == StatusSource.server;

  /// Still waiting for a result (shown as "pending verification").
  bool get isPending => !status.isFinal;

  CoffeeContribution copyWith({
    CoffeeStatus? status,
    StatusSource? statusSource,
    String? transactionId,
    int? updatedAt,
    int? confirmedAt,
    int? lastCheckedAt,
    String? lastError,
    bool clearError = false,
  }) =>
      CoffeeContribution(
        id: id,
        userId: userId,
        amountCop: amountCop,
        currency: currency,
        status: status ?? this.status,
        statusSource: statusSource ?? this.statusSource,
        provider: provider,
        transactionId: transactionId ?? this.transactionId,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        confirmedAt: confirmedAt ?? this.confirmedAt,
        lastCheckedAt: lastCheckedAt ?? this.lastCheckedAt,
        lastError: clearError ? null : (lastError ?? this.lastError),
      );

  /// Combines the stored copy with a new one without ever going backwards:
  ///  - a server-verified result always wins and is never replaced by a
  ///    local value;
  ///  - a local state can never become a server-only state (approved,
  ///    declined, voided, error), whatever the caller passes;
  ///  - otherwise the most recent update wins.
  static CoffeeContribution merge(
      CoffeeContribution? existing, CoffeeContribution incoming) {
    var next = incoming;
    if (incoming.statusSource == StatusSource.local &&
        incoming.status.isServerVerified) {
      // Defensive: the app cannot declare a payment result by itself.
      next = incoming.copyWith(status: CoffeeStatus.checkoutOpened);
    }
    if (existing == null) return next;
    if (next.statusSource == StatusSource.server &&
        next.status.isServerVerified) {
      // A verified result always wins (even over a local "cancelled": the
      // user may have paid and closed the page without returning).
      return next.copyWith(lastCheckedAt: next.lastCheckedAt ?? existing.lastCheckedAt);
    }
    if (existing.statusSource == StatusSource.server &&
        existing.status.isServerVerified) {
      // Keep the verified result; only bookkeeping fields may change.
      return existing.copyWith(
        lastCheckedAt: next.lastCheckedAt,
        updatedAt: existing.updatedAt,
      );
    }
    if (existing.status.isFinal && !next.status.isFinal) {
      // A late "pending" (retry, duplicated response) never reopens it.
      return existing.copyWith(lastCheckedAt: next.lastCheckedAt);
    }
    return next.updatedAt >= existing.updatedAt ? next : existing;
  }

  /// SQLite / local JSON row.
  Map<String, Object?> toRow() => {
        'id': id,
        'userId': userId,
        'amountCop': amountCop,
        'currency': currency,
        'status': status.wireName,
        'statusSource': statusSource.name,
        'provider': provider,
        'transactionId': transactionId,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
        'confirmedAt': confirmedAt,
        'lastCheckedAt': lastCheckedAt,
        'lastError': lastError,
      };

  static CoffeeContribution? tryFromRow(Map<String, Object?> row) {
    final id = row['id'];
    final userId = row['userId'];
    final amount = FirestoreCompat.toInt(row['amountCop']);
    if (id is! String || userId is! String || amount == null) return null;
    return CoffeeContribution(
      id: id,
      userId: userId,
      amountCop: amount,
      currency: row['currency'] is String ? row['currency'] as String : copCurrency,
      status: CoffeeStatus.fromWire(row['status']),
      statusSource: row['statusSource'] == StatusSource.server.name
          ? StatusSource.server
          : StatusSource.local,
      provider: row['provider'] is String ? row['provider'] as String : '',
      transactionId:
          row['transactionId'] is String ? row['transactionId'] as String : null,
      createdAt: FirestoreCompat.toInt(row['createdAt']) ?? 0,
      updatedAt: FirestoreCompat.toInt(row['updatedAt']) ?? 0,
      confirmedAt: FirestoreCompat.toInt(row['confirmedAt']),
      lastCheckedAt: FirestoreCompat.toInt(row['lastCheckedAt']),
      lastError: row['lastError'] is String ? row['lastError'] as String : null,
    );
  }

  /// Fields the app writes when it registers the contribution in Firestore
  /// (`coffee_contributions/{id}`). Final states are written only by the
  /// backend. Dates as epoch ms; the sync service adds server timestamps.
  Map<String, dynamic> toFirestoreCreate() => {
        'id': id,
        'userId': userId,
        'amountInCents': amountInCents,
        'amountCop': amountCop,
        'currency': currency,
        'status': CoffeeStatus.created.wireName,
        'provider': provider,
        'reference': reference,
        'platform': 'FLUTTER',
        'createdAtClient': createdAt,
      };

  /// Reads the server document (already passed through FirestoreCompat.plain).
  /// The status is marked as [StatusSource.server].
  static CoffeeContribution? tryFromFirestore(Map<String, dynamic> data) {
    final id = data['id'];
    final userId = data['userId'];
    final cents = FirestoreCompat.toInt(data['amountInCents']);
    final cop = FirestoreCompat.toInt(data['amountCop']) ??
        (cents == null ? null : cents ~/ 100);
    if (id is! String || userId is! String || cop == null) return null;
    final updated = FirestoreCompat.millis(data['updatedAt']) ??
        FirestoreCompat.millis(data['verifiedAt']) ??
        FirestoreCompat.toInt(data['createdAtClient']) ??
        0;
    return CoffeeContribution(
      id: id,
      userId: userId,
      amountCop: cop,
      currency: data['currency'] is String ? data['currency'] as String : copCurrency,
      status: CoffeeStatus.fromWire(data['status']),
      statusSource: StatusSource.server,
      provider: data['provider'] is String ? data['provider'] as String : '',
      transactionId:
          data['transactionId'] is String ? data['transactionId'] as String : null,
      createdAt: FirestoreCompat.toInt(data['createdAtClient']) ??
          FirestoreCompat.millis(data['createdAt']) ??
          0,
      updatedAt: updated,
      confirmedAt: FirestoreCompat.millis(data['verifiedAt']),
    );
  }
}
