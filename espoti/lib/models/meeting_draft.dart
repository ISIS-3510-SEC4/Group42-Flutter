import 'dart:convert';

import 'contact.dart';
import 'transit_mode.dart';

/// A meeting the user started but did not schedule yet. Stored only on this
/// device (SQLite table `meeting_drafts`), never in Firestore.
///
/// Payload keys shared with the Kotlin app: whatToDo, date, time, latitude,
/// longitude, invitedFriendIds, votingDeadlineMillis. The rest are Flutter
/// extras (transit mode, full invitee data, point label, address text).
class MeetingDraft {
  final String id;
  final String ownerUid;
  final DateTime createdAt;
  final DateTime updatedAt;

  // Payload.
  final String whatToDo;
  final String date; // yyyy-MM-dd, as shown in the form
  final String time; // e.g. "2:00 pm", as shown in the form
  final double? latitude;
  final double? longitude;
  final TransitMode? transitMode;
  final List<GoogleContact> invitees;
  final String? pointLabel;
  final String address;
  final int? votingDeadlineMillis; // Kotlin only, kept on round trips

  const MeetingDraft({
    required this.id,
    required this.ownerUid,
    required this.createdAt,
    required this.updatedAt,
    this.whatToDo = '',
    this.date = '',
    this.time = '',
    this.latitude,
    this.longitude,
    this.transitMode,
    this.invitees = const [],
    this.pointLabel,
    this.address = '',
    this.votingDeadlineMillis,
  });

  bool get hasPoint => latitude != null && longitude != null;

  /// Short title for lists.
  String get title => whatToDo.trim().isEmpty ? 'Untitled meeting' : whatToDo.trim();

  List<String> get invitedFriendIds => [for (final c in invitees) c.id];

  Map<String, Object?> payloadToJson() => {
        'whatToDo': whatToDo,
        'date': date,
        'time': time,
        'latitude': latitude,
        'longitude': longitude,
        'invitedFriendIds': invitedFriendIds,
        'votingDeadlineMillis': votingDeadlineMillis,
        'transitMode': transitMode?.wireName,
        'invitees': [
          for (final c in invitees)
            {
              'id': c.id,
              'name': c.name,
              'email': c.email,
              'phone': c.phone,
              'photoUrl': c.photoUrl,
            },
        ],
        'pointLabel': pointLabel,
        'address': address,
      };

  /// Full object (used by the SharedPreferences fallback and tests).
  Map<String, Object?> toJson() => {
        'id': id,
        'ownerUid': ownerUid,
        'createdAt': createdAt.millisecondsSinceEpoch,
        'updatedAt': updatedAt.millisecondsSinceEpoch,
        'payload': payloadToJson(),
      };

  factory MeetingDraft.fromJson(Map<String, dynamic> json) => MeetingDraft.fromParts(
        id: json['id'] as String,
        ownerUid: json['ownerUid'] as String? ?? '',
        createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
        updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
        payload: json['payload'] is Map
            ? Map<String, dynamic>.from(json['payload'] as Map)
            : const {},
      );

  /// SQLite row (snake_case columns like the Kotlin table).
  Map<String, Object?> toRow() => {
        'id': id,
        'owner_uid': ownerUid,
        'payload': jsonEncode(payloadToJson()),
        'created_at': createdAt.millisecondsSinceEpoch,
        'updated_at': updatedAt.millisecondsSinceEpoch,
      };

  factory MeetingDraft.fromRow(Map<String, Object?> row) {
    Map<String, dynamic> payload = const {};
    try {
      final decoded = jsonDecode(row['payload'] as String? ?? '{}');
      if (decoded is Map) payload = Map<String, dynamic>.from(decoded);
    } catch (_) {
      // Corrupt payload: show an empty draft instead of failing the list.
    }
    return MeetingDraft.fromParts(
      id: row['id'] as String,
      ownerUid: row['owner_uid'] as String? ?? '',
      createdAt: (row['created_at'] as num?)?.toInt() ?? 0,
      updatedAt: (row['updated_at'] as num?)?.toInt() ?? 0,
      payload: payload,
    );
  }

  factory MeetingDraft.fromParts({
    required String id,
    required String ownerUid,
    required int createdAt,
    required int updatedAt,
    required Map<String, dynamic> payload,
  }) {
    final rawInvitees = payload['invitees'];
    final List<GoogleContact> invitees;
    if (rawInvitees is List && rawInvitees.isNotEmpty) {
      invitees = [
        for (final raw in rawInvitees.whereType<Map>())
          GoogleContact(
            id: raw['id']?.toString() ?? '',
            name: raw['name']?.toString() ?? '',
            email: raw['email']?.toString() ?? '',
            phone: raw['phone']?.toString() ?? '',
            photoUrl: raw['photoUrl']?.toString() ?? '',
          ),
      ];
    } else {
      // Kotlin drafts only carry ids.
      final ids = payload['invitedFriendIds'];
      invitees = ids is List
          ? [for (final id in ids) GoogleContact(id: '$id', name: '$id', email: '')]
          : const [];
    }
    return MeetingDraft(
      id: id,
      ownerUid: ownerUid,
      createdAt: DateTime.fromMillisecondsSinceEpoch(createdAt),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(updatedAt),
      whatToDo: payload['whatToDo']?.toString() ?? '',
      date: payload['date']?.toString() ?? '',
      time: payload['time']?.toString() ?? '',
      latitude: (payload['latitude'] as num?)?.toDouble(),
      longitude: (payload['longitude'] as num?)?.toDouble(),
      transitMode: TransitMode.fromWire(payload['transitMode']),
      invitees: invitees,
      pointLabel: payload['pointLabel'] as String?,
      address: payload['address']?.toString() ?? '',
      votingDeadlineMillis: (payload['votingDeadlineMillis'] as num?)?.toInt(),
    );
  }
}
