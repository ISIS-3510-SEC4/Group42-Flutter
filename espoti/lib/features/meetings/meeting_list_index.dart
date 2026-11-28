import '../../models/meeting.dart';
import '../../models/meeting_record.dart';

/// Memoized view of the user's meetings (own + invited) for the Meetings tabs
/// and Home.
///
/// Before: every call to `byStatus` merged both lists into a map, copied it
/// and sorted it again, and Home asked for it twice per rebuild (upcoming and
/// previous), so a single frame sorted the whole list several times.
///
/// Now the merged, sorted list is built once per data change, and the
/// per-status buckets are built in one pass and reused while the clock stays
/// in the same minute (a meeting can only move from upcoming to previous when
/// time passes).
class MeetingListIndex {
  List<MeetingRecord> _own = const [];
  List<MeetingRecord> _invited = const [];

  List<MeetingRecord>? _sorted;
  Map<MeetingStatus, List<MeetingRecord>>? _buckets;
  List<MeetingRecord>? _upcomingSoonestFirst;
  int _bucketsMinute = -1;

  void setOwn(List<MeetingRecord> own) {
    if (identical(own, _own)) return;
    _own = own;
    _invalidate();
  }

  void setInvited(List<MeetingRecord> invited) {
    if (identical(invited, _invited)) return;
    _invited = invited;
    _invalidate();
  }

  void _invalidate() {
    _sorted = null;
    _buckets = null;
    _upcomingSoonestFirst = null;
  }

  static int _sortKey(MeetingRecord m) =>
      m.scheduledAt?.millisecondsSinceEpoch ?? m.createdAtClient;

  /// Own + invited without duplicates (own wins), most recent first.
  List<MeetingRecord> get sorted => _sorted ??= _buildSorted();

  List<MeetingRecord> _buildSorted() {
    final byId = <String, MeetingRecord>{
      for (final m in _invited) m.id: m,
      for (final m in _own) m.id: m,
    };
    // Sort keys computed once per meeting instead of twice per comparison.
    final keyed = [for (final m in byId.values) (_sortKey(m), m)];
    keyed.sort((a, b) => b.$1.compareTo(a.$1));
    return List.unmodifiable([for (final k in keyed) k.$2]);
  }

  /// Meetings of one tab. The returned list must not be modified.
  List<MeetingRecord> byStatus(MeetingStatus status, DateTime now) =>
      _bucketsFor(now)[status] ?? const [];

  /// Upcoming meetings, closest first (Home).
  List<MeetingRecord> upcomingSoonestFirst(DateTime now) {
    _bucketsFor(now);
    return _upcomingSoonestFirst ??= List.unmodifiable(
        (_buckets![MeetingStatus.upcoming] ?? const <MeetingRecord>[])
            .reversed);
  }

  Map<MeetingStatus, List<MeetingRecord>> _bucketsFor(DateTime now) {
    final minute = now.millisecondsSinceEpoch ~/ Duration.millisecondsPerMinute;
    final cached = _buckets;
    if (cached != null && minute == _bucketsMinute) return cached;

    final buckets = <MeetingStatus, List<MeetingRecord>>{
      for (final s in MeetingStatus.values) s: <MeetingRecord>[],
    };
    for (final m in sorted) {
      buckets[m.uiStatus(now)]!.add(m);
    }
    _bucketsMinute = minute;
    _upcomingSoonestFirst = null;
    return _buckets = {
      for (final e in buckets.entries) e.key: List.unmodifiable(e.value),
    };
  }
}
