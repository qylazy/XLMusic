import { packageClassifier } from '../typescript/index.ts'

console.log(packageClassifier({
  id: 'org.xlmusic.classifier',
  name: '本地歌曲 AI 分类',
  version: '1.0.0',
  entry: { id: 'classify', label: 'AI 分类', icon: 'sparkles', position: 2 },
}, request => {
  // Keep the category list and offline hints together. Neither a performer's
  // name nor the alphabet of a song title tells us its style or vocal language.
  const instrumental = /纯音乐|纯器乐|无人声|伴奏版|\binstrumental(?:s)?\b/i
  const modes = [
    {
      id: 'genre', title: '曲风',
      rules: {
        '流行': /流行(?:乐|曲|音乐)?|\bpop\b/i,
        '摇滚': /摇滚|\brock\b/i,
        '爵士': /爵士|\bjazz\b/i,
        '古典': /古典|\bclassical\b/i,
        '电子': /电子(?:乐|音乐|版|舞曲)|电音|(?:^|[\s(（【\[])电子(?=$|[\s)）】\]])|\b(?:electronic|electronica|edm|techno)\b/i,
        '嘻哈': /嘻哈|说唱|\b(?:hip[- ]?hop|rap)\b/i,
        '节奏蓝调': /节奏蓝调|\br(?:&| and |n)b\b/i,
        '民谣': /民谣|\bfolk\b/i,
        '乡村': /乡村音乐|乡村乐|\bcountry (?:music|hits|songs)\b/i,
        '金属': /重金属|金属乐|\b(?:heavy|death|black|power) metal\b/i,
        '原声': /不插电|原声吉他|\b(?:acoustic|unplugged)\b/i,
        '钢琴': /钢琴|\bpiano\b/i,
        '纯音乐': instrumental,
      },
    },
    {
      id: 'mood', title: '情绪',
      rules: {
        '轻快': /轻快|欢快|愉悦|\b(?:upbeat|cheerful|happy)\b/i,
        '平静': /平静|舒缓|放松|\b(?:calm|relaxing|peaceful|chill)\b/i,
        '治愈': /治愈|疗愈|\b(?:healing|soothing)\b/i,
        '伤感': /伤感|悲伤|忧郁|\b(?:sad|melancholy|melancholic)\b/i,
        '浪漫': /浪漫|\bromantic\b/i,
        '热血': /热血|激昂|\b(?:energetic|powerful)\b/i,
        '怀旧': /怀旧|\b(?:nostalgia|nostalgic)\b/i,
      },
    },
    {
      id: 'scene', title: '场景',
      rules: {
        '运动': /跑步|运动|健身|\b(?:running|workout|fitness|gym)\b/i,
        '专注': /专注|学习|自习|\b(?:focus|study|deep work)\b/i,
        '睡眠': /助眠|睡眠|摇篮曲|\b(?:sleep|sleeping|lullaby)\b/i,
        '通勤': /通勤|\b(?:commute|commuting)\b/i,
        '驾驶': /车载|驾驶|自驾|\b(?:driving|road trip)\b/i,
        '派对': /派对|舞会|\bparty\b/i,
        '冥想': /冥想|\bmeditation\b/i,
        '阅读': /阅读|读书|\breading\b/i,
      },
    },
    {
      id: 'language', title: '语种',
      rules: {
        '国语': /国语|普通话|中文版|\b(?:mandarin|guoyu|putonghua)\b|\bchinese (?:ver|version|edition|songs)\b/i,
        '粤语': /粤语|广东话|\b(?:cantonese|yueyu)\b/i,
        '英语': /英语|英文版|\benglish (?:ver|version|edition|songs)\b|^\s*english\s*$|[\[(]english[\])]/i,
        '日语': /日语|日文版|\bjapanese (?:ver|version|edition|songs)\b|^\s*japanese\s*$|[\[(]japanese[\])]/i,
        '韩语': /韩语|韩文版|\bkorean (?:ver|version|edition|songs)\b|^\s*korean\s*$|[\[(]korean[\])]/i,
        '法语': /法语|法文版|\bfrench (?:ver|version|edition|songs)\b/i,
        '西班牙语': /西班牙语|\bspanish (?:ver|version|edition|songs)\b/i,
        '纯音乐': instrumental,
      },
    },
  ]

  if (request.operation === 'describe') {
    return { modes: modes.map(({ id, title, rules }) => ({ id, title, labels: Object.keys(rules) })) }
  }

  const mode = modes.find(item => item.id === request.mode)
  if (!mode) throw new Error('Unknown classification mode')
  const rules = Object.entries(mode.rules)
  const labels = request.tracks.map(({ title, album }, index) => {
    const prediction = request.predictions?.[index]
    if (prediction != null) return prediction

    // A missing suggestion may be filled locally. Keep ambiguous cases open
    // for review, including crossovers and recordings without explicit hints.
    const fields = [title, album].map(text => text.replace(/_/g, ' '))
    const matches = rules.filter(([, pattern]) => fields.some(text => pattern.test(text)))
    return matches.length === 1 ? matches[0][0] : null
  })
  return { labels }
}))
