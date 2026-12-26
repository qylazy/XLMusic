part of 'controller.dart';

// Keep the decision local. A model can pick among real ambiguities or
// rephrase the question, but cannot prescribe votes or storage duration.
extension _LearningQuestions on SenseController {
  Iterable<(SenseEvent, SenseSong)> _heardSongs() sync* {
    final seen = <String>{};
    for (final event in memory.events.reversed) {
      if (!_heard(event) || !seen.add(event.id)) continue;
      final item = _songWithTags(event);
      if (item != null) {
        yield (event, item);
      } else {
        final track = _localTracks[event.id];
        if (track != null && validTaste(track.title)) {
          yield (
            event,
            SenseSong(
              id: event.id,
              title: track.title,
              artist: track.artist,
              tags: tags.labels(track),
            ),
          );
        }
      }
    }
  }

  bool _canAskArtist(String artist) =>
      individualArtist(artist) &&
      validTaste(artist) &&
      journal.eligible(TasteNote(artist)) &&
      !_allNotes.any(
        (n) =>
            !n.tag &&
            n.scene.isEmpty &&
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

  LearningPrompt _skipped(SenseSong song) {
    final liked =
        memory.events.reversed
            .where(
              (e) =>
                  e.id == song.id &&
                  (e.reason == 'favorite' || e.reason == 'unfavorite'),
            )
            .firstOrNull
            ?.reason ==
        'favorite';
    return LearningPrompt(
      LearningTopic.skips,
      _l('跳过《${song.title}》时，哪种情况更像你？', 'Why did you skip “${song.title}”?'),
      [
        LearningChoice(_l('刚才没心情', 'Not in the mood'), LearningEffect.note),
        LearningChoice(
          _l('最近听多了', 'Overplayed lately'),
          LearningEffect.fewer,
          scope: LearningScope.week,
        ),
        LearningChoice(
          _l('一直不太喜欢', 'Never liked it'),
          LearningEffect.fewer,
          scope: LearningScope.permanent,
        ),
      ],
      songs: [song],
      scope: LearningScope.session,
      context: liked
          ? _l('这首收藏过 · 不改收藏', 'Saved track · Stays saved')
          : _l('只问这首歌', 'Just this track'),
    );
  }

  LearningPrompt _artistOrTrack(
    SenseSong song, {
    required bool saved,
    required int plays,
    required int platformDays,
  }) {
    final artist = song.artist;
    return LearningPrompt(
      saved ? LearningTopic.detail : LearningTopic.trend,
      _l(
        '除了《${song.title}》，你也喜欢 $artist 的其他歌吗？',
        'Do you also like other songs by $artist besides “${song.title}”?',
      ),
      [
        LearningChoice(_l('只喜欢这首', 'Just this song'), LearningEffect.onlyTrack),
        LearningChoice(
          _l('其他歌也喜欢', 'I like other songs too'),
          LearningEffect.artist,
        ),
      ],
      artist: artist,
      songs: [song],
      scope: LearningScope.permanent,
      context: saved
          ? _l('刚刚收藏', 'Just saved')
          : platformDays >= 2 && plays < 2
          ? _l(
              '近 7 天有 $platformDays 天点播过 $artist 的歌',
              'You chose $artist on $platformDays of the past 7 days',
            )
          : _l('近 7 天主动听了 $plays 次', 'Chosen $plays times this week'),
    );
  }

  LearningPrompt _repeat(
    SenseSong song, {
    required bool saved,
    required bool automatic,
  }) => LearningPrompt(
    LearningTopic.song,
    _l('《${song.title}》你还愿意再听吗？', 'Would you listen to “${song.title}” again?'),
    [
      LearningChoice(_l('还会再听', 'Yes, I’d replay it'), LearningEffect.track),
      LearningChoice(_l('最近先少听', 'Less often for now'), LearningEffect.fewer),
    ],
    songs: [song],
    context: saved
        ? _l('刚刚收藏', 'Just saved')
        : automatic
        ? _l('刚才自动播放', 'Played automatically')
        : _l('最近听过', 'Recently played'),
  );

  LearningPrompt _compare(SenseSong song, SenseSong other) => LearningPrompt(
    LearningTopic.compare,
    _l('刚听过的这两首，你更喜欢哪首？', 'Which of these two did you prefer?'),
    [
      LearningChoice(song.title, LearningEffect.first),
      LearningChoice(other.title, LearningEffect.second),
      LearningChoice(_l('都喜欢', 'Both'), LearningEffect.both),
      LearningChoice(_l('都不喜欢', 'Neither'), LearningEffect.neither),
    ],
    songs: [song, other],
    context: _l('只调整这两首 · 7 天', 'Only these tracks · 7 days'),
  );

  Map<String, LearningPrompt> _questionsFor(
    SenseSong song,
    String reason, {
    required bool manual,
  }) {
    if (reason == 'skip') return {'skip': _skipped(song)};
    final saved = reason == 'favorite';
    final week = listeningWeekStart(DateTime.now());
    final recent = memory.events.reversed
        .takeWhile((e) => !e.time.isBefore(week))
        .where((e) => e.isPlay);
    final plays = recent.where((e) => e.id == song.id && e.direct).length;
    final automatic =
        recent.where((e) => e.id == song.id).firstOrNull?.automatic == true;
    final canAskArtist =
        _canAskArtist(song.artist) && !_isolatedSongs.contains(song.id);
    final choices = <String, LearningPrompt>{};
    final artistDays =
        canAskArtist && plays > 0 && !automatic && song.id.startsWith('cloud:')
        ? memory.week.platformDays[song.artist.trim()] ?? 0
        : 0;
    if (canAskArtist && (saved || plays >= 2 || artistDays >= 2)) {
      choices['artist'] = _artistOrTrack(
        song,
        saved: saved,
        plays: plays,
        platformDays: artistDays,
      );
    }
    // A comparison is useful only if both works were actually heard close
    // together. Never compare an unplayed favorite or reveal a second song
    // to the AI interaction service.
    if (!aiInteractions && !saved && plays > 0 && !automatic) {
      final first = recent.where((e) => e.id == song.id).firstOrNull;
      final votes = _songVotes;
      if (first != null && !votes.containsKey(song.id)) {
        for (final (event, other) in _heardSongs().take(8)) {
          if (!event.isPlay ||
              !event.direct ||
              event.id == song.id ||
              first.session != event.session ||
              senseWork(other.title) == senseWork(song.title) ||
              votes.containsKey(other.id) ||
              (!manual && interactions.recentlyAsked(other))) {
            continue;
          }
          choices['compare'] = _compare(song, other);
          break;
        }
      }
    }
    final known = {
      for (final n in _allNotes)
        if (n.tag) n.value,
    };
    if (!_isolatedSongs.contains(song.id)) {
      for (final tag in song.tags.where(
        (t) => [
          'genre',
          'mood',
          'language',
        ].any((key) => senseLabelGroups[key]?.contains(t) ?? false),
      )) {
        if (known.contains(tag) ||
            !journal.eligible(TasteNote(tag, tag: true)) ||
            book.rules.any((r) => r.excludedTags.contains(tag))) {
          continue;
        }
        choices['tag'] = LearningPrompt(
          LearningTopic.followUp,
          _l(
            '《${song.title}》有个「$tag」标签。你平时也喜欢这类歌吗？',
            '“${song.title}” is tagged “$tag”. Do you usually like that too?',
          ),
          [
            LearningChoice(
              _l('平时也喜欢', 'Usually, yes'),
              LearningEffect.tag,
              tag: tag,
              scope: LearningScope.permanent,
            ),
            LearningChoice(
              _l('只是最近喜欢', 'Only lately'),
              LearningEffect.tag,
              tag: tag,
            ),
            LearningChoice(
              _l('只喜欢这首', 'Just this track'),
              LearningEffect.onlyTrack,
              scope: LearningScope.permanent,
            ),
          ],
          songs: [song],
          context: _l('核对曲库标签', 'Check a library tag'),
        );
        break;
      }
    }
    choices['replay'] = _repeat(song, saved: saved, automatic: automatic);
    return choices;
  }

  bool _ask(SenseSong song, {required String reason, bool manual = false}) {
    final choices = _questionsFor(song, reason, manual: manual);
    final local = choices.values.first;
    if (!interactions.recordPrompt(local, manual: manual)) return false;
    _deferred = _snoozed = false;
    if (aiInteractions && budget.enabled && !busy && _profileDialogs == 0) {
      _pendingQuestion = null;
      unawaited(_generateInteraction(song, reason, choices));
    } else {
      _pendingQuestion = local;
      _emit();
    }
    return true;
  }
}

extension _QuestionValidation on SenseController {
  String _simpleQuestion(dynamic raw, {SenseSong? song}) {
    if (raw is! String) throw const FormatException();
    final value = raw.trim();
    final stem = song == null ? value : value.replaceAll(song.title, '');
    if (!validTaste(value) || !simpleQuestionText(stem, english: english)) {
      throw const FormatException();
    }
    if (song == null || value.contains(song.title)) return value;
    if (!RegExp(
      r'这首|这支|this (song|track)',
      caseSensitive: false,
    ).hasMatch(value)) {
      throw const FormatException();
    }
    return '《${song.title}》 · $value';
  }

  LearningPrompt _freeQuestion(
    String text,
    dynamic raw, {
    SenseSong? song,
    String parent = '',
    required LearningScope scope,
  }) {
    if (raw is! List || raw.length < 2 || raw.length > 3) {
      throw const FormatException();
    }
    final seen = <String>{};
    final choices = <LearningChoice>[];
    for (final item in raw) {
      final value = item is Map ? item['text'] : item;
      if (value is! String ||
          !validTaste(value) ||
          !simpleChoiceText(value, english: english) ||
          !seen.add(questionKey(value))) {
        throw const FormatException();
      }
      final label = value.trim();
      if (RegExp(
        r'^(不确定|说不准|没印象|都不是|不好说|不清楚|not sure|neither)$',
        caseSensitive: false,
      ).hasMatch(label)) {
        choices.add(LearningChoice(label, LearningEffect.pass));
        continue;
      }
      // A bare tag counts only when the visible question asks for a
      // positive preference. Never infer a vote from a hidden model field.
      final positive =
          RegExp(
            r'喜欢|偏爱|偏好|prefer|like',
            caseSensitive: false,
          ).hasMatch(text) &&
          !RegExp(
            r'不喜欢|少听|不爱|不太|不想|dislike|don.t like',
            caseSensitive: false,
          ).hasMatch(text);
      final preference = sensePreference(label, requireVerb: !positive);
      var tag = preference?.value ?? '';
      final less = preference?.less ?? false;
      // A legacy provider may phrase the visible choice as “喜欢爵士小号”.
      // Only a single explicit genre and a simple instrument qualifier
      // qualify. The card displays the actual tag and duration before tap.
      if (tag.isEmpty && positive && item is Map && item['tag'] is String) {
        final genre = item['tag'] as String;
        if (senseLabelGroups['genre']!.contains(genre) &&
            senseTags.where(label.contains).length == 1 &&
            label.startsWith('喜欢$genre') &&
            const {
              '小号',
              '萨克斯',
              '贝斯',
              '鼓点',
              '长笛',
              '小提琴',
              '大提琴',
            }.contains(label.substring('喜欢$genre'.length))) {
          tag = genre;
        }
      }
      if (tag.isNotEmpty &&
          (_allNotes.any((n) => n.locked && n.tag && n.value == tag) ||
              !journal.eligible(TasteNote(tag, tag: true)))) {
        tag = '';
      }
      choices.add(
        LearningChoice(
          label,
          tag.isEmpty ? LearningEffect.note : LearningEffect.tag,
          tag: tag,
          less: tag.isNotEmpty && less,
        ),
      );
    }
    // Keep the latest answer in view when a long conversation is shortened.
    final previous = parent.runes.toList();
    return LearningPrompt(
      LearningTopic.followUp,
      text,
      choices,
      songs: [?song],
      generated: true,
      parent: previous.length <= 180
          ? parent
          : '…${String.fromCharCodes(previous.skip(previous.length - 179))}',
      context: _l('接着上次的回答', 'From your reply'),
      scope: scope,
    );
  }
}
