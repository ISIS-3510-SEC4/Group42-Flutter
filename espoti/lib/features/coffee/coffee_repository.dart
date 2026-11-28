import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../core/compat/firestore_compat.dart';
import '../../core/offline/connectivity_service.dart';
import '../../core/offline/pending_operation.dart';
import '../../core/offline/sync_service.dart';
import '../../models/coffee_contribution.dart';
import 'coffee_config.dart';
import 'coffee_local_store.dart';
import 'coffee_payment_gateway.dart';

/// Data access of "Buy Me a Coffee" (Repository pattern, like
/// MeetingRepository).
///
/// Sources of truth:
///  - Device: [CoffeeLocalStore] (SQLite), so the flow survives closing the
///    app or losing the network.
///  - Server: Firestore `coffee_contributions/{id}`. The app only *creates*
///    the document (status CREATED, through the existing sync outbox) and may
///    mark it CANCELLED. The payment result (APPROVED / DECLINED / VOIDED /
///    ERROR) is written only by the backend after it verifies the
///    transaction with the provider (functions/index.js). The app never
///    trusts the browser redirect or a deep link to decide a result.
class CoffeeRepository {
  CoffeeRepository({
    CoffeeLocalStore? store,
    CoffeePaymentGateway? gateway,
    FirebaseFirestore? firestore,
  })  : _store = store ?? CoffeeLocalStore.instance,
        _gateway = gateway ?? BackendCoffeeGateway(),
        _firestoreOverride = firestore;

  static final CoffeeRepository instance = CoffeeRepository();

  static const String collection = 'coffee_contributions';
  static const Duration _readTimeout = Duration(seconds: 10);

  final CoffeeLocalStore _store;
  final CoffeePaymentGateway _gateway;
  final FirebaseFirestore? _firestoreOverride;

  FirebaseFirestore get _db => _firestoreOverride ?? FirebaseFirestore.instance;

  /// Increments when a stored contribution changes (screens reload).
  final ValueNotifier<int> changes = ValueNotifier<int>(0);

  bool get paymentsConfigured => _gateway.isConfigured;

  String? get _uid => FirebaseAuth.instance.currentUser?.uid;

  bool _recoveryStarted = false;

  // ---------------------------------------------------------------------------
  // Eventual connectivity: recover pending contributions
  // ---------------------------------------------------------------------------

  /// Re-checks pending contributions now and every time the connection
  /// returns. Called once at app start (main.dart). Never marks anything as
  /// paid by itself: it only reads what the backend wrote.
  void startRecovery() {
    if (_recoveryStarted) return;
    _recoveryStarted = true;
    ConnectivityService.instance.isOnline.addListener(() {
      if (ConnectivityService.instance.isOnline.value) {
        unawaited(refreshPending());
      }
    });
    unawaited(refreshPending());
  }

  Future<void>? _refreshing;

  /// Asks the server for the status of every pending contribution of the
  /// signed-in user. Concurrent calls share one run.
  Future<void> refreshPending() => _refreshing ??=
      _refreshPendingOnce().whenComplete(() => _refreshing = null);

  Future<void> _refreshPendingOnce() async {
    final uid = _uid;
    if (uid == null) return;
    final pending = await _store.pending(uid);
    for (final c in pending) {
      await refreshStatus(c);
    }
  }

  // ---------------------------------------------------------------------------
  // Flow
  // ---------------------------------------------------------------------------

  Future<List<CoffeeContribution>> myContributions({int limit = 20}) async {
    final uid = _uid;
    if (uid == null) return const [];
    return _store.forUser(uid, limit: limit);
  }

  /// Step 1: registers a new contribution (works offline). The id is the
  /// idempotency key and the provider reference.
  Future<CoffeeContribution> register(int amountCop) async {
    final uid = _uid;
    if (uid == null) throw StateError('Log in to contribute.');
    final error = CoffeeConfig.validateAmount(amountCop);
    if (error != null) throw ArgumentError(error);

    final now = DateTime.now().millisecondsSinceEpoch;
    final contribution = await _store.save(CoffeeContribution(
      id: const Uuid().v4(),
      userId: uid,
      amountCop: amountCop,
      provider: CoffeeConfig.provider,
      createdAt: now,
      updatedAt: now,
    ));
    // createOnce: retries never create a second document; if the backend
    // created it first, the outbox does nothing.
    await SyncService.instance.enqueue(PendingOperation.create(
      kind: PendingWriteKind.createOnce,
      collection: collection,
      docId: contribution.id,
      ownerUid: uid,
      data: contribution.toFirestoreCreate(),
    ));
    changes.value++;
    return contribution;
  }

  /// Step 2: asks the backend for the signed checkout. Needs connectivity.
  /// On success the contribution is "pending verification" (checkoutOpened),
  /// never "approved".
  Future<CheckoutSession> startCheckout(CoffeeContribution contribution) async {
    if (!await ConnectivityService.instance.check()) {
      throw const CoffeeGatewayException(
          'You are offline. Your contribution is saved; continue when you are back online.',
          retryable: true);
    }
    try {
      final session = await _gateway.createCheckout(contribution);
      await _saveLocal(contribution.copyWith(
        status: CoffeeStatus.checkoutOpened,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
        clearError: true,
      ));
      return session;
    } on CoffeeGatewayException catch (e) {
      await _saveLocal(contribution.copyWith(lastError: e.message));
      rethrow;
    }
  }

  /// The user gives up before paying. Allowed only while no result exists;
  /// the rules accept CANCELLED only from CREATED or CHECKOUT_OPENED.
  Future<CoffeeContribution> cancel(CoffeeContribution contribution) async {
    if (contribution.status.isFinal) return contribution;
    final now = DateTime.now().millisecondsSinceEpoch;
    final saved = await _saveLocal(contribution.copyWith(
      status: CoffeeStatus.cancelled,
      updatedAt: now,
    ));
    if (saved.status == CoffeeStatus.cancelled) {
      await SyncService.instance.enqueue(PendingOperation.create(
        kind: PendingWriteKind.upsert,
        collection: collection,
        docId: contribution.id,
        ownerUid: contribution.userId,
        data: {
          'status': CoffeeStatus.cancelled.wireName,
          'cancelledAtClient': now,
        },
      ));
    }
    return saved;
  }

  /// Reads the server document once and stores what the backend decided.
  /// Offline or on error the local copy is returned unchanged.
  Future<CoffeeContribution> refreshStatus(CoffeeContribution contribution) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    try {
      if (!await ConnectivityService.instance.check()) return contribution;
      final doc = await _db
          .collection(collection)
          .doc(contribution.id)
          .get(const GetOptions(source: Source.server))
          .timeout(_readTimeout);
      final data = doc.data();
      if (data == null) {
        // Not uploaded yet (the outbox will do it): nothing to learn.
        return _saveLocal(contribution.copyWith(lastCheckedAt: now));
      }
      final remote = CoffeeContribution.tryFromFirestore(
          {...FirestoreCompat.plain(data), 'id': doc.id});
      if (remote == null || remote.userId != contribution.userId) {
        return contribution;
      }
      return _saveLocal(remote.copyWith(lastCheckedAt: now));
    } catch (e) {
      debugPrint('Coffee status of ${contribution.id} not refreshed: $e');
      return contribution;
    }
  }

  /// Live status while the user is paying (the backend's webhook updates the
  /// document). Each server value is merged into the local store.
  Stream<CoffeeContribution> watch(CoffeeContribution contribution) {
    return _db
        .collection(collection)
        .doc(contribution.id)
        .snapshots()
        .asyncMap((doc) async {
          final data = doc.data();
          if (data == null) return contribution;
          final remote = CoffeeContribution.tryFromFirestore(
              {...FirestoreCompat.plain(data), 'id': doc.id});
          if (remote == null || remote.userId != contribution.userId) {
            return contribution;
          }
          return _saveLocal(remote);
        });
  }

  Future<CoffeeContribution> _saveLocal(CoffeeContribution c) async {
    final saved = await _store.save(c);
    changes.value++;
    return saved;
  }
}
