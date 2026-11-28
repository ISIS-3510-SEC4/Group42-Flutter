/// Pure aggregation of the user's meeting history for the My Stats screen.
///
/// Top-level and free of Flutter/Firebase so it can run on a background
/// isolate via `compute`. Input and output are plain Maps/Lists only.
///
/// Input:
///  - `meetings`: list of `MeetingRecord.toJson()` maps.
///  - `uid`: current user id (decides organized vs invited).
///  - `nowMs`: reference time in epoch millis.
///  - `email` (optional): current user's e-mail, excluded from top friends.
Map<String, dynamic> aggregateUserStats(Map<String, dynamic> input) {
  final uid = input['uid'] as String? ?? '';
  final nowMs = (input['nowMs'] as num?)?.toInt() ??
      DateTime.now().millisecondsSinceEpoch;
  final selfEmail = (input['email'] as String? ?? '').trim().toLowerCase();
  final raw = input['meetings'];
  final meetings = raw is List ? raw : const [];

  final now = DateTime.fromMillisecondsSinceEpoch(nowMs);
  // Last 6 months, oldest first, as "yyyy-MM" keys.
  final monthKeys = <String>[
    for (var i = 5; i >= 0; i--) _monthKey(DateTime(now.year, now.month - i)),
  ];
  final perMonth = {for (final k in monthKeys) k: 0};

  var total = 0;
  var attended = 0;
  var upcoming = 0;
  var canceled = 0;
  var organized = 0;
  var invited = 0;
  final friends = <String, int>{};
  final places = <String, int>{};
  final activities = <String, int>{};
  final transit = <String, int>{};
  // BQ type 4: place + category pairs.
  final areas = <String, _Area>{};
  final seenIds = <String>{};

  // Single pass over the meetings.
  for (final item in meetings) {
    if (item is! Map) continue;
    final id = item['id'];
    if (id is String && !seenIds.add(id)) continue;
    total++;

    final status = item['status'] as String? ?? 'planning';
    final scheduledMs = (item['scheduledAt'] as num?)?.toInt();
    final isCanceled = status == 'canceled';
    if (isCanceled) {
      canceled++;
    } else if (scheduledMs != null && scheduledMs < nowMs) {
      attended++;
    } else {
      upcoming++;
    }

    if (item['organizerId'] == uid) {
      organized++;
    } else {
      invited++;
    }

    // Month histogram (canceled meetings are not counted).
    if (!isCanceled && scheduledMs != null) {
      final key = _monthKey(DateTime.fromMillisecondsSinceEpoch(scheduledMs));
      if (perMonth.containsKey(key)) perMonth[key] = perMonth[key]! + 1;
    }

    for (final name in _friendNames(item, selfEmail)) {
      friends[name] = (friends[name] ?? 0) + 1;
    }

    final activity = (item['activity'] as String? ?? '').trim();
    if (activity.isNotEmpty) {
      activities[activity] = (activities[activity] ?? 0) + 1;
    }

    final mode = item['transitMode'];
    if (mode is String && mode.isNotEmpty) {
      transit[mode] = (transit[mode] ?? 0) + 1;
    }

    final place = (item['placeName'] as String? ?? '').trim();
    if (place.isNotEmpty && !isCanceled) {
      places[place] = (places[place] ?? 0) + 1;
      final category = (item['placeCategory'] as String? ?? '').trim();
      final areaKey = '$place|$category';
      (areas[areaKey] ??= _Area(place, category)).count++;
    }
  }

  final topAreas = areas.values.toList()
    ..sort((a, b) {
      final byCount = b.count.compareTo(a.count);
      return byCount != 0 ? byCount : a.place.compareTo(b.place);
    });

  final categories = <String, int>{};
  for (final a in areas.values) {
    if (a.category.isEmpty) continue;
    categories[a.category] = (categories[a.category] ?? 0) + a.count;
  }

  return {
    'totals': {
      'total': total,
      'attended': attended,
      'upcoming': upcoming,
      'canceled': canceled,
      'organized': organized,
      'invited': invited,
    },
    'topFriends': _top(friends, 5),
    'topPlaces': _top(places, 5),
    'topActivities': _top(activities, 5),
    'meetingsPerMonth': [
      for (final k in monthKeys) {'month': k, 'count': perMonth[k]},
    ],
    'transitModes': _top(transit, transit.length),
    'topAreas': [
      for (final a in topAreas.take(5))
        {'placeName': a.place, 'placeCategory': a.category, 'count': a.count},
    ],
    'topCategories': _top(categories, 5),
  };
}

class _Area {
  _Area(this.place, this.category);
  final String place;
  final String category;
  int count = 0;
}

String _monthKey(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}';

/// Invitee display names, deduplicated per meeting and without the user.
Iterable<String> _friendNames(Map item, String selfEmail) {
  final names = <String>{};
  final invitees = item['invitees'];
  if (invitees is List && invitees.isNotEmpty) {
    for (final i in invitees) {
      if (i is! Map) continue;
      final email = (i['email'] as String? ?? '').trim().toLowerCase();
      if (selfEmail.isNotEmpty && email == selfEmail) continue;
      final name = (i['name'] as String? ?? '').trim();
      final display = name.isNotEmpty ? name : email;
      if (display.isNotEmpty) names.add(display);
    }
  } else {
    final legacy = item['inviteeNames'];
    if (legacy is List) {
      for (final n in legacy) {
        final name = n.toString().trim();
        if (name.isNotEmpty) names.add(name);
      }
    }
  }
  return names;
}

/// Entries sorted by count desc (then name), limited to [limit].
List<Map<String, dynamic>> _top(Map<String, int> counts, int limit) {
  final entries = counts.entries.toList()
    ..sort((a, b) {
      final byCount = b.value.compareTo(a.value);
      return byCount != 0 ? byCount : a.key.compareTo(b.key);
    });
  return [
    for (final e in entries.take(limit)) {'name': e.key, 'count': e.value},
  ];
}
