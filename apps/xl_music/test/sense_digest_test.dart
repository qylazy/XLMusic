import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:xl_music/src/sense/digest.dart';
import 'package:xl_music/src/sense/models.dart';
import 'package:xl_music/src/sense/recommend.dart';

void main() {
  final now = DateTime(2026, 12, 22);
  SenseEvent event(int id, int days, [String reason = 'completed']) =>
      SenseEvent(
        id: '$id',
        time: now.subtract(Duration(days: days)),
        scene: '',
        weight: reason == 'skip' ? -2 : 2,
        session: '$days',
        reason: reason,
      );
  test('every loaded song contributes, examples prefer the request and exclude blocked credits', () async {
    final songs = [
      for (var i = 0; i < 1500; i++)
        SenseSong(
          id: '$i',
          title: '作品$i',
          artist: '歌手$i',
          favorite: i >= 100,
          tags: i >= 1498 ? ['伤感', '弦乐'] : ['摇滚'],
        ),
    ];
    final events = [for (var i = 0; i < 100; i++) event(i, 1)];
    const intent = SenseIntent(tags: ['伤感'], excludedArtist: '歌手1499');
    final digest = await summarizeTaste(
      songs,
      events,
      intent,
      now: now,
      expanded: true,
    );
    expect(digest.total, 1500);
    expect(digest.saved, 1400);
    expect(digest.heard, 100);
    expect(digest.favorites, hasLength(1399));
    expect(digest.recent, hasLength(100));
    expect(digest.favorites.first.id, '1498');
    expect(digest.profile['相关作品常见特征'], ['弦乐']);
    final capped = await summarizeTaste(songs, [], intent, now: now);
    expect(capped.favorites, hasLength(8));
    expect(capped.favorites.first.id, '1498');
    expect(capped.heard, 0);
    expect(capped.profile, isNot(contains('近7天常听')));
  });
  test('long-term, weekly and repeated skips are separate, unsupported labels stay private', () async {
    final songs = [
      for (var i = 0; i < 6; i++)
        SenseSong(
          id: '$i',
          title: '作品$i',
          artist: '歌手$i',
          tags: [
            i == 0
                ? '吉他'
                : i == 1
                ? '流行'
                : '电子',
            'private',
          ],
        ),
    ];
    final events = [
      event(0, 9),
      event(1, 2),
      event(1, 3),
      event(0, 95),
      for (var i = 2; i < 5; i++) ...[
        event(i, 1, 'skip'),
        event(i, 2, 'skip'),
        event(i, 3, 'skip'),
      ],
    ];
    final d = await summarizeTaste(
      songs,
      events,
      const SenseIntent(),
      now: now,
    );
    expect(d.profile['收藏、歌单和较早点播的标签'], ['吉他']);
    expect(d.profile['近7天常听'], ['流行']);
    expect(d.profile['最近跳过的歌曲标签（仅描述）'], ['电子']);
    for (final control in [
      await summarizeTaste(
        songs,
        events
            .where((e) => e.time != now.subtract(const Duration(days: 3)))
            .toList(),
        const SenseIntent(),
        now: now,
      ),
      await summarizeTaste(
        songs,
        events,
        const SenseIntent(scene: '通勤'),
        now: now,
      ),
    ]) {
      expect(control.profile.keys, isNot(contains('最近跳过的歌曲标签（仅描述）')));
    }
    expect(d.plays, {'1': 2});
    expect(jsonEncode(d.profile), isNot(contains('private')));
    expect(senseMetadataTags('错过', ''), isEmpty);
    expect(senseMetadataTags('夜（弦乐）', ''), contains('弦乐'));
  });
  test('large requests are reduced recursively and cover the tail', () async {
    final rows = [
      for (var i = 0; i < 3000; i++) <Object>['歌曲$i', '歌手$i', 1, 0],
    ];
    final seen = <String>{};
    final result = await condenseCredits(rows, 1000, (
      batch,
      round,
      index,
      total,
    ) async {
      expect(batch.length, lessThanOrEqualTo(1000));
      final list = jsonDecode(batch) as List;
      if (round == 1) seen.addAll(list.map((row) => row[0] as String));
      return jsonEncode({
        'order': [-1, 99999, list.length - 1, list.length - 1],
      });
    });
    expect(seen, hasLength(rows.length));
    expect(result.last, same(rows.last));
    expect(jsonEncode(result).length, lessThanOrEqualTo(1000));
    await expectLater(
      condenseCredits(rows, 1000, (_, a, b, c) async => '{"order":[-1]}'),
      throwsFormatException,
    );
  });
}
