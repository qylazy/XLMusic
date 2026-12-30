part of 'controller.dart';

// A model can suggest a pair of musical directions. It cannot introduce a
// label the ranker does not understand, or label a song on the user's behalf.
// First field is what a listener sees, second is its English equivalent.
const _directions = <String, (String, String)>{
  '旋律抓耳': ('一听就记住的旋律', 'A memorable melody'),
  '副歌爆发': ('唱到副歌时很有冲劲', 'A powerful chorus'),
  '层层递进': ('情绪慢慢推上去', 'A gradual build'),
  '清亮': ('清亮的嗓音', 'A clear, bright voice'),
  '沙哑': ('带一点沙哑的嗓音', 'A raspy voice'),
  '低沉': ('低沉的嗓音', 'A deep voice'),
  '细腻': ('细腻的唱法', 'Delicate singing'),
  '吉他': ('突出的吉他声', 'Prominent guitar'),
  '弦乐': ('弦乐的氛围', 'Strings'),
  '不插电': ('简单的不插电演奏', 'Unplugged performances'),
  '遗憾': ('唱遗憾的歌', 'Songs about regrets'),
  '错过': ('唱错过的歌', 'Songs about missed chances'),
  '暗恋': ('写暗恋的歌', 'Songs about secret crushes'),
  '释怀': ('唱放下的歌', 'Songs about letting go'),
  '重逢': ('写重逢的歌', 'Songs about reunions'),
  '轻快': ('轻松欢快', 'Upbeat music'),
  '平静': ('安静放松', 'Calm music'),
  '治愈': ('温暖治愈', 'Comforting music'),
  '伤感': ('有点伤感', 'Melancholy music'),
  '浪漫': ('浪漫的氛围', 'Romantic music'),
  '热血': ('听着有冲劲', 'Energetic music'),
  '怀旧': ('有点怀旧', 'Nostalgic music'),
};

const _englishTerms = {
  '国语': 'Mandarin',
  '粤语': 'Cantonese',
  '英语': 'English',
  '日语': 'Japanese',
  '韩语': 'Korean',
  '法语': 'French',
  '西班牙语': 'Spanish',
  '流行': 'Pop',
  '摇滚': 'Rock',
  '爵士': 'Jazz',
  '古典': 'Classical',
  '电子': 'Electronic',
  '嘻哈': 'Hip-hop',
  '节奏蓝调': 'R&B',
  '民谣': 'Folk',
  '乡村': 'Country',
  '金属': 'Metal',
  '原声': 'Acoustic',
  '钢琴': 'Piano',
  '纯音乐': 'Instrumental',
  '清晨': 'early morning',
  '上午': 'morning',
  '下午': 'afternoon',
  '晚间': 'evening',
  '深夜': 'late night',
  '专注': 'focus',
  '运动': 'workout',
  '睡眠': 'sleep',
  '通勤': 'commute',
  '驾驶': 'driving',
  '派对': 'party',
  '冥想': 'meditation',
  '阅读': 'reading',
};

String learningLabel(String key, {required bool english}) {
  if (!english) return key;
  return _englishTerms[key] ??
      _directions[key]?.$2 ??
      (key.endsWith('年代') ? key.replaceAll('年代', 's') : key);
}

final _directionSchema =
    '''
只输出 {"focus":"contrast","tags":["特点一","特点二"]}。两个特点必须原样取自以下清单：${_directions.keys.join('、')}。
无法识别、没有证据、两项近义或没有必要追问时，输出 {"skip":true}。不输出问题、偏好、分数或其他字段。''';

// Both the on-device picker and the model must offer choices a listener
// can actually tell apart. These are not competing explanations.
bool _distinctDirections(String first, String second) =>
    first != second &&
    !const [
      {'错过', '遗憾'},
      {'治愈', '平静'},
      {'热血', '副歌爆发'},
    ].any((pair) => pair.contains(first) && pair.contains(second));

List<String> _readDirections(Map data) {
  final values = data['tags'];
  if (data.length != 2 ||
      data['focus'] != 'contrast' ||
      values is! List ||
      values.length != 2 ||
      values.any((t) => t is! String)) {
    throw const FormatException();
  }
  return values.cast<String>();
}

extension _LearningDirections on SenseController {
  bool _canAskTag(String tag) =>
      senseTags.contains(tag) &&
      journal.eligible(TasteNote(tag, tag: true)) &&
      !_allNotes.any(
        (n) =>
            n.tag &&
            n.value == tag &&
            (n.locked || journal.fromPortrait(n) || n.until != null),
      ) &&
      !book.rules.any((r) => r.excludedTags.contains(tag));

  String _directionLabel(String tag) {
    final title = _directions[tag];
    if (title == null) return learningLabel(tag, english: english);
    return _l(title.$1, title.$2);
  }

  // Never claim that the song has these properties. The user decides whether
  // either possibility should count beyond this one recording.
  LearningPrompt _contrast(
    List<String> tags, {
    required SenseSong? song,
    String parent = '',
    LearningScope scope = LearningScope.permanent,
    bool generated = true,
    String context = '',
  }) {
    if (tags.length != 2 ||
        !_distinctDirections(tags.first, tags.last) ||
        tags.any(
          (t) => !_canAskTag(t) || generated && !_directions.containsKey(t),
        )) {
      throw const FormatException();
    }
    final title = song?.title;
    final text = title == null
        ? _l('选歌时，哪一点更对你的胃口？', 'Which quality matters more when picking music?')
        : _l(
            '听《$title》时，哪一点让你想找更多类似的歌？',
            'What would you look for in other songs like “$title”?',
          );
    return LearningPrompt(
      LearningTopic.contrast,
      text,
      [
        for (final tag in tags)
          LearningChoice(_directionLabel(tag), LearningEffect.tag, tag: tag),
        if (song != null)
          LearningChoice(
            _l('只喜欢这首', 'Just this song'),
            LearningEffect.onlyTrack,
          ),
      ],
      songs: [?song],
      parent: _parentExcerpt(parent),
      generated: generated,
      scope: scope,
      context: context.isNotEmpty ? context : _l('接着上次的回答', 'From your reply'),
    );
  }

  String _parentExcerpt(String parent) {
    final previous = parent.runes.toList();
    return previous.length <= 180
        ? parent
        : '…${String.fromCharCodes(previous.skip(previous.length - 179))}';
  }
}
