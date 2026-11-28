import 'package:espoti/core/analytics/analytics_event_factory.dart';
import 'package:espoti/core/analytics/analytics_repository.dart';
import 'package:espoti/features/drafts/drafts_repository.dart';
import 'package:espoti/models/analytics_event.dart';
import 'package:espoti/models/contact.dart';
import 'package:espoti/models/meeting_draft.dart';
import 'package:espoti/models/transit_mode.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAnalytics implements AnalyticsRepository {
  final events = <AnalyticsEvent>[];

  @override
  Future<void> saveEvent(AnalyticsEvent event) async => events.add(event);
}

MeetingDraft _draft(String id, {int updated = 2000, String what = 'Eat'}) =>
    MeetingDraft(
      id: id,
      ownerUid: 'u1',
      createdAt: DateTime.fromMillisecondsSinceEpoch(1000),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(updated),
      whatToDo: what,
      date: '2026-12-01',
      time: '2:30 pm',
      latitude: 4.6,
      longitude: -74.08,
      transitMode: TransitMode.walking,
      invitees: const [
        GoogleContact(id: 'people/c1', name: 'Ana', email: 'ana@x.com'),
      ],
      pointLabel: 'Point chosen on the map',
      address: 'Calle 26',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MeetingDraft JSON', () {
    test('round trip keeps every field', () {
      final draft = _draft('d1');
      final copy = MeetingDraft.fromJson(draft.toJson());
      expect(copy.id, 'd1');
      expect(copy.ownerUid, 'u1');
      expect(copy.whatToDo, 'Eat');
      expect(copy.date, '2026-12-01');
      expect(copy.time, '2:30 pm');
      expect(copy.latitude, 4.6);
      expect(copy.longitude, -74.08);
      expect(copy.transitMode, TransitMode.walking);
      expect(copy.invitees.single.email, 'ana@x.com');
      expect(copy.pointLabel, 'Point chosen on the map');
      expect(copy.address, 'Calle 26');
      expect(copy.updatedAt.millisecondsSinceEpoch, 2000);
    });

    test('SQLite row uses Kotlin-compatible payload keys', () {
      final row = _draft('d1').toRow();
      expect(row.keys, containsAll(['id', 'owner_uid', 'payload', 'created_at', 'updated_at']));
      final copy = MeetingDraft.fromRow(row);
      expect(copy.whatToDo, 'Eat');
      expect(_draft('d1').payloadToJson().keys,
          containsAll(['whatToDo', 'date', 'time', 'latitude', 'longitude', 'invitedFriendIds']));
    });

    test('a Kotlin payload with only friend ids is readable', () {
      final draft = MeetingDraft.fromRow({
        'id': 'k1',
        'owner_uid': 'u1',
        'payload': '{"whatToDo":"Coffee","invitedFriendIds":["f1","f2"],"votingDeadlineMillis":5}',
        'created_at': 1,
        'updated_at': 2,
      });
      expect(draft.whatToDo, 'Coffee');
      expect(draft.invitedFriendIds, ['f1', 'f2']);
      expect(draft.votingDeadlineMillis, 5);
      expect(draft.hasPoint, isFalse);
    });
  });

  group('DraftsRepository (LocalStore fallback)', () {
    late _FakeAnalytics analytics;
    late DraftsRepository repo;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      analytics = _FakeAnalytics();
      repo = DraftsRepository(
        analytics: analytics,
        eventFactory: AnalyticsEventFactory(sessionId: 's'),
        useSqlite: false,
      );
    });

    test('save, list newest first, update and delete', () async {
      expect(await repo.save(_draft('a', updated: 1000)), isTrue);
      expect(await repo.save(_draft('b', updated: 3000)), isTrue);
      var list = await repo.list('u1');
      expect(list.map((d) => d.id), ['b', 'a']);

      // Updating an existing draft is not a new one.
      expect(await repo.save(_draft('a', updated: 5000, what: 'Walk')), isFalse);
      list = await repo.list('u1');
      expect(list.map((d) => d.id), ['a', 'b']);
      expect(list.first.whatToDo, 'Walk');

      await repo.delete('b', ownerUid: 'u1');
      expect((await repo.list('u1')).map((d) => d.id), ['a']);
      expect(await repo.list('other'), isEmpty);
    });

    test('DRAFT_CREATED only on first save, DRAFT_COMPLETED on complete', () async {
      await repo.save(_draft('a'));
      await repo.save(_draft('a', updated: 9000));
      await repo.complete('a', ownerUid: 'u1', meetingId: 'm1');

      final types = analytics.events.map((e) => e.eventType).toList();
      expect(types, [AnalyticsEventType.draftCreated, AnalyticsEventType.draftCompleted]);
      expect(analytics.events.first.step, 'MEETING_DRAFTS');
      expect(analytics.events.first.metadata['draftId'], 'a');
      expect(analytics.events.last.meetingId, 'm1');
      expect(analytics.events.last.metadata['meetingId'], 'm1');
      expect(await repo.byId('a', ownerUid: 'u1'), isNull);
    });
  });
}
