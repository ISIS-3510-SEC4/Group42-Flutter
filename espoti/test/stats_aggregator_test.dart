import 'package:flutter_test/flutter_test.dart';
import 'package:espoti/features/stats/stats_aggregator.dart';
import 'package:espoti/models/meeting_record.dart';
import 'package:espoti/models/transit_mode.dart';

void main() {
  final now = DateTime(2026, 11, 15, 12);
  const uid = 'me';

  MeetingRecord meeting(
    String id, {
    String organizerId = uid,
    String activity = 'Coffee',
    DateTime? at,
    String status = MeetingRecord.scheduled,
    String? place,
    String? category,
    List<MeetingInvitee> invitees = const [],
    List<String> inviteeNames = const [],
    TransitMode? transit,
  }) =>
      MeetingRecord(
        id: id,
        organizerId: organizerId,
        activity: activity,
        dayLabel: '',
        timeLabel: '',
        scheduledAt: at,
        status: status,
        placeName: place,
        placeCategory: category,
        invitees: invitees,
        inviteeNames: inviteeNames,
        transitMode: transit,
        createdAtClient: 0,
        updatedAtClient: 0,
      );

  Map<String, dynamic> run(List<MeetingRecord> meetings,
          {String email = 'me@mail.com'}) =>
      aggregateUserStats({
        'uid': uid,
        'email': email,
        'nowMs': now.millisecondsSinceEpoch,
        'meetings': [for (final m in meetings) m.toJson()],
      });

  const ana = MeetingInvitee(name: 'Ana', email: 'ana@mail.com');
  const luis = MeetingInvitee(name: 'Luis', email: 'luis@mail.com');
  const self = MeetingInvitee(name: 'Me', email: 'me@mail.com');

  test('empty input gives zero totals and six empty months', () {
    final out = run([]);
    expect(out['totals']['total'], 0);
    expect(out['topFriends'], isEmpty);
    expect(out['topAreas'], isEmpty);
    final months = out['meetingsPerMonth'] as List;
    expect(months.length, 6);
    expect(months.first['month'], '2026-06');
    expect(months.last['month'], '2026-11');
    expect(months.every((m) => m['count'] == 0), isTrue);
  });

  test('totals split attended, upcoming, canceled, organized and invited', () {
    final out = run([
      meeting('a', at: now.subtract(const Duration(days: 3))),
      meeting('b', at: now.add(const Duration(days: 3))),
      meeting('c', status: MeetingRecord.planning),
      meeting('d',
          organizerId: 'other',
          at: now.subtract(const Duration(days: 40)),
          status: MeetingRecord.canceled),
      meeting('e', organizerId: 'other', at: now.subtract(const Duration(days: 1))),
    ]);
    final totals = out['totals'] as Map;
    expect(totals['total'], 5);
    expect(totals['attended'], 2);
    expect(totals['upcoming'], 2);
    expect(totals['canceled'], 1);
    expect(totals['organized'], 3);
    expect(totals['invited'], 2);
  });

  test('duplicated ids are counted once', () {
    final out = run([meeting('a'), meeting('a')]);
    expect(out['totals']['total'], 1);
  });

  test('top friends count invitees, skip the user and fall back to names', () {
    final out = run([
      meeting('a', invitees: [ana, luis, self]),
      meeting('b', invitees: [ana]),
      meeting('c', inviteeNames: ['Ana', 'Pedro']),
    ]);
    final friends = out['topFriends'] as List;
    expect(friends.first, {'name': 'Ana', 'count': 3});
    expect(friends.map((f) => f['name']), isNot(contains('Me')));
    expect(friends.length, 3);
  });

  test('top places, activities, transit and BQ4 areas', () {
    final out = run([
      meeting('a', place: 'Juan Valdez', category: 'cafe', transit: TransitMode.walking),
      meeting('b', place: 'Juan Valdez', category: 'cafe', transit: TransitMode.walking),
      meeting('c', place: 'Parque 93', category: 'park', activity: 'Picnic',
          transit: TransitMode.driving),
      meeting('d', place: 'Closed Bar', status: MeetingRecord.canceled),
      meeting('e'),
    ]);
    expect((out['topPlaces'] as List).first, {'name': 'Juan Valdez', 'count': 2});
    expect((out['topPlaces'] as List).length, 2);
    expect((out['topActivities'] as List).first, {'name': 'Coffee', 'count': 4});
    expect((out['transitModes'] as List).first, {'name': 'WALKING', 'count': 2});
    final areas = out['topAreas'] as List;
    expect(areas.first,
        {'placeName': 'Juan Valdez', 'placeCategory': 'cafe', 'count': 2});
    expect(areas.length, 2);
    expect((out['topCategories'] as List).first, {'name': 'cafe', 'count': 2});
  });

  test('top lists are limited to five entries', () {
    final out = run([
      for (var i = 0; i < 8; i++) meeting('m$i', place: 'Place $i', activity: 'A$i'),
    ]);
    expect((out['topPlaces'] as List).length, 5);
    expect((out['topActivities'] as List).length, 5);
    expect((out['topAreas'] as List).length, 5);
  });

  test('meetings per month covers only the last six months', () {
    final out = run([
      meeting('a', at: DateTime(2026, 11, 2)),
      meeting('b', at: DateTime(2026, 11, 20)),
      meeting('c', at: DateTime(2026, 7, 10)),
      meeting('d', at: DateTime(2026, 1, 10)),
      meeting('e', at: DateTime(2026, 7, 11), status: MeetingRecord.canceled),
    ]);
    final months = {
      for (final m in out['meetingsPerMonth'] as List) m['month']: m['count'],
    };
    expect(months['2026-11'], 2);
    expect(months['2026-07'], 1);
    expect(months.containsKey('2026-01'), isFalse);
  });
}
