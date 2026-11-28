import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import '../../models/friend.dart';
import '../constants/input_limits.dart';
import 'user_service.dart';

/// Búsqueda de amigos por su código de Espoti (por ejemplo, ESP4821).
///
/// Los perfiles completos (`users/{uid}`) son privados: cada usuario solo lee
/// el suyo. Para poder buscar por código existe un directorio mínimo y
/// público: `user_codes/{CODIGO}` con solo nombre, foto, código y uid (sin
/// correo ni teléfono). Las reglas permiten leer un código concreto (get)
/// pero no listar la colección, así que no se pueden recorrer todos los
/// usuarios: hay que conocer el código.
///
/// El código antiguo se generaba con un hash de 4 dígitos y puede repetirse
/// entre dos personas. Si al publicarlo el código ya es de otro usuario, se
/// genera uno nuevo aleatorio y se actualiza el perfil.
/// Estado de la publicación del código propio (se muestra en Amigos).
enum CodePublishStatus { unknown, publishing, published, failed }

class FriendCodeService {
  FriendCodeService._();
  static final FriendCodeService instance = FriendCodeService._();

  /// Si el código propio ya está en el directorio. Si falló, la pantalla de
  /// Amigos muestra el motivo y un botón para reintentar.
  final ValueNotifier<CodePublishStatus> status =
      ValueNotifier(CodePublishStatus.unknown);
  String? lastError;

  static const String collection = 'user_codes';

  /// Campos de `users` donde puede estar el código de amigo, en orden de
  /// prioridad. `code` es el que escribe Flutter (AppUser.toJson).
  /// `friendCode` es una HIPÓTESIS sobre la app Kotlin: confirmar con
  /// `node analytics/inspect_shared_schema.js` y ajustar esta lista (y la del
  /// script publish_user_codes.js) con el nombre real.
  static const List<String> userCodeFields = ['code', 'friendCode'];

  /// Datos públicos de un perfil de `users/{docId}`, tolerando los nombres de
  /// campo de las dos apps. Solo uid, nombre y foto.
  @visibleForTesting
  static Map<String, dynamic> publicProfile(
      String docId, Map<String, dynamic> data) {
    String? text(List<String> keys) {
      for (final key in keys) {
        final value = data[key];
        if (value is String && value.trim().isNotEmpty) return value.trim();
      }
      return null;
    }

    final first = text(['firstName']);
    final last = text(['lastName']);
    final joined = [first, last].whereType<String>().join(' ').trim();
    return {
      'uid': text(['firebaseUid', 'uid']) ?? docId,
      'name': text(['name', 'displayName', 'fullName']) ??
          (joined.isEmpty ? '' : joined),
      'avatarUrl': text(['avatarUrl', 'photoUrl', 'photoURL']) ?? '',
    };
  }
  static const Duration _timeout = Duration(seconds: 10);

  FirebaseFirestore get _db => FirebaseFirestore.instance;

  bool _publishing = false;

  /// Normaliza lo que escribe el usuario: sin espacios y en mayúsculas.
  static String normalize(String code) =>
      code.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  /// Valida el formato antes de consultar. Devuelve el mensaje de error o null.
  static String? validate(String code) {
    final c = normalize(code);
    if (c.isEmpty) return 'Enter a friend code';
    if (c.length < 4) return 'The code is too short';
    if (c.length > InputLimits.friendCode) {
      return 'The code must be at most ${InputLimits.friendCode} characters';
    }
    return null;
  }

  static String _randomCode() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; // sin 0/O ni 1/I
    final r = Random.secure();
    return 'ESP${List.generate(5, (_) => chars[r.nextInt(chars.length)]).join()}';
  }

  /// Publica (o actualiza) el código del usuario actual en el directorio.
  /// Se llama al iniciar sesión y al guardar el perfil. Necesita conexión;
  /// si falla, se reintenta la próxima vez.
  Future<void> publishMyCode() async {
    final authUser = FirebaseAuth.instance.currentUser;
    if (authUser == null || _publishing) return;
    _publishing = true;
    status.value = CodePublishStatus.publishing;
    try {
      var user = UserService().currentUser;
      for (var attempt = 0; attempt < 3; attempt++) {
        final code = normalize(user.code);
        if (code.isEmpty) {
          user = user.copyWith(code: _randomCode());
          await UserService().saveUser(user);
          continue;
        }
        final ref = _db.collection(collection).doc(code);
        final taken = await _db.runTransaction<bool>((tx) async {
          final snap = await tx.get(ref);
          final owner = snap.data()?['uid'];
          if (snap.exists && owner != authUser.uid) return true;
          tx.set(ref, {
            'uid': authUser.uid,
            'code': code,
            'name': user.name,
            'avatarUrl': user.avatarUrl,
            'updatedAt': FieldValue.serverTimestamp(),
          });
          return false;
        }).timeout(_timeout);
        if (!taken) {
          lastError = null;
          status.value = CodePublishStatus.published;
          return;
        }
        // El código ya es de otra persona: se cambia por uno nuevo.
        user = user.copyWith(code: _randomCode());
        await UserService().saveUser(user);
      }
      lastError = 'Could not get a unique code. Try again.';
      status.value = CodePublishStatus.failed;
    } catch (e) {
      debugPrint('Friend code not published: $e');
      lastError = e is FirebaseException && e.code == 'permission-denied'
          ? 'Your code could not be published: check that the Firestore rules include user_codes.'
          : 'Your code is not visible to others yet (no connection). Try again.';
      status.value = CodePublishStatus.failed;
    } finally {
      _publishing = false;
    }
  }

  /// Busca a un usuario por su código. Devuelve null si no existe.
  /// Lanza [FriendCodeException] con un mensaje para la interfaz.
  Future<Friend?> findByCode(String rawCode) async {
    final error = validate(rawCode);
    if (error != null) throw FriendCodeException(error);
    final code = normalize(rawCode);
    final me = FirebaseAuth.instance.currentUser;
    if (me == null) throw const FriendCodeException('Log in to search friends.');
    if (code == normalize(UserService().currentUser.code)) {
      throw const FriendCodeException('That is your own code.');
    }
    try {
      final snap = await _db
          .collection(collection)
          .doc(code)
          .get(const GetOptions(source: Source.server))
          .timeout(_timeout);
      var data = snap.data();
      // Respaldo: usuarios cuyo código aún no está en el directorio (no han
      // abierto la versión nueva de la app). Se busca en `users` por el campo
      // `code`; si las reglas no permiten leer perfiles ajenos, se ignora.
      if (!snap.exists || data == null) data = await _findInUsers(code);
      if (data == null) return null;
      final uid = data['uid'] is String ? data['uid'] as String : null;
      if (uid == null || uid.isEmpty) return null;
      if (uid == me.uid) {
        throw const FriendCodeException('That is your own code.');
      }
      return Friend(
        name: data['name'] is String ? data['name'] as String : '',
        photoUrl: data['avatarUrl'] is String ? data['avatarUrl'] as String : '',
        uid: uid,
        code: code,
      );
    } on FriendCodeException {
      rethrow;
    } on FirebaseException catch (e) {
      debugPrint('Friend code search failed: $e');
      throw FriendCodeException(e.code == 'permission-denied'
          ? 'Searching by code is not allowed yet. Check that the Firestore rules are published.'
          : 'Could not search right now. Check your connection.');
    } catch (e) {
      debugPrint('Friend code search failed: $e');
      throw const FriendCodeException(
          'Could not search right now. Check your connection.');
    }
  }
}

extension on FriendCodeService {
  /// Respaldo cuando el código no está en `user_codes`.
  ///
  /// Sprint 4 (búsqueda cross-platform): antes solo se buscaba
  /// `users.code == CODIGO` y se leían `firebaseUid`, `name` y `avatarUrl`
  /// con casts estrictos, así que un perfil creado por la app Kotlin (código
  /// en otro campo o en minúsculas, foto en `photoUrl`...) nunca aparecía.
  /// Ahora:
  ///  - se prueban los campos de [FriendCodeService.userCodeFields] en orden
  ///    (una consulta por campo, solo si la anterior no encontró nada);
  ///  - cada consulta usa `whereIn` con el código normalizado y su versión en
  ///    minúsculas, porque la igualdad en Firestore distingue mayúsculas;
  ///  - los datos públicos se leen de varios nombres posibles.
  ///
  /// Privacidad: solo se devuelven uid, nombre y foto (nunca correo ni
  /// teléfono). Esta lectura de `users` depende de que las reglas la
  /// permitan; con las reglas definitivas (cada usuario lee solo su perfil)
  /// falla con permission-denied y se ignora. La vía segura y permanente es
  /// el directorio `user_codes` (ver analytics/publish_user_codes.js y la guía
  /// KOTLIN_REQUIRED_CHANGES.md).
  Future<Map<String, dynamic>?> _findInUsers(String code) async {
    final variants = <String>{code, code.toLowerCase()}.toList();
    for (final field in FriendCodeService.userCodeFields) {
      try {
        final query = await _db
            .collection('users')
            .where(field, whereIn: variants)
            .limit(1)
            .get(const GetOptions(source: Source.server))
            .timeout(FriendCodeService._timeout);
        if (query.docs.isEmpty) continue;
        final doc = query.docs.first;
        return FriendCodeService.publicProfile(doc.id, doc.data());
      } on FirebaseException catch (e) {
        // Sin permiso para listar perfiles: no tiene sentido probar otro campo.
        debugPrint('Fallback search in users ($field) not available: ${e.code}');
        if (e.code == 'permission-denied') return null;
      } catch (e) {
        debugPrint('Fallback search in users ($field) failed: $e');
        return null;
      }
    }
    return null;
  }
}

class FriendCodeException implements Exception {
  final String message;
  const FriendCodeException(this.message);
  @override
  String toString() => message;
}
