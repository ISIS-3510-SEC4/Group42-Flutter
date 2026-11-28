import 'dart:convert';

import 'package:espoti/features/coffee/coffee_config.dart';
import 'package:espoti/features/coffee/coffee_payment_gateway.dart';
import 'package:espoti/models/coffee_contribution.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Sprint 4 · Buy Me a Coffee. Pure parts (no Firebase): amounts, COP
/// formatting and the gateway client. The real payment flow needs the
/// backend and Wompi sandbox (see 02_BUY_ME_A_COFFEE/TESTING_GUIDE.md).
void main() {
  const contribution = CoffeeContribution(
    id: '0b6f2b8e-3c2a-4c55-9d8e-1a2b3c4d5e6f',
    userId: 'u1',
    amountCop: 5000,
    provider: 'WOMPI_SANDBOX',
    createdAt: 1,
    updatedAt: 1,
  );

  group('CoffeeConfig', () {
    test('formats COP with thousands separators', () {
      expect(CoffeeConfig.formatCop(5000), '\$ 5.000 COP');
      expect(CoffeeConfig.formatCop(200000), '\$ 200.000 COP');
      expect(CoffeeConfig.formatCop(999), '\$ 999 COP');
    });

    test('validates the amount limits', () {
      expect(CoffeeConfig.validateAmount(null), isNotNull);
      expect(CoffeeConfig.validateAmount(1999), isNotNull);
      expect(CoffeeConfig.validateAmount(2000), isNull);
      expect(CoffeeConfig.validateAmount(200000), isNull);
      expect(CoffeeConfig.validateAmount(200001), isNotNull);
      for (final a in CoffeeConfig.suggestedAmountsCop) {
        expect(CoffeeConfig.validateAmount(a), isNull);
      }
    });

    test('amount in cents for the provider', () {
      expect(contribution.amountInCents, 500000);
      expect(contribution.reference, contribution.id);
    });
  });

  group('BackendCoffeeGateway', () {
    BackendCoffeeGateway gateway(http.Client client, {String endpoint = 'https://example.test/checkout'}) =>
        BackendCoffeeGateway(client: client, endpoint: endpoint, idToken: () async => 'token');

    test('not configured without endpoint (prototype mode)', () async {
      final g = gateway(MockClient((_) async => http.Response('', 200)), endpoint: '');
      expect(g.isConfigured, isFalse);
      expect(() => g.createCheckout(contribution), throwsA(isA<CoffeeGatewayException>()));
    });

    test('sends the id token and the idempotency key, accepts Wompi URL', () async {
      late http.Request sent;
      final g = gateway(MockClient((req) async {
        sent = req;
        return http.Response(
            jsonEncode({'checkoutUrl': 'https://checkout.wompi.co/p/?reference=x'}), 200);
      }));
      final session = await g.createCheckout(contribution);
      expect(session.checkoutUrl.host, 'checkout.wompi.co');
      expect(sent.headers['Authorization'], 'Bearer token');
      final body = jsonDecode(sent.body) as Map;
      expect(body['contributionId'], contribution.id);
      expect(body['amountInCents'], 500000);
      expect(body['currency'], 'COP');
    });

    test('rejects a payment page from another host', () async {
      final g = gateway(MockClient((_) async =>
          http.Response(jsonEncode({'checkoutUrl': 'https://evil.example/pay'}), 200)));
      expect(() => g.createCheckout(contribution), throwsA(isA<CoffeeGatewayException>()));
    });

    test('5xx is retryable, 4xx is not', () async {
      final g5 = gateway(MockClient((_) async => http.Response('', 503)));
      await expectLater(
          g5.createCheckout(contribution),
          throwsA(isA<CoffeeGatewayException>()
              .having((e) => e.retryable, 'retryable', isTrue)));
      final g4 = gateway(MockClient((_) async => http.Response('', 409)));
      await expectLater(
          g4.createCheckout(contribution),
          throwsA(isA<CoffeeGatewayException>()
              .having((e) => e.retryable, 'retryable', isFalse)));
    });
  });
}
