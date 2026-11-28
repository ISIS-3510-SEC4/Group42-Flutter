import 'package:cloud_firestore/cloud_firestore.dart';

/// Lectura tolerante de documentos compartidos entre las apps Flutter y Kotlin
/// (Sprint 4 · búsqueda cross-platform).
///
/// Las dos apps escriben en la misma base de Firestore, pero cada una
/// serializa algunos valores a su manera (una fecha puede llegar como
/// `Timestamp`, como milisegundos o como texto ISO-8601; un estado puede
/// venir en mayúsculas; un punto puede ser un `GeoPoint` o un mapa). Si el
/// parser exige un único formato, el documento creado por la otra app se
/// descarta en silencio y "no aparece" en la búsqueda.
///
/// Regla de diseño: aquí se tolera el **tipo y el formato** de un campo, no
/// nombres de campo inventados. Los nombres compartidos los fija el contrato
/// de las reglas de seguridad (`organizerId`, `inviteeEmails`, ...); si la
/// otra app usa otro nombre, el cambio va en esa app (ver
/// SPRINT4_DELIVERY_GUIDES/01_FIREBASE_CROSS_PLATFORM_SEARCH).
class FirestoreCompat {
  FirestoreCompat._();

  /// Copia [data] convirtiendo, de forma recursiva, los tipos propios de
  /// Firestore a valores planos:
  ///  - `Timestamp` → milisegundos desde epoch (int).
  ///  - `GeoPoint` → `{'lat': double, 'lng': double}`.
  ///  - `DocumentReference` → su ruta (String).
  static Map<String, dynamic> plain(Map<String, dynamic> data) =>
      data.map((key, value) => MapEntry(key, plainValue(value)));

  static Object? plainValue(Object? value) {
    if (value is Timestamp) return value.millisecondsSinceEpoch;
    if (value is GeoPoint) {
      return {'lat': value.latitude, 'lng': value.longitude};
    }
    if (value is DocumentReference) return value.path;
    if (value is Map) {
      return value.map((k, v) => MapEntry(k.toString(), plainValue(v)));
    }
    if (value is List) return value.map(plainValue).toList();
    return value;
  }

  /// Fecha en milisegundos desde epoch, aceptando los formatos que usan las
  /// dos apps: int/num (ms), `Timestamp`, `DateTime`, texto numérico, texto
  /// ISO-8601 y el mapa `{seconds, nanoseconds}` que produce un `Timestamp`
  /// serializado a JSON. Devuelve null si no se reconoce.
  static int? millis(Object? value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is Timestamp) return value.millisecondsSinceEpoch;
    if (value is DateTime) return value.millisecondsSinceEpoch;
    if (value is String) {
      final text = value.trim();
      if (text.isEmpty) return null;
      final asInt = int.tryParse(text);
      if (asInt != null) return asInt;
      return DateTime.tryParse(text)?.millisecondsSinceEpoch;
    }
    if (value is Map) {
      final seconds = value['seconds'] ?? value['_seconds'];
      final nanos = value['nanoseconds'] ?? value['_nanoseconds'] ?? 0;
      if (seconds is num && nanos is num) {
        return seconds.toInt() * 1000 + nanos ~/ 1000000;
      }
    }
    return null;
  }

  /// Entero desde int, num o texto numérico ("15000", "15000.0").
  static int? toInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) {
      final text = value.trim();
      return int.tryParse(text) ?? double.tryParse(text)?.toInt();
    }
    return null;
  }

  /// Decimal desde num o texto numérico.
  static double? toDouble(Object? value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value.trim());
    return null;
  }

  /// Primer valor de texto no vacío entre [keys] (en orden).
  static String? firstString(Map<dynamic, dynamic> map, List<String> keys) {
    for (final key in keys) {
      final value = map[key];
      if (value is String && value.trim().isNotEmpty) return value;
    }
    return null;
  }

  /// Valor de enumeración normalizado: minúsculas y `_` como separador
  /// (`"PENDING_VOTES"`, `"pending-votes"` y `"Pending votes"` →
  /// `"pending_votes"`). Cadena vacía si no es texto.
  static String normalizeEnum(Object? value) {
    if (value is! String) return '';
    return value.trim().toLowerCase().replaceAll(RegExp(r'[\s\-]+'), '_');
  }
}
