import 'package:espoti/features/meetings/meeting_list_index.dart';
import 'package:espoti/models/meeting.dart';
import 'package:espoti/models/meeting_record.dart';
import 'package:flutter_test/flutter_test.dart';

/// Previous implementation of MeetingsViewModel (before the micro-optimization):
/// merge + copy + sort on every call, and Home sorted the upcoming list again.
List<MeetingRecord> _legacyMerged(
    List<MeetingRecord> own, List<MeetingRecord> invited) {
  final byId = {for (final m in invited) m.id: m, for (final m in own) m.id: m};
  return byId.values.toList()
    ..sort((a, b) {
      final at = a.scheduledAt?.millisecondsSinceEpoch ?? a.createdAtClient;
      final bt = b.scheduledAt?.millisecondsSinceEpoch ?? b.createdAtClient;
      return bt.compareTo(at);
    });
}

List<MeetingRecord> _legacyByStatus(List<MeetingRecord> own,
        List<MeetingRecord> invited, MeetingStatus status, DateTime now) =>
    _legacyMerged(own, invited).where((m) => m.uiStatus(now) == status).toList();

List<MeetingRecord> _legacyUpcomingSoonestFirst(
    List<MeetingRecord> own, List<MeetingRecord> invited, DateTime now) {
  final list = _legacyByStatus(own, invited, MeetingStatus.upcoming, now);
  list.sort((a, b) {
    final at = a.scheduledAt?.millisecondsSinceEpoch ?? a.createdAtClient;
    final bt = b.scheduledAt?.millisecondsSinceEpoch ?? b.createdAtClient;
    return at.compareTo(bt);
  });
  return list;
}

MeetingRecord _meeting(int i, DateTime now, {String prefix = 'own'}) =>
    MeetingRecord(
      id: '$prefix-$i',
      organizerId: prefix == 'own' ? 'me' : 'other',
      activity: 'Coffee',
      dayLabel: 'Mon',
      timeLabel: '10:00',
      scheduledAt: now.add(Duration(hours: (i * 7) % 2000 - 1000)),
      status: i % 9 == 0 ? MeetingRecord.canceled : MeetingRecord.scheduled,
      createdAtClient: i,
      updatedAtClient: i,
    );

void main() {
  final now = DateTime(2026, 11, 27, 22);
  final own = [for (var i = 0; i < 300; i++) _meeting(i, now)];
  final invited = [
    for (var i = 0; i < 200; i++) _meeting(i, now, prefix: 'inv'),
    own.first, // duplicate: the own copy must win
  ];

  test('index returns the same lists as the previous implementation', () {
    final index = MeetingListIndex()
      ..setOwn(own)
      ..setInvited(invited);
    for (final status in MeetingStatus.values) {
      expect(index.byStatus(status, now).map((m) => m.id).toList(),
          _legacyByStatus(own, invited, status, now).map((m) => m.id).toList());
    }
    expect(
        index.upcomingSoonestFirst(now).map((m) => m.scheduledAt).toList(),
        _legacyUpcomingSoonestFirst(own, invited, now)
            .map((m) => m.scheduledAt)
            .toList());
  });

  test('index is rebuilt when the data changes', () {
    final index = MeetingListIndex()..setOwn(own);
    final before = index.byStatus(MeetingStatus.upcoming, now).length;
    index.setOwn([...own, _meeting(5000, now.add(const Duration(days: 1)))]);
    expect(index.byStatus(MeetingStatus.upcoming, now).length, before + 1);
  });

  // Micro-benchmark used as evidence in the wiki: one "frame" of Home +
  // Meetings asks for upcomingSoonestFirst, previous and the selected tab.
  test('benchmark: legacy vs memoized (500 meetings, 200 frames)', () {
    const frames = 200;
    void legacyFrame() {
      _legacyUpcomingSoonestFirst(own, invited, now);
      _legacyByStatus(own, invited, MeetingStatus.previous, now);
      _legacyByStatus(own, invited, MeetingStatus.upcoming, now);
    }

    final index = MeetingListIndex()
      ..setOwn(own)
      ..setInvited(invited);
    void indexFrame() {
      index.upcomingSoonestFirst(now);
      index.byStatus(MeetingStatus.previous, now);
      index.byStatus(MeetingStatus.upcoming, now);
    }

    // Warm-up so the JIT compiles both paths before measuring.
    for (var i = 0; i < 20; i++) {
      legacyFrame();
      indexFrame();
    }

    final legacy = Stopwatch()..start();
    for (var i = 0; i < frames; i++) {
      legacyFrame();
    }
    legacy.stop();

    final memo = Stopwatch()..start();
    for (var i = 0; i < frames; i++) {
      indexFrame();
    }
    memo.stop();

    // ignore: avoid_print
    print('MeetingListIndex benchmark ($frames frames, 500 meetings): '
        'legacy ${legacy.elapsedMicroseconds / frames} us/frame, '
        'memoized ${memo.elapsedMicroseconds / frames} us/frame');
    expect(memo.elapsedMicroseconds, lessThan(legacy.elapsedMicroseconds));
  });
}
