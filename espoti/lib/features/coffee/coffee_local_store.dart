import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../../core/offline/app_database.dart';
import '../../core/offline/local_store.dart';
import '../../models/coffee_contribution.dart';

/// Sprint 4 · Local Storage — persistence of "Buy Me a Coffee" contributions.
///
/// Why a new store: a contribution has a life cycle that outlives the screen
/// (the user leaves the app to pay, the app can be killed, the network can
/// drop). Keeping it on disk lets the app, on the next start or when the
/// connection returns, re-ask the server for the verified result instead of
/// forgetting the payment or, worse, guessing it.
///
/// Technology: the existing SQLite database (`AppDatabase`, table
/// `coffee_contributions`, migration v3 → v4). If SQLite is not available
/// (web, unit tests) the same rows are kept as JSON in the existing
/// key-value store (LocalStore), like the recent places.
///
/// Integrity: every write goes through [CoffeeContribution.merge] inside a
/// SQLite transaction, so a late or duplicated update never moves a
/// contribution backwards and a local value never becomes "approved".
/// Nothing sensitive is stored: no card data, no credentials, no e-mail.
class CoffeeLocalStore {
  CoffeeLocalStore._();
  static final CoffeeLocalStore instance = CoffeeLocalStore._();

  static const String _table = 'coffee_contributions';
  static String _fallbackKey(String uid) => 'espoti_coffee_contributions_v1_$uid';

  /// Maximum contributions kept per user in the JSON fallback.
  static const int _fallbackMax = 50;

  Future<Database?> get _db async {
    try {
      return await AppDatabase.instance.database;
    } catch (_) {
      return null;
    }
  }

  /// Saves [contribution] merged with the stored copy. Returns what was kept.
  Future<CoffeeContribution> save(CoffeeContribution contribution) async {
    final db = await _db;
    if (db != null) {
      try {
        return await db.transaction((txn) async {
          final rows = await txn.query(_table,
              where: 'id = ?', whereArgs: [contribution.id], limit: 1);
          final existing =
              rows.isEmpty ? null : CoffeeContribution.tryFromRow(rows.first);
          final merged = CoffeeContribution.merge(existing, contribution);
          await txn.insert(_table, merged.toRow(),
              conflictAlgorithm: ConflictAlgorithm.replace);
          return merged;
        });
      } catch (e) {
        debugPrint('CoffeeLocalStore: SQLite save failed, using fallback: $e');
      }
    }
    return _saveFallback(contribution);
  }

  Future<CoffeeContribution?> byId(String uid, String id) async {
    final db = await _db;
    if (db != null) {
      try {
        final rows = await db.query(_table,
            where: 'id = ? AND userId = ?', whereArgs: [id, uid], limit: 1);
        return rows.isEmpty ? null : CoffeeContribution.tryFromRow(rows.first);
      } catch (e) {
        debugPrint('CoffeeLocalStore: SQLite byId failed: $e');
      }
    }
    for (final c in await _readFallback(uid)) {
      if (c.id == id) return c;
    }
    return null;
  }

  /// The user's contributions, newest first.
  Future<List<CoffeeContribution>> forUser(String uid, {int limit = 20}) async {
    final db = await _db;
    if (db != null) {
      try {
        final rows = await db.query(_table,
            where: 'userId = ?',
            whereArgs: [uid],
            orderBy: 'createdAt DESC',
            limit: limit);
        return rows
            .map(CoffeeContribution.tryFromRow)
            .whereType<CoffeeContribution>()
            .toList();
      } catch (e) {
        debugPrint('CoffeeLocalStore: SQLite forUser failed: $e');
      }
    }
    return (await _readFallback(uid)).take(limit).toList();
  }

  /// Contributions whose result is still unknown (to re-check on start,
  /// on resume and when the connection returns).
  Future<List<CoffeeContribution>> pending(String uid) async =>
      (await forUser(uid, limit: _fallbackMax)).where((c) => c.isPending).toList();

  // --- JSON fallback (no SQLite) --------------------------------------------

  Future<List<CoffeeContribution>> _readFallback(String uid) async {
    try {
      final raw = await LocalStore.instance.readJson(_fallbackKey(uid));
      if (raw is! List) return [];
      final list = [
        for (final item in raw)
          if (item is Map)
            if (CoffeeContribution.tryFromRow(Map<String, Object?>.from(item))
                case final c?)
              c,
      ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return list;
    } catch (e) {
      // Corrupt JSON: start empty rather than crash the screen.
      debugPrint('CoffeeLocalStore: fallback read failed: $e');
      return [];
    }
  }

  Future<CoffeeContribution> _saveFallback(CoffeeContribution contribution) async {
    final list = await _readFallback(contribution.userId);
    final index = list.indexWhere((c) => c.id == contribution.id);
    final merged =
        CoffeeContribution.merge(index == -1 ? null : list[index], contribution);
    if (index == -1) {
      list.insert(0, merged);
    } else {
      list[index] = merged;
    }
    await LocalStore.instance.writeJson(
      _fallbackKey(contribution.userId),
      list.take(_fallbackMax).map((c) => c.toRow()).toList(),
    );
    return merged;
  }
}
