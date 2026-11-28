import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../../core/cache/lru_cache.dart';

/// A personal note about one meeting, saved only on this device.
class MeetingNote {
  const MeetingNote({
    required this.meetingId,
    required this.content,
    required this.updatedAt,
  });

  final String meetingId;
  final String content;
  final DateTime updatedAt;
}

/// Personal meeting notes (same feature as Kotlin's MeetingNotesLocalStore).
///
/// - Local storage: SQLite table `meeting_notes`, one row per user and
///   meeting, in its own database so it does not depend on other schemas.
/// - Caching: an LRU cache of the last notes opened. The notes screen is
///   opened again and again from the meeting detail, and each time it would
///   reopen the database and query it; a hit answers from memory.
class MeetingNotesStore {
  MeetingNotesStore._();

  static final instance = MeetingNotesStore._();

  final _cache = LruCache<String, MeetingNote>(20);
  Future<Database>? _database;

  Future<Database> get _db => _database ??= _open();

  Future<Database> _open() async => openDatabase(
        p.join(await getDatabasesPath(), 'espoti_notes.db'),
        version: 1,
        onCreate: (db, _) => db.execute('''
          CREATE TABLE meeting_notes (
            owner_uid TEXT NOT NULL,
            meeting_id TEXT NOT NULL,
            content TEXT NOT NULL,
            updated_at INTEGER NOT NULL,
            PRIMARY KEY (owner_uid, meeting_id)
          )'''),
      );

  static String _key(String ownerUid, String meetingId) =>
      '$ownerUid/$meetingId';

  /// The note of [meetingId], or null if the user has not written one.
  Future<MeetingNote?> get(String ownerUid, String meetingId) async {
    final cached = _cache.get(_key(ownerUid, meetingId));
    if (cached != null) return cached;

    final rows = await (await _db).query(
      'meeting_notes',
      where: 'owner_uid = ? AND meeting_id = ?',
      whereArgs: [ownerUid, meetingId],
    );
    if (rows.isEmpty) return null;
    final note = MeetingNote(
      meetingId: meetingId,
      content: rows.first['content'] as String,
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
          rows.first['updated_at'] as int),
    );
    _cache.put(_key(ownerUid, meetingId), note);
    return note;
  }

  Future<MeetingNote> save(
      String ownerUid, String meetingId, String content) async {
    final note = MeetingNote(
      meetingId: meetingId,
      content: content,
      updatedAt: DateTime.now(),
    );
    await (await _db).insert(
      'meeting_notes',
      {
        'owner_uid': ownerUid,
        'meeting_id': meetingId,
        'content': content,
        'updated_at': note.updatedAt.millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    _cache.put(_key(ownerUid, meetingId), note);
    return note;
  }

  Future<void> delete(String ownerUid, String meetingId) async {
    await (await _db).delete(
      'meeting_notes',
      where: 'owner_uid = ? AND meeting_id = ?',
      whereArgs: [ownerUid, meetingId],
    );
    _cache.remove(_key(ownerUid, meetingId));
  }
}
