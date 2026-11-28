import 'dart:async';
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

import '../../models/coffee_contribution.dart';
import 'coffee_config.dart';

/// Signed checkout returned by the backend for one contribution.
class CheckoutSession {
  final Uri checkoutUrl;
  const CheckoutSession(this.checkoutUrl);
}

class CoffeeGatewayException implements Exception {
  final String message;

  /// Worth retrying later (network, timeout, 5xx).
  final bool retryable;
  const CoffeeGatewayException(this.message, {this.retryable = false});
  @override
  String toString() => message;
}

/// Port to the payment provider (Adapter / Strategy): the screen and the
/// repository do not know Wompi's URLs or signatures.
abstract class CoffeePaymentGateway {
  /// A backend is configured; otherwise the feature runs in prototype mode.
  bool get isConfigured;

  /// Asks the backend for a signed checkout of [contribution]. Idempotent:
  /// the backend uses the contribution id as provider reference, so calling
  /// it twice returns the same payment, never a second one.
  Future<CheckoutSession> createCheckout(CoffeeContribution contribution);
}

/// Calls the HTTPS endpoint in functions/ (createCoffeeCheckout) with the
/// user's Firebase ID token. The endpoint computes the provider's integrity
/// signature with a secret that never reaches the app.
class BackendCoffeeGateway implements CoffeePaymentGateway {
  BackendCoffeeGateway({
    http.Client? client,
    String endpoint = CoffeeConfig.checkoutEndpoint,
    Future<String?> Function()? idToken,
  })  : _client = client ?? http.Client(),
        _endpoint = endpoint,
        _idToken = idToken ??
            (() async => FirebaseAuth.instance.currentUser?.getIdToken());

  final http.Client _client;
  final String _endpoint;
  final Future<String?> Function() _idToken;

  static const Duration _timeout = Duration(seconds: 15);

  @override
  bool get isConfigured => _endpoint.trim().isNotEmpty;

  @override
  Future<CheckoutSession> createCheckout(CoffeeContribution contribution) async {
    if (!isConfigured) {
      throw const CoffeeGatewayException(
          'The payment backend is not configured (prototype mode).');
    }
    final token = await _idToken();
    if (token == null) {
      throw const CoffeeGatewayException('Log in to continue.');
    }
    final http.Response response;
    try {
      response = await _client
          .post(
            Uri.parse(_endpoint),
            headers: {
              'Authorization': 'Bearer $token',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'contributionId': contribution.id,
              'amountInCents': contribution.amountInCents,
              'currency': contribution.currency,
            }),
          )
          .timeout(_timeout);
    } on TimeoutException {
      throw const CoffeeGatewayException('The payment service did not answer.',
          retryable: true);
    } catch (_) {
      throw const CoffeeGatewayException('No connection to the payment service.',
          retryable: true);
    }
    if (response.statusCode >= 500) {
      throw const CoffeeGatewayException('The payment service failed. Try again.',
          retryable: true);
    }
    if (response.statusCode != 200) {
      throw CoffeeGatewayException(
          'The payment could not be started (${response.statusCode}).');
    }
    final Object? body;
    try {
      body = jsonDecode(response.body);
    } catch (_) {
      throw const CoffeeGatewayException('Unexpected answer from the payment service.');
    }
    final raw = body is Map ? body['checkoutUrl'] : null;
    final url = raw is String ? Uri.tryParse(raw) : null;
    // Only open the provider's own checkout over HTTPS.
    if (url == null || url.scheme != 'https' || url.host != CoffeeConfig.checkoutHost) {
      throw const CoffeeGatewayException('Unexpected payment page.');
    }
    return CheckoutSession(url);
  }
}
