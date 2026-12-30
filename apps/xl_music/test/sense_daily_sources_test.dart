import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/accounts.dart';
import 'package:xl_music/src/sense/daily_sources.dart';
import 'package:xl_music/src/sense/models.dart';
import 'package:xl_music/src/unified_music.dart';

void main() {
  test('an entire platform feed cannot crowd out library picks before or after ranking', () {
    List<int> pick(Iterable<int> songs, int count) => memoryFirst(
      songs,
      count,
      unconfirmed: (id) => id > 100,
      demoted: (id) => id < 0,
    );
    final feed = List.generate(120, (i) => i + 101);
    final own = List.generate(80, (i) => i + 1);
    final pool = pick([-1, ...feed, ...own], 64);
    expect(pool.where((id) => id > 100), hasLength(12));
    expect(pool.where((id) => id <= 100), own.take(52));
    expect(pick([...pool.where((id) => id > 100), ...own], 10), [
      1,
      2,
      3,
      4,
      101,
      5,
      6,
      7,
      8,
      102,
    ]);
    expect(pick([-1, 101, 102, 1, 103], 5), [1, 101, 102, 103, -1]);
    expect(pick(feed, 10), feed.take(10));
    expect(pick(feed, 0), isEmpty);
  });

  test(
    'only verified matches can earn extra places in a crowded shortlist',
    () {
      final picks = memoryFirst<int>(
        [for (var i = 0; i < 150; i++) i, -1, 999, 1000, 1001, 1002],
        10,
        unconfirmed: (id) => id < 50 || id == 999,
        demoted: (id) => id < 0,
        matched: (id) => id < 0 || id >= 999,
      );
      expect(picks, hasLength(10));
      expect(picks.take(4), [50, 51, 52, 53]);
      expect(picks.skip(7), [1000, 1001, 1002]);
      expect(picks, isNot(contains(999)));
      expect(picks, isNot(contains(-1)));
    },
  );

  test('old mixes, partial feeds and damaged daily reports stay distinct', () {
    expect(DailySources.read(null), isNull);
    final partial = const DailySources(
      feeds: 2,
      failed: 1,
      received: 40,
      eligible: 17,
      sent: 12,
      total: 64,
      searched: 3,
      verified: 2,
    ).toJson();
    expect(DailySources.read(partial)?.toJson(), partial);
    for (final bad in [
      {'failed': 3},
      {'received': -1},
      {'total': 65},
      {'total': 11},
      {'eligible': 11},
      {'sent': -1},
      {'searched': 13},
      {'searched': 1},
      {'verified': -1},
      {'verified': '2'},
      {'unanswered': 2},
      {'unanswered': -1},
    ]) {
      expect(DailySources.read({...partial, ...bad}), isNull, reason: '$bad');
    }
    final original = {...partial}
      ..remove('searched')
      ..remove('verified');
    expect(DailySources.read(original)?.verified, 0);
  });

  test('fresh discoveries retain leading picks and respect demotions', () {
    final ranked = [1, 2, 3, 4, 5, 6, 7, -1, -2, -3, -4];
    bool platform(int n) => n < 0;
    bool promotable(int n) => n != -1;
    final picks = dailyVariety(
      ranked,
      6,
      platform: platform,
      promotable: promotable,
    );
    expect(picks, [1, 2, 3, 4, -2, -3]);
    expect(
      dailyVariety(
        [1, 2, 3, 4, -1, -2, -3, -4],
        6,
        platform: platform,
        promotable: promotable,
      ),
      [1, 2, 3, 4, -2, -3],
    );
    final shown = spreadDailyDiscoveries(
      picks,
      platform: platform,
      promotable: promotable,
    );
    expect(shown, [1, 2, -2, 3, 4, -3]);
    expect(ranked.take(6), [1, 2, 3, 4, 5, 6]);
    expect(
      spreadDailyDiscoveries(
        [1, 2, 3, -1],
        platform: platform,
        promotable: promotable,
      ),
      [1, 2, 3, -1],
    );
    expect(
      dailyVariety(ranked, 3, platform: platform, promotable: (_) => false),
      [1, 2, 3],
    );
    expect(
      dailyVariety(ranked, 0, platform: platform, promotable: promotable),
      isEmpty,
    );
  });

  test(
    'reusing one immutable item cannot alias accounts, routes or sources',
    () {
      const item = AccountItem('123', 'Example', 'Artist');
      const qq = CloudMusicRow((
        platform: AccountPlatform.qq,
        web: false,
      ), item);
      const web = CloudMusicRow((
        platform: AccountPlatform.qq,
        web: true,
      ), item);
      const other = CloudMusicRow((
        platform: AccountPlatform.netease,
        web: false,
      ), item);
      final original = senseCloudId(qq, 'first');
      expect({
        original,
        senseCloudId(qq, 'second'),
        senseCloudId(web, 'first'),
        senseCloudId(other, 'first'),
      }, hasLength(4));
      expect(senseCloudId(qq, 'first'), original);
    },
  );
}
