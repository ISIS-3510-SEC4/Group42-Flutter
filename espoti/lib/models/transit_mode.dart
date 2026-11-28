/// How the group plans to get to a meeting (business question type 4).
enum TransitMode {
  publicTransit('PUBLIC_TRANSIT', 'Public transit'),
  driving('DRIVING', 'Driving'),
  walking('WALKING', 'Walking'),
  cycling('CYCLING', 'Bicycle');

  const TransitMode(this.wireName, this.label);

  /// Value stored in Firestore.
  final String wireName;

  /// Text shown in the UI.
  final String label;

  /// Accepts the wire name in any case and with `-` or spaces as separator
  /// (e.g. `"public_transit"` written by another client), and the Dart enum
  /// name used by the local SQLite table (`"publicTransit"`).
  static TransitMode? fromWire(Object? value) {
    if (value is! String) return null;
    final normalized =
        value.trim().toUpperCase().replaceAll(RegExp(r'[\s\-]+'), '_');
    for (final mode in TransitMode.values) {
      if (mode.wireName == normalized || mode.name == value) return mode;
    }
    return null;
  }
}
