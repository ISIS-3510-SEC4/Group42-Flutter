import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:espoti/core/analytics/platform_scope.dart';
import 'package:espoti/core/compat/firestore_compat.dart';
import 'package:espoti/core/services/friend_code_service.dart';
import 'package:espoti/models/meeting_record.dart';
import 'package:espoti/models/meeting_vote.dart';
import 'package:espoti/models/transit_mode.dart';
import 'package:flutter_test/flutter_test.dart';

/// Sprint 4 · Búsqueda cross-platform.
///
/// Los documentos "tipo Kotlin" de estas pruebas son FORMATOS POSIBLES
/// (fechas como texto o Timestamp, estados en mayúsculas, números como texto),
/// no una copia del esquema real de Kotlin, que no está disponible en este
/// repositorio. El esquema real se confirma con
/// `node analytics/inspect_shared_schema.js`.
void main() {
  final at = DateTime.utc(2026, 11, 28, 15, 30);
  final ms = at.millisecondsSinceEpoch;

  group('FirestoreCompat.millis', () {
    test('accepts the date formats used by both apps', () {
      expect(FirestoreCompat.millis(ms), ms);
      expect(FirestoreCompat.millis(ms.toDouble()), ms);
      expect(FirestoreCompat.millis(Timestamp.fromMillisecondsSinceEpoch(ms)), ms);
      expect(FirestoreCompat.millis(at), ms);
      expect(FirestoreCompat.millis('$ms'), ms);
      expect(FirestoreCompat.millis('2026-11-28T15:30:00Z'), ms);
      expect(FirestoreCompat.millis({'seconds': ms ~/ 1000, 'nanoseconds': 0}), ms);
    });

    test('returns null for unknown values instead of throwing', () {
      expect(FirestoreCompat.millis(null), isNull);
      expect(FirestoreCompat.millis(''), isNull);
      expect(FirestoreCompat.millis('tomorrow'), isNull);
      expect(FirestoreCompat.millis(true), isNull);
    });
  });

  test('plain converts nested Timestamps and GeoPoints', () {
    final plain = FirestoreCompat.plain({
      'scheduledAt': Timestamp.fromMillisecondsSinceEpoch(ms),
      'meetingPoint': GeoPoint(4.6, -74.06),
      'candidates': [
        {'createdAt': Timestamp.fromMillisecondsSinceEpoch(ms)},
      ],
    });
    expect(plain['scheduledAt'], ms);
    expect(plain['meetingPoint'], {'lat': 4.6, 'lng': -74.06});
    expect((plain['candidates'] as List).first, {'createdAt': ms});
  });

  group('MeetingRecord.tryFromMap (cross-platform)', () {
    test('document written by Flutter is read as before', () {
      final record = MeetingRecord.tryFromMap({
        'id': 'm1',
        'organizerId': 'u1',
        'activity': 'Coffee',
        'dayLabel': 'Saturday',
        'timeLabel': '3:30 PM',
        'scheduledAt': ms,
        'transitMode': 'PUBLIC_TRANSIT',
        'budgetPerPerson': 20000,
        'meetingPoint': {'lat': 4.6, 'lng': -74.06},
        'status': 'scheduled',
        'createdAtClient': 1,
        'clientUpdatedAt': 2,
      })!;
      expect(record.scheduledAt, DateTime.fromMillisecondsSinceEpoch(ms));
      expect(record.transitMode, TransitMode.publicTransit);
      expect(record.status, MeetingRecord.scheduled);
      expect(record.updatedAtClient, 2);
    });

    test('other formats of the same fields are tolerated', () {
      final record = MeetingRecord.tryFromMap({
        'id': 'k1',
        'organizerId': 'u2',
        'activity': 'Study',
        'scheduledAt': '2026-11-28T15:30:00Z',
        'transitMode': 'public-transit',
        'budgetPerPerson': '15000',
        'meetingPoint': {'latitude': 4.6, 'longitude': -74.06},
        'status': 'PENDING_VOTES',
        'createdAt': ms,
        'updatedAt': ms + 10,
        'inviteeEmails': ['ana@uniandes.edu.co'],
      })!;
      expect(record.scheduledAt, DateTime.fromMillisecondsSinceEpoch(ms));
      expect(record.transitMode, TransitMode.publicTransit);
      expect(record.budgetPerPerson, 15000);
      expect(record.pointLat, 4.6);
      expect(record.pointLng, -74.06);
      expect(record.status, MeetingRecord.pendingVotes);
      expect(record.isVotingOpen, isTrue);
      expect(record.createdAtClient, ms);
      expect(record.updatedAtClient, ms + 10);
      // Optional labels absent: empty, never a crash.
      expect(record.dayLabel, '');
    });

    test('"CANCELLED" spelling maps to canceled', () {
      final record = MeetingRecord.tryFromMap(
          {'id': 'k2', 'organizerId': 'u', 'status': 'CANCELLED'})!;
      expect(record.status, MeetingRecord.canceled);
    });

    test('old minimal document does not throw and uses defaults', () {
      final record = MeetingRecord.tryFromMap({'id': 'old', 'organizerId': 'u'})!;
      expect(record.status, MeetingRecord.planning);
      expect(record.invitees, isEmpty);
      expect(record.candidates, isEmpty);
      expect(record.scheduledAt, isNull);
    });

    test('unexpected types in optional fields are ignored, not thrown', () {
      final record = MeetingRecord.tryFromMap({
        'id': 'weird',
        'organizerId': 'u',
        'activity': 42,
        'placeName': {'text': 'x'},
        'budgetPerPerson': 'n/a',
      });
      expect(record, isNotNull);
      expect(record!.activity, '');
      expect(record.placeName, isNull);
      expect(record.budgetPerPerson, isNull);
    });

    test('document without organizerId is rejected (rules contract)', () {
      expect(MeetingRecord.tryFromMap({'id': 'x', 'createdBy': 'u'}), isNull);
    });
  });

  test('TransitMode.fromWire accepts wire name, other casing and enum name', () {
    expect(TransitMode.fromWire('DRIVING'), TransitMode.driving);
    expect(TransitMode.fromWire('driving'), TransitMode.driving);
    expect(TransitMode.fromWire('public transit'), TransitMode.publicTransit);
    expect(TransitMode.fromWire('publicTransit'), TransitMode.publicTransit);
    expect(TransitMode.fromWire('TELEPORT'), isNull);
    expect(TransitMode.fromWire(3), isNull);
  });

  test('MeetingVote accepts votedAt as Timestamp', () {
    final vote = MeetingVote.tryFromMap({
      'voterUid': 'u1',
      'candidateKey': 'c0',
      'votedAt': Timestamp.fromMillisecondsSinceEpoch(ms),
      'email': 'Ana@Uniandes.edu.co',
    })!;
    expect(vote.votedAt, ms);
    expect(vote.email, 'ana@uniandes.edu.co');
  });

  group('FriendCodeService.publicProfile', () {
    test('reads Flutter field names', () {
      final p = FriendCodeService.publicProfile('doc1', {
        'firebaseUid': 'u1',
        'name': 'Laura',
        'avatarUrl': 'https://a/b.png',
        'email': 'private@x.com',
        'phone': '300',
      });
      expect(p, {'uid': 'u1', 'name': 'Laura', 'avatarUrl': 'https://a/b.png'});
    });

    test('tolerates other names and never exposes e-mail or phone', () {
      final p = FriendCodeService.publicProfile('doc2', {
        'firstName': 'Juan',
        'lastName': 'Pérez',
        'photoUrl': 'https://c/d.png',
        'email': 'private@x.com',
      });
      expect(p['uid'], 'doc2');
      expect(p['name'], 'Juan Pérez');
      expect(p['avatarUrl'], 'https://c/d.png');
      expect(p.containsKey('email'), isFalse);
      expect(p.containsKey('phone'), isFalse);
    });
  });

  test('PlatformScope covers both apps by default', () {
    expect(PlatformScope.all.platforms, ['FLUTTER', 'KOTLIN']);
    expect(PlatformScope.flutter.platforms, ['FLUTTER']);
  });
}
