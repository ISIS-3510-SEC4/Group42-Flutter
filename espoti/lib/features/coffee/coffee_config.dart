/// Configuration of "Buy Me a Coffee" (Sprint 4).
///
/// Nothing secret lives here. The provider's integrity and events secrets
/// stay in the backend (functions/, Firebase secrets). The only external
/// value is the URL of the backend endpoint that creates the signed
/// checkout, passed at build time:
///
///   flutter run --dart-define=COFFEE_CHECKOUT_ENDPOINT=https://<region>-<project>.cloudfunctions.net/createCoffeeCheckout
///
/// Without it the screen works in **prototype mode**: the contribution is
/// registered (locally and in Firestore) but no payment page is opened and
/// it is never shown as paid.
class CoffeeConfig {
  CoffeeConfig._();

  /// Suggested amounts in COP.
  static const List<int> suggestedAmountsCop = [3000, 5000, 10000, 20000];

  /// Limits for a custom amount (app rule, also enforced by firestore.rules
  /// and by the backend).
  static const int minAmountCop = 2000;
  static const int maxAmountCop = 200000;

  /// Provider label stored with each contribution. Sandbox: no real money.
  static const String provider = bool.fromEnvironment(
    'COFFEE_PRODUCTION',
    defaultValue: false,
  )
      ? 'WOMPI'
      : 'WOMPI_SANDBOX';

  static bool get isSandbox => provider == 'WOMPI_SANDBOX';

  static const String checkoutEndpoint =
      String.fromEnvironment('COFFEE_CHECKOUT_ENDPOINT', defaultValue: '');

  /// Only this host is accepted as payment page (the backend answer is not
  /// trusted blindly).
  static const String checkoutHost = 'checkout.wompi.co';

  static String? validateAmount(int? amount) {
    if (amount == null) return 'Choose or type an amount';
    if (amount < minAmountCop) return 'The minimum is ${formatCop(minAmountCop)}';
    if (amount > maxAmountCop) return 'The maximum is ${formatCop(maxAmountCop)}';
    return null;
  }

  /// "$ 10.000 COP" (thousands with dots, Colombian style).
  static String formatCop(int amount) {
    final digits = amount.abs().toString();
    final buffer = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) buffer.write('.');
      buffer.write(digits[i]);
    }
    return '\$ ${amount < 0 ? '-' : ''}$buffer COP';
  }
}
