part of 'controller.dart';

// Higher scores mean stronger evidence or a larger ambiguity to resolve.
// The score is only for selecting a question. It never weights the answer.
typedef _LearningCandidate = ({
  LearningPrompt prompt,
  int priority,
  bool considerAI,
});

extension _LearningQuestions on SenseController {
  List<SenseEvent> _recentLearningEvents() {
    final now = DateTime.now();
    final start = listeningWeekStart(now);
    return [
      for (final e in memory.events.reversed)
        if (inLearningWindow(e, now) && !e.time.isBefore(start)) e,
    ];
  }

  Iterable<(SenseEvent, SenseSong)> _heardSongs(List<SenseEvent> events) sync* {
    final seen = <String>{};
    for (final event in events) {
      if (!_heard(event) || !seen.add(event.id)) continue;
      final item = _songWithTags(event);
      if (item != null && validTaste(item.title)) yield (event, item);
    }
  }

  bool _canAskArtist(String artist) =>
      individualArtist(artist) &&
      validTaste(artist) &&
      journal.eligible(TasteNote(artist)) &&
      !_allNotes.any(
        (n) =>
            !n.tag &&
            (n.locked || journal.fromPortrait(n) || n.until != null) &&
            n.value.toLowerCase() == artist.toLowerCase(),
      ) &&
      !book.rules.any(
        (r) =>
            r.scene.isEmpty &&
            r.excludedArtist.toLowerCase() == artist.toLowerCase(),
      );

  LearningPrompt _startingPoint() {
    // No history is required. Prefer a new, concrete decision over asking
    // the same thing again or inventing a listening context.
    final known = {
      for (final n in _allNotes)
        if (n.tag) n.value,
      for (final r in book.rules)
        if (r.scene.isEmpty) ...r.excludedTags,
    };
    final groups = [
      (
        _l('最近听歌，你更喜欢哪种感觉？', 'What has felt right lately?'),
        const [
          ('平静', '安静放松', 'Calm and relaxing'),
          ('轻快', '轻松欢快', 'Bright and upbeat'),
          ('怀旧', '有点怀旧', 'Nostalgic'),
          ('热血', '有劲儿', 'Energetic'),
          ('治愈', '温暖治愈', 'Comforting'),
        ],
      ),
      (
        _l('这周，你比较想多听哪种歌？', 'Which would you enjoy more this week?'),
        const [
          ('国语', '国语歌', 'Mandarin songs'),
          ('英语', '英文歌', 'English songs'),
          ('纯音乐', '没有人声的', 'Instrumentals'),
          ('粤语', '粤语歌', 'Cantonese songs'),
        ],
      ),
      (
        _l('这几种音乐里，你最近更喜欢哪种？', 'Which style have you enjoyed lately?'),
        const [
          ('流行', '流行', 'Pop'),
          ('民谣', '民谣', 'Folk'),
          ('摇滚', '摇滚', 'Rock'),
          ('嘻哈', '说唱', 'Hip-hop'),
          ('电子', '电子', 'Electronic'),
        ],
      ),
    ];
    final previous = interactions.current.take(2).map((a) => a.text).toList();
    for (final fresh in [true, false]) {
      for (final (question, choices) in groups) {
        if (fresh && previous.any((text) => text.contains(question))) continue;
        final options = [
          for (final (label, zh, en) in choices)
            if (!known.contains(label) &&
                journal.eligible(TasteNote(label, tag: true)))
              LearningChoice(_l(zh, en), LearningEffect.tag, tag: label),
        ];
        if (options.length < 2) continue;
        return LearningPrompt(
          LearningTopic.explore,
          question,
          options.take(3).toList(),
          context: _l('只影响这周的推荐', 'For this week only'),
        );
      }
    }
    return LearningPrompt(
      LearningTopic.explore,
      _l('还有想补充的听歌偏好吗？', 'Anything else you’d like me to remember?'),
      [LearningChoice(_l('暂时没有', 'Nothing else'), LearningEffect.pass)],
    );
  }

  LearningPrompt _skipped(SenseSong song, {required bool liked}) =>
      LearningPrompt(
        LearningTopic.skips,
        _l(
          '最近几次跳过《${song.title}》，更像是哪种情况？',
          'What best explains skipping “${song.title}” lately?',
        ),
        [
          LearningChoice(
            _l('只是当时没心情', 'Just the wrong moment'),
            LearningEffect.pass,
          ),
          LearningChoice(
            _l('最近听多了', 'Overplayed lately'),
            LearningEffect.fewer,
          ),
          LearningChoice(
            _l('这首一直不合口味', 'This song isn’t for me'),
            LearningEffect.fewer,
            scope: LearningScope.permanent,
          ),
        ],
        songs: [song],
        context: liked
            ? _l('收藏过的歌 · 不改收藏', 'Saved track · Stays saved')
            : _l('之前主动听过', 'Previously chosen'),
      );

  LearningPrompt _artistOrTrack(
    SenseSong song,
    String context, {
    bool saved = false,
  }) {
    final artist = song.artist;
    return LearningPrompt(
      saved ? LearningTopic.detail : LearningTopic.trend,
      _l(
        '除了《${song.title}》，你也喜欢 $artist 的其他歌吗？',
        'Besides “${song.title}”, do you enjoy other songs by $artist?',
      ),
      [
        LearningChoice(_l('只喜欢这首', 'Just this song'), LearningEffect.onlyTrack),
        LearningChoice(
          _l('其他歌也喜欢', 'I like their other songs too'),
          LearningEffect.artist,
        ),
        LearningChoice(
          _l('最近才有点喜欢这位歌手', 'Only into this artist lately'),
          LearningEffect.artist,
          scope: LearningScope.week,
        ),
      ],
      artist: artist,
      songs: [song],
      scope: LearningScope.permanent,
      context: context,
    );
  }

  LearningPrompt _artistContext(SenseSong song, String scene, int days) {
    final artist = song.artist;
    final when = sensePeriods.contains(scene) ? scene : '$scene时';
    final en = learningLabel(scene, english: true);
    return LearningPrompt(
      LearningTopic.pattern,
      _l(
        '你更喜欢在$when听 $artist，还是平时也喜欢？',
        'Do you enjoy $artist mainly at this time ($en), or anytime?',
      ),
      [
        LearningChoice(
          _l('更适合$when听', 'Mainly then'),
          LearningEffect.artist,
          scene: scene,
        ),
        LearningChoice(_l('平时也喜欢', 'Anytime'), LearningEffect.artist),
        LearningChoice(
          _l('只是这阵子喜欢', 'Only lately'),
          LearningEffect.artist,
          scope: LearningScope.week,
        ),
      ],
      artist: artist,
      songs: [song],
      scope: LearningScope.permanent,
      context: _l('近 7 天有 $days 天在$when点过歌', '$en · $days days this week'),
    );
  }

  LearningPrompt _tagScope(SenseSong song, String tag, {SenseSong? other}) {
    final label = learningLabel(tag, english: english);
    return LearningPrompt(
      LearningTopic.pattern,
      other == null
          ? _l(
              '《${song.title}》标了「$tag」。平时你也喜欢这类歌吗？',
              '“${song.title}” is tagged “$label”. Do you usually enjoy that?',
            )
          : _l(
              '《${song.title}》和《${other.title}》都标了「$tag」。平时也喜欢这类歌吗？',
              '“${song.title}” and “${other.title}” share the tag “$label”. Do you usually enjoy it?',
            ),
      [
        LearningChoice(
          _l('平时也喜欢', 'Usually, yes'),
          LearningEffect.tag,
          tag: tag,
        ),
        LearningChoice(
          _l('只是最近喜欢', 'Only lately'),
          LearningEffect.tag,
          tag: tag,
          scope: LearningScope.week,
        ),
        if (other == null)
          LearningChoice(
            _l('只喜欢这首', 'Just this song'),
            LearningEffect.onlyTrack,
          )
        else
          LearningChoice(
            _l('只喜欢这两首', 'Just those two'),
            LearningEffect.onlyPair,
          ),
      ],
      songs: [song, ?other],
      scope: LearningScope.permanent,
      context: other == null
          ? _l('来自曲库标签', 'Library tag')
          : _l('两首歌的共同点', 'Shared library tag'),
    );
  }

  LearningPrompt _compare(SenseSong song, SenseSong other) => LearningPrompt(
    LearningTopic.compare,
    _l('这两首里，哪首更合你最近的口味？', 'Which fits your taste better lately?'),
    [
      LearningChoice(song.title, LearningEffect.first),
      LearningChoice(other.title, LearningEffect.second),
      LearningChoice(_l('都喜欢', 'Both'), LearningEffect.both),
      LearningChoice(_l('都不喜欢', 'Neither'), LearningEffect.neither),
    ],
    songs: [song, other],
    context: _l('只调整这两首 · 7 天', 'Only these tracks · 7 days'),
  );

  _LearningCandidate? _candidateFor(
    SenseSong song,
    String reason, {
    required List<SenseEvent> events,
    required List<(SenseEvent, SenseSong)> heard,
    required Set<String> answered,
    required bool manual,
  }) {
    if (answered.contains(song.id) || !validTaste(song.title)) return null;
    final history = events.where((e) => e.id == song.id);
    final plays = history
        .where((e) => e.isPlay && e.direct && e.weight > 0)
        .toList();
    final saved = reason == 'favorite';
    final track = _localTracks[song.id];
    final liked =
        saved ||
        (track != null
            ? store.isFavorite(track)
            : history
                      .where(
                        (e) =>
                            e.reason == 'favorite' || e.reason == 'unfavorite',
                      )
                      .firstOrNull
                      ?.reason ==
                  'favorite');
    if (reason == 'skip') {
      // Two unrelated skips, a retry loop or an unfamiliar song don't
      // contradict a listener's tastes. Only ask about a real reversal.
      final skips = history
          .takeWhile((e) => !(e.direct && e.reason != 'playlist'))
          .where((e) => e.reason == 'skip')
          .toList();
      final days = skips.map((e) => listeningDay(e.time)).toSet();
      if (skips.length < 2 || (!liked && (plays.isEmpty || days.length < 2))) {
        return null;
      }
      return (
        prompt: _skipped(song, liked: liked),
        priority: 6,
        considerAI: false,
      );
    }

    // The queue and old events with no known origin do not tell us the
    // listener chose this track, even when they explicitly ask a question.
    if (plays.isEmpty && !liked) return null;
    final canAskArtist = _canAskArtist(song.artist);
    final artistKey = song.artist.trim().toLowerCase();
    final days = plays.map((e) => listeningDay(e.time)).toSet();
    final works = <String>{};
    final dates = <int>{};
    if (canAskArtist && plays.isNotEmpty) {
      final scene = listeningScope(plays.first);
      final scopedWorks = <String>{}, scopedDates = <int>{};
      for (final e in events) {
        if (!e.isPlay ||
            !e.direct ||
            e.weight <= 0 ||
            answered.contains(e.id)) {
          continue;
        }
        final local = _localTracks[e.id];
        final artist =
            memory.artistFor(e) ?? local?.artist ?? memory.songFor(e)?.artist;
        if (artist?.trim().toLowerCase() != artistKey) continue;
        final work = senseWork(memory.songFor(e)?.title ?? local?.title ?? '');
        if (work.isEmpty) continue;
        final day = listeningDay(e.time);
        works.add(work);
        dates.add(day);
        if (listeningScope(e) == scene) {
          scopedWorks.add(work);
          scopedDates.add(day);
        }
      }
      if (scopedWorks.length >= 2 &&
          scopedDates.length >= 2 &&
          scopedDates.length * 3 >= dates.length * 2 &&
          (senseScenes.contains(scene) || sensePeriods.contains(scene)) &&
          journal.eligible(TasteNote(song.artist, scene: scene)) &&
          !book.rules.any(
            (r) =>
                r.scene == scene && r.excludedArtist.toLowerCase() == artistKey,
          )) {
        return (
          prompt: _artistContext(song, scene, scopedDates.length),
          priority: 5,
          considerAI: false,
        );
      }
    }

    final available = song.tags.toSet().where(_canAskTag).toList();
    // Prefer a specific commonality over a broad language/genre match.
    int specificity(String tag) => _directions.containsKey(tag)
        ? 0
        : senseLabelGroups['language']!.contains(tag)
        ? 2
        : 1;
    available.sort((a, b) => specificity(a).compareTo(specificity(b)));
    SenseSong? peer;
    if (plays.isNotEmpty) {
      for (final (event, other) in heard) {
        if (!event.isPlay ||
            !event.direct ||
            event.weight <= 0 ||
            event.id == song.id ||
            answered.contains(event.id) ||
            senseWork(other.title) == senseWork(song.title) ||
            interactions.recentlyAsked(other)) {
          continue;
        }
        final common = available.where(other.tags.contains).firstOrNull;
        if (common != null &&
            other.artist.trim().toLowerCase() != artistKey &&
            (manual ||
                listeningDay(event.time) != listeningDay(plays.first.time))) {
          return (
            prompt: _tagScope(song, common, other: other),
            priority: 4,
            considerAI: false,
          );
        }
        if (manual &&
            !aiInteractions &&
            !saved &&
            event.session.isNotEmpty &&
            event.session == plays.first.session) {
          peer ??= other;
        }
      }
    }
    final platformDays =
        canAskArtist && plays.isNotEmpty && song.id.startsWith('cloud:')
        ? memory.week.platformDays[song.artist.trim()] ?? 0
        : 0;
    final repeated =
        days.length >= 2 ||
        platformDays >= 2 ||
        (works.length >= 2 && dates.length >= 2);
    if (!manual && !saved && !repeated) return null;

    final alternative = available
        .skip(1)
        .where(
          (t) =>
              _directions.containsKey(t) &&
              _distinctDirections(available.first, t),
        )
        .firstOrNull;
    if (alternative != null && (manual || repeated || plays.isNotEmpty)) {
      return (
        prompt: _contrast(
          [available.first, alternative],
          song: song,
          generated: false,
          context: _l('来自曲库标签', 'Library tags'),
        ),
        priority: 3,
        considerAI: false,
      );
    }
    if (available.isNotEmpty && (manual || repeated || plays.isNotEmpty)) {
      return (
        prompt: _tagScope(song, available.first),
        priority: 3,
        considerAI: false,
      );
    }
    if (!repeated && !liked && peer != null) {
      return (prompt: _compare(song, peer), priority: 2, considerAI: false);
    }
    final context = saved
        ? _l('刚刚收藏', 'Just saved')
        : liked
        ? _l('来自你的收藏', 'From your favorites')
        : days.length >= 2
        ? _l(
            '近 7 天有 ${days.length} 天点过这首',
            'Chosen on ${days.length} days this week',
          )
        : repeated
        ? _l('这周多次点过这位歌手', 'Artist chosen on several days')
        : _l('最近听过', 'Recently heard');
    if (!canAskArtist && !aiInteractions) return null;
    return (
      prompt: canAskArtist
          ? _artistOrTrack(song, context, saved: saved)
          : _startingPoint(),
      priority: saved || liked || repeated
          ? 3
          : plays.isNotEmpty
          ? 1
          : 0,
      considerAI: true,
    );
  }

  void _presentLearning(LearningPrompt prompt, {required bool manual}) {
    if (!interactions.recordPrompt(prompt, manual: manual)) return;
    _pendingQuestion = prompt;
    _deferred = _snoozed = false;
    _emit();
  }

  bool _ask({SenseSong? trigger, String reason = 'manual'}) {
    final manual = trigger == null;
    final events = _recentLearningEvents();
    final heard = _heardSongs(events).take(12).toList();
    final answered = _songVotes.keys.toSet();
    if (trigger != null && events.isEmpty) return false;
    final options = trigger == null ? heard : [(events.first, trigger)];
    _LearningCandidate? best;
    SenseSong? anchor;
    for (final (event, song) in options) {
      if (interactions.recentlyAsked(song)) continue;
      final candidate = _candidateFor(
        song,
        manual ? event.reason : reason,
        events: events,
        heard: heard,
        answered: answered,
        manual: manual,
      );
      if (candidate != null &&
          (best == null || candidate.priority > best.priority)) {
        best = candidate;
        anchor = song;
      }
    }
    if (best == null || anchor == null) {
      // Asking explicitly should work even with a brand-new library. Keep
      // this local instead of sending a queue or inventing a listening habit.
      if (manual) _presentLearning(_startingPoint(), manual: true);
      return false;
    }
    if (best.considerAI &&
        aiInteractions &&
        budget.enabled &&
        !busy &&
        _profileDialogs == 0 &&
        events.any((e) => e.id == anchor!.id && e.isPlay)) {
      _pendingQuestion = null;
      _deferred = _snoozed = false;
      unawaited(_generateInteraction(anchor, reason, best.prompt));
    } else {
      _presentLearning(best.prompt, manual: manual);
    }
    return true;
  }
}

extension _QuestionValidation on SenseController {
  // Compatibility with short natural-language follow-ups. Every reply must
  // name a distinct, positive preference in the visible text. No hidden tags.
  LearningPrompt _followUpPrompt(Map data, LearningAnswer answer) {
    if (data.containsKey('focus')) {
      return _contrast(
        _readDirections(data),
        song: null,
        parent: answer.text,
        scope: answer.scope,
      );
    }
    final question = data['question'], raw = data['options'];
    if (question is! String ||
        !validTaste(question) ||
        !simpleQuestionText(question, english: english) ||
        !RegExp(
          r'喜欢|偏爱|偏好|\b(?:prefer|like)\b',
          caseSensitive: false,
        ).hasMatch(question) ||
        RegExp(
          r'不|少听|讨厌|再听|重听|回放|重放|跳过|更少|避免|排除|反感|最|again|replay|skip|avoid|never|less|not|n.t\b',
          caseSensitive: false,
        ).hasMatch(question) ||
        answer.text.contains(question) ||
        raw is! List ||
        raw.length < 2 ||
        raw.length > 3) {
      throw const FormatException();
    }
    final seen = <String>{};
    final choices = <LearningChoice>[];
    for (final item in raw) {
      if (item is! String ||
          !validTaste(item) ||
          !simpleChoiceText(item, english: english)) {
        throw const FormatException();
      }
      final preference = sensePreference(item);
      if (preference == null ||
          !preference.tag ||
          preference.less ||
          !_canAskTag(preference.value) ||
          !seen.add(preference.value)) {
        throw const FormatException();
      }
      choices.add(
        LearningChoice(item.trim(), LearningEffect.tag, tag: preference.value),
      );
    }
    return LearningPrompt(
      LearningTopic.followUp,
      question.trim(),
      choices,
      generated: true,
      parent: _parentExcerpt(answer.text),
      context: _l('接着上次的回答', 'From your reply'),
      scope: answer.scope,
    );
  }
}
