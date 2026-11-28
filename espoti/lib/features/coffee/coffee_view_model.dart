import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../core/analytics/coffee_analytics_tracker.dart';
import '../../models/coffee_contribution.dart';
import 'coffee_config.dart';
import 'coffee_payment_gateway.dart';
import 'coffee_repository.dart';

/// What the "Buy Me a Coffee" screen is showing.
enum CoffeeFlowState {
  /// Choosing an amount.
  selecting,

  /// Saving the contribution (device + outbox).
  registering,

  /// Asking the backend for the signed checkout and opening it.
  openingCheckout,

  /// The payment page was opened; waiting for the backend's verification.
  awaitingVerification,

  /// Saved while offline: the payment can start when back online.
  savedOffline,

  /// No backend configured: registered as a prototype, no payment page.
  prototype,

  /// Backend verified the payment.
  approved,

  /// Backend reported declined / voided / error.
  failed,

  /// The user cancelled before paying.
  cancelled,
}

typedef UrlLauncher = Future<bool> Function(Uri url);

/// ViewModel (MVVM) of the "Buy Me a Coffee" screen.
///
/// The view only renders [state] / getters and forwards taps. Rules that
/// matter for the Viva Voce:
///  - Contributing is voluntary and never blocks any other feature.
///  - [CoffeeFlowState.approved] is reached only from a contribution whose
///    status came from the server ([CoffeeContribution.isVerifiedSuccess]).
///    Coming back to the app, a redirect or a deep link never sets it.
///  - One active contribution at a time: tapping "Continue" twice reuses it
///    (same id = same provider reference), so no duplicated payment.
///  - The app being closed mid-payment is handled: [start] restores the
///    pending contribution from SQLite and re-checks it.
class CoffeeViewModel extends ChangeNotifier with WidgetsBindingObserver {
  CoffeeViewModel({
    CoffeeRepository? repository,
    required UrlLauncher launcher,
    CoffeeAnalyticsTracker? tracker,
  })  : _repository = repository ?? CoffeeRepository.instance,
        _launcher = launcher,
        _tracker = tracker ?? CoffeeAnalyticsTracker();

  final CoffeeRepository _repository;
  final UrlLauncher _launcher;

  /// Coffee business question: funnel events (viewed → amount → initiated
  /// → cancelled). Success/failure events come only from the backend.
  final CoffeeAnalyticsTracker _tracker;

  CoffeeFlowState _state = CoffeeFlowState.selecting;
  int? _selectedAmount = CoffeeConfig.suggestedAmountsCop[1];
  String _customText = '';
  bool _customSelected = false;
  CoffeeContribution? _active;
  List<CoffeeContribution> _history = const [];
  String? _message;
  StreamSubscription<CoffeeContribution>? _watch;
  bool _started = false;
  bool _disposed = false;

  CoffeeFlowState get state => _state;
  CoffeeContribution? get active => _active;
  List<CoffeeContribution> get history => _history;
  String? get message => _message;
  bool get paymentsConfigured => _repository.paymentsConfigured;
  bool get busy =>
      _state == CoffeeFlowState.registering ||
      _state == CoffeeFlowState.openingCheckout;
  bool get customSelected => _customSelected;
  String get customText => _customText;
  int? get selectedSuggested => _customSelected ? null : _selectedAmount;

  /// Amount that would be contributed now.
  int? get amount =>
      _customSelected ? int.tryParse(_customText.trim()) : _selectedAmount;

  String? get amountError => CoffeeConfig.validateAmount(amount);

  /// Amount selection is locked while a contribution is in progress.
  bool get canChangeAmount =>
      !busy && (_active == null || _active!.status.isFinal);

  Future<void> start() async {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    _repository.changes.addListener(_reloadHistory);
    _tracker.viewed(paymentsConfigured: _repository.paymentsConfigured);
    await _reloadHistory();
    // App closed during a payment: resume the most recent pending one.
    final pending = _history.where((c) => c.isPending).toList();
    if (pending.isNotEmpty) {
      _apply(pending.first);
      await checkStatus();
    }
  }

  void selectAmount(int amountCop) {
    if (!canChangeAmount) return;
    _customSelected = false;
    _selectedAmount = amountCop;
    _tracker.amountSelected(amountCop, suggested: true);
    _resetIfFinished();
    _notify();
  }

  void selectCustom() {
    if (!canChangeAmount) return;
    _customSelected = true;
    _resetIfFinished();
    _notify();
  }

  void setCustomText(String text) {
    _customText = text.replaceAll(RegExp(r'[^0-9]'), '');
    _notify();
  }

  /// Registers (if needed) and opens the provider's checkout.
  Future<void> continueToPayment() async {
    if (busy) return; // double tap
    final value = amount;
    if (_active == null || _active!.status.isFinal) {
      if (CoffeeConfig.validateAmount(value) != null) {
        _message = amountError;
        _notify();
        return;
      }
      _set(CoffeeFlowState.registering, message: null);
      try {
        // A typed amount is recorded once, when it is confirmed.
        if (_customSelected) _tracker.amountSelected(value!, suggested: false);
        _active = await _repository.register(value!);
        _tracker.initiated(_active!.id, _active!.amountCop, _active!.provider);
      } catch (e) {
        _set(CoffeeFlowState.selecting,
            message: 'Your contribution could not be saved. Try again.');
        return;
      }
    }
    final contribution = _active!;
    if (!_repository.paymentsConfigured) {
      _set(CoffeeFlowState.prototype,
          message:
              'Prototype mode: the contribution was registered but no payment page is opened '
              'because the verification backend is not configured. Nothing is charged '
              'and it will not be shown as paid.');
      return;
    }
    _set(CoffeeFlowState.openingCheckout, message: null);
    try {
      final session = await _repository.startCheckout(contribution);
      final opened = await _launcher(session.checkoutUrl);
      _active = await _repository.refreshStatus(contribution);
      _apply(_active!,
          message: opened
              ? 'Complete the payment on the Wompi page. When you come back we will check the result.'
              : 'The payment page could not be opened. Tap "Open payment page" to try again.');
      _listen(contribution);
    } on CoffeeGatewayException catch (e) {
      _set(e.retryable ? CoffeeFlowState.savedOffline : CoffeeFlowState.failed,
          message: e.message);
    } catch (e) {
      // E.g. url_launcher without a browser: never leave the screen "busy".
      debugPrint('Coffee checkout could not be opened: $e');
      final current = _active;
      if (current != null) {
        _apply(current,
            message: 'The payment page could not be opened. Try again.');
      } else {
        _set(CoffeeFlowState.selecting, message: 'Something went wrong. Try again.');
      }
    }
  }

  /// Reads the backend's verdict now (also called when the app resumes).
  Future<void> checkStatus() async {
    final current = _active;
    if (current == null || busy) return;
    final updated = await _repository.refreshStatus(current);
    if (_disposed) return;
    _apply(updated);
  }

  Future<void> cancelActive() async {
    final current = _active;
    if (current == null || busy) return;
    final saved = await _repository.cancel(current);
    if (_disposed) return;
    if (saved.status == CoffeeStatus.cancelled) {
      _tracker.cancelled(saved.id, saved.amountCop);
    }
    _apply(saved);
  }

  /// Back to the amount selection after a final result.
  void startOver() {
    _watch?.cancel();
    _watch = null;
    _active = null;
    _set(CoffeeFlowState.selecting, message: null);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The user comes back from the payment page: ask the server (never
    // assume the payment succeeded because the user returned).
    if (state == AppLifecycleState.resumed && (_active?.isPending ?? false)) {
      unawaited(checkStatus());
    }
  }

  void _listen(CoffeeContribution contribution) {
    _watch?.cancel();
    _watch = _repository.watch(contribution).listen(
      (c) {
        if (_disposed || _active?.id != c.id) return;
        _apply(c);
        if (c.status.isFinal) {
          _watch?.cancel();
          _watch = null;
        }
      },
      onError: (Object e) => debugPrint('Coffee watch error: $e'),
    );
  }

  /// Maps a stored contribution to the screen state.
  void _apply(CoffeeContribution c, {String? message}) {
    _active = c;
    final CoffeeFlowState next;
    if (c.isVerifiedSuccess) {
      next = CoffeeFlowState.approved;
    } else {
      switch (c.status) {
        case CoffeeStatus.declined:
        case CoffeeStatus.voided:
        case CoffeeStatus.error:
          next = CoffeeFlowState.failed;
        case CoffeeStatus.cancelled:
          next = CoffeeFlowState.cancelled;
        case CoffeeStatus.checkoutOpened:
          next = CoffeeFlowState.awaitingVerification;
        case CoffeeStatus.approved:
          // Approved but not from the server: never shown as paid.
          next = CoffeeFlowState.awaitingVerification;
        case CoffeeStatus.created:
          next = _repository.paymentsConfigured
              ? CoffeeFlowState.savedOffline
              : CoffeeFlowState.prototype;
      }
    }
    _set(next, message: message ?? _defaultMessage(next, c));
  }

  String? _defaultMessage(CoffeeFlowState state, CoffeeContribution c) {
    switch (state) {
      case CoffeeFlowState.approved:
        return 'Thank you! Your contribution of ${CoffeeConfig.formatCop(c.amountCop)} was verified.';
      case CoffeeFlowState.failed:
        return 'The payment was not completed (${c.status.wireName.toLowerCase()}). Nothing was charged.';
      case CoffeeFlowState.cancelled:
        return 'Contribution cancelled. Thanks anyway for using Espoti!';
      case CoffeeFlowState.awaitingVerification:
        return 'Pending verification. We only confirm a contribution when the payment provider does.';
      case CoffeeFlowState.savedOffline:
        return 'Your contribution is saved. Continue to payment when you are online.';
      default:
        return null;
    }
  }

  void _resetIfFinished() {
    if (_active != null && _active!.status.isFinal) {
      _active = null;
      _state = CoffeeFlowState.selecting;
      _message = null;
    }
  }

  Future<void> _reloadHistory() async {
    final list = await _repository.myContributions();
    if (_disposed) return;
    _history = list;
    _notify();
  }

  void _set(CoffeeFlowState state, {String? message}) {
    _state = state;
    _message = message;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _watch?.cancel();
    if (_started) {
      WidgetsBinding.instance.removeObserver(this);
      _repository.changes.removeListener(_reloadHistory);
    }
    super.dispose();
  }
}
