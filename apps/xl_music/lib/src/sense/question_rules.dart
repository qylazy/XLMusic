// Short, answerable prompts for both the player and the portrait dialogue.
bool asksForPlayback(String value) => RegExp(
  r'下一(首|支|曲|个)|下首|接下来|播放队列|加入队列|排到|再放|再播|再来|再听一首|换一?(首|个|位|种|批)|切歌|点歌|想听|来[首点]|给你放|帮你放|继续(播|听)|听个|没听过的歌手|'
  r'\b(next|queue|play another|play more|switch to|put on|listen to next|keep playing|what (?:shall|should) we play)\b',
  caseSensitive: false,
).hasMatch(value.replaceAll(RegExp(r'[\u200B-\u200D\uFEFF]'), ''));

final _heavy = RegExp(
  r'编曲|和声|调式|拍号|音色|混音|和弦|频谱|律动|副歌爆发|层层递进|最(打动|吸引|难忘)|记得(哪|什么)|描述|分析|分别|BPM|timbre|chord|arrangement|describe|explain',
  caseSensitive: false,
);

final _demanding = RegExp(
  r'为什么|如何|哪一段|哪一句|哪一秒|记得|具体说|谈谈|举例|最让|最能|你觉得什么|请解释|还有呢|why\b|how would|recall|what else|which (?:part|line|verse)',
  caseSensitive: false,
);
final _formatting = RegExp(r'[\s，。！？,.!?、：:;；“”‘’《》\u200B-\u200D\uFEFF]+');

String questionKey(String value) =>
    value.trim().toLowerCase().replaceAll(_formatting, '');

bool simpleQuestionText(String stem, {required bool english}) =>
    stem.runes.length <= (english ? 76 : 36) &&
    questionKey(stem).length >= 4 &&
    !_heavy.hasMatch(stem) &&
    !_demanding.hasMatch(stem) &&
    !asksForPlayback(stem) &&
    RegExp(r'[?？]').allMatches(stem).length <= 1;

bool simpleChoiceText(String value, {required bool english}) =>
    value.runes.length <= (english ? 36 : 14) &&
    questionKey(value).isNotEmpty &&
    !_heavy.hasMatch(value) &&
    !asksForPlayback(value) &&
    !value.contains(RegExp(r'[？?]'));
