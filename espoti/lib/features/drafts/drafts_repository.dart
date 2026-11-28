import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../core/analytics/analytics_event_factory.dart';
import '../../core/analytics/analytics_repository.dart';
import '../../core/offline/app_database.dart';
import '../../core/offline/local_store.dart';
import '../../models/analytics_event.dart';
import '../../models/meeting_draft.dart';

/// Local storage for meeting drafts.
///
/// SQLite (`meeting_drafts`) is the main store. If the database could not be
/// opened, drafts go to [LocalStore] JSON under a per-owner key. Drafts never
/// reach Firestore; only the DRAFT_CREATED / DRAFT_COMPLETED analytics do.
class DraftsRepository {
  DraftsRepository({
    AppDatabase? database,
    LocalStore? localStore,
    AnalyticsRepository? analytics,
    AnalyticsEventFactory? eventFactory,
    bool useSqlite = true,
  })  : _db = database ?? AppDatabase.instance,
        _store = localStore ?? LocalStore.instance,
        _analytics = analytics,
        _factory = eventFactory ??
            AnalyticsEventFactory(sessionId: const Uuid().v4()),
        _useSqlite = useSqlite;

  static final DraftsRepository instance = DraftsRepository();

  final AppDatabase _db;
  final LocalStore _store;
  final AnalyticsRepository? _analytics;
  final AnalyticsEventFactory _factory;
  final bool _useSqlite;

  static String fallbackKey(String ownerUid) => 'espoti_meeting_drafts_v1_$ownerUid';

  String newId() => const Uuid().v4();

  /// Upserts [draft]. Returns true when it was a new draft (first save),
  /// in which case DRAFT_CREATED is logged.
  Future<bool> save(MeetingDraft draft) async {
    final existed = await byId(draft.id, ownerUid: draft.ownerUid) != null;
    var stored = false;
    if (_useSqlite) {
      try {
        stored = await _db.saveDraft(draft.toRow());
      } catch (e) {
        debugPrint('DraftsRepository: SQLite save failed, using fallback: $e');
      }
    }
    if (!stored) {
      final all = await _readFallback(draft.ownerUid);
      all.removeWhere((d) => d.id == draft.id);
      all.add(draft);
      await _writeFallback(draft.ownerUid, all);
    }
    if (!existed) {
      _log(_factory.draftCreated(draft.ownerUid, draftId: draft.id));
    }
    return !existed;
  }

  /// Drafts of [ownerUid], most recently edited first.
  Future<List<MeetingDraft>> list(String ownerUid) async {
    if (_useSqlite) {
      try {
        final rows = await _db.getDrafts(ownerUid);
        if (rows != null) return [for (final r in rows) MeetingDraft.fromRow(r)];
      } catch (e) {
        debugPrint('DraftsRepository: SQLite list failed, using fallback: $e');
      }
    }
    final all = await _readFallback(ownerUid);
    all.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return all;
  }

  Future<MeetingDraft?> byId(String id, {required String ownerUid}) async {
    if (_useSqlite) {
      try {
        final row = await _db.getDraft(id);
        if (row != null) return MeetingDraft.fromRow(row);
      } catch (e) {
        debugPrint('DraftsRepository: SQLite get failed: $e');
      }
    }
    for (final d in await _readFallback(ownerUid)) {
      if (d.id == id) return d;
    }
    return null;
  }

  Future<void> delete(String id, {required String ownerUid}) async {
    if (_useSqlite) {
      try {
        await _db.deleteDraft(id);
      } catch (e) {
        debugPrint('DraftsRepository: SQLite delete failed: $e');
      }
    }
    // Always clean the fallback too, in case the draft was saved there.
    final all = await _readFallback(ownerUid);
    final before = all.length;
    all.removeWhere((d) => d.id == id);
    if (all.length != before) await _writeFallback(ownerUid, all);
  }

  /// A meeting was created from the draft: remove it and log DRAFT_COMPLETED.
  Future<void> complete(String id,
      {required String ownerUid, required String meetingId}) async {
    await delete(id, ownerUid: ownerUid);
    _log(_factory.draftCompleted(ownerUid, draftId: id, meetingId: meetingId));
  }

  Future<List<MeetingDraft>> _readFallback(String ownerUid) async {
    final raw = await _store.readJson(fallbackKey(ownerUid));
    if (raw is! List) return [];
    final drafts = <MeetingDraft>[];
    for (final item in raw) {
      if (item is! Map) continue;
      try {
        drafts.add(MeetingDraft.fromJson(Map<String, dynamic>.from(item)));
      } catch (e) {
        debugPrint('DraftsRepository: skipping bad draft: $e');
      }
    }
    return drafts;
  }

  Future<void> _writeFallback(String ownerUid, List<MeetingDraft> drafts) =>
      _store.writeJson(fallbackKey(ownerUid), [for (final d in drafts) d.toJson()]);

  // Analytics must never break the flow; it queues offline.
  void _log(AnalyticsEvent event) {
    try {
      (_analytics ?? FirestoreAnalyticsRepository())
          .saveEvent(event)
          .catchError((Object e) => debugPrint('Draft analytics not stored: $e'));
    } catch (e) {
      debugPrint('Draft analytics not stored: $e');
    }
  }
}
