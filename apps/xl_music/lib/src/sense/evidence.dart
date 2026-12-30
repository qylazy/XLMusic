import 'models.dart';

String sensePeriod(DateTime date) => switch (date.toLocal().hour) {
  >= 5 && < 9 => '清晨',
  >= 9 && < 12 => '上午',
  >= 12 && < 18 => '下午',
  >= 18 && < 23 => '晚间',
  _ => '深夜',
};

String listeningScope(SenseEvent e) =>
    e.scene.isEmpty ? sensePeriod(e.time) : e.scene;
const skipDaysForCooldown = 3;
const senseRetention = Duration(days: 90);

bool inLearningWindow(SenseEvent event, DateTime now) =>
    event.weight.isFinite &&
    !event.time.isAfter(now) &&
    now.difference(event.time) < senseRetention;

int listeningDay(DateTime time) {
  final d = time.toLocal();
  return d.year * 10000 + d.month * 100 + d.day;
}

/// Today and the six previous local calendar days, consistent with the
/// day-only platform summaries, including when the clock changes for DST.
DateTime listeningWeekStart(DateTime time) {
  final d = time.toLocal();
  return DateTime(d.year, d.month, d.day - 6);
}

// DateTime.tryParse accepts overflow (e.g. February 30), which must not
// become another active day when reading an old or damaged snapshot.
DateTime? listeningDate(String day) {
  if (day.length != 10) return null;
  final date = DateTime.tryParse(day);
  return date != null && date.toIso8601String().startsWith(day) ? date : null;
}

// An optional platform summary can establish that two active dates contained
// different songs. The gap is in local calendar days, even across DST.
String? comparedDay(String day, int gap) {
  if (gap < 1 || gap >= senseRetention.inDays) return null;
  final date = listeningDate(day);
  if (date == null) return null;
  return DateTime.utc(
    date.year,
    date.month,
    date.day - gap,
  ).toIso8601String().substring(0, 10);
}

// A descriptive timeline and evidence of preference are different views of
// the same events. Retain skips for per-recording cooldowns, never as votes
// against artists. Reversing a favorite retracts that vote across days.
// Repeated queue entries must not displace a deliberate play on the same day.
Iterable<SenseEvent> preferenceEvents(
  Iterable<SenseEvent> events,
  DateTime now,
) {
  final chosen = <(String, int), SenseEvent>{};
  final favorites = <String, SenseEvent>{};
  final playlists = <String, SenseEvent>{};
  final skips = <(String, int, String), SenseEvent>{};
  for (final e in events) {
    if (!inLearningWindow(e, now)) continue;
    final day = listeningDay(e.time);
    if (e.isPlay) {
      if (e.preferenceWeight <= 0) continue;
      final key = (e.id, day);
      final previous = chosen[key];
      if (previous == null ||
          e.direct && !previous.direct ||
          e.direct == previous.direct &&
              (e.preferenceWeight > previous.preferenceWeight ||
                  e.preferenceWeight == previous.preferenceWeight &&
                      e.time.isAfter(previous.time))) {
        chosen[key] = e;
      }
    } else if (e.reason == 'favorite' || e.reason == 'unfavorite') {
      final previous = favorites[e.id];
      if (previous == null || !e.time.isBefore(previous.time)) {
        favorites[e.id] = e;
      }
    } else if (e.reason == 'playlist') {
      final previous = playlists[e.id];
      if (previous == null || e.time.isAfter(previous.time)) {
        playlists[e.id] = e;
      }
    } else if (e.reason == 'skip') {
      skips[(e.id, day, listeningScope(e))] = e;
    }
  }
  return [
    ...chosen.values,
    ...favorites.values.where((e) => e.reason == 'favorite'),
    ...playlists.values,
    ...skips.values,
  ]..sort((a, b) => a.time.compareTo(b.time));
}

// A missing credit and a list of collaborators are not individual artists.
final _ambiguousCredit = RegExp(
  r'[,、，/&;；]|\b(feat|ft|x|and)\b|^(?:未知(?:歌手|艺术家)?|群星|佚名|unknown(?: artist)?|various artists?|n/a|-+)$',
  caseSensitive: false,
);

bool individualArtist(String name) =>
    name.trim().isNotEmpty && !_ambiguousCredit.hasMatch(name.trim());

/// An opted-in platform summary can prove that an artist was chosen on a
/// calendar day. It cannot prove a play count or identify an individual song.
/// Never reinterpret old "completed"/"listen" buckets as intentional choices.
Map<String, int> recentPlatformArtists(
  Map<(String, String, String, String), int> totals,
  DateTime now,
) {
  final start = listeningWeekStart(now);
  final names = <String, String>{};
  final dates = <String, Set<String>>{};
  final latest = <String, String>{};
  for (final entry in totals.entries) {
    final (day, artist, _, kind) = entry.key;
    if (kind != 'chosen' ||
        entry.value < 1 ||
        entry.value > 2 ||
        !individualArtist(artist)) {
      continue;
    }
    final date = listeningDate(day);
    if (date == null || date.isBefore(start) || date.isAfter(now)) {
      continue;
    }
    final key = artist.trim().toLowerCase();
    (dates[key] ??= {}).add(day);
    if (day.compareTo(latest[key] ?? '') > 0) {
      latest[key] = day;
      names[key] = artist.trim();
    }
  }
  final keys = dates.keys.toList()
    ..sort((a, b) {
      final count = dates[b]!.length.compareTo(dates[a]!.length);
      if (count != 0) return count;
      final day = latest[b]!.compareTo(latest[a]!);
      return day != 0 ? day : a.compareTo(b);
    });
  return {for (final key in keys) names[key]!: dates[key]!.length};
}
