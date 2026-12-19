import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { generateKeyPairSync } from 'node:crypto'
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import test from 'node:test'
import { fileURLToPath } from 'node:url'
import { signSource } from '../examples/sign-source.mjs'
import { checkPlugin } from './check-plugin.mjs'
import { packageClassifier } from './index.ts'

const examples = fileURLToPath(new URL('../examples/', import.meta.url))
const file = join(examples, 'classifier.xlplugin')
const packed = readFileSync(file, 'utf8')
const info = {
  id: 'org.example.editions',
  name: '按版本分类',
  version: '1.0.0',
  entry: { id: 'editions', label: '版本分类', icon: 'album' },
}
const describe = { action: 'describe' }
const track = (title = '', artist = '', album = '') => ({ title, artist, album })
const request = (tracks, predictions, mode = 'genre') => ({ action: 'classify', mode, tracks, predictions })
const classify = (mode, tracks, predictions) => checkPlugin(file, request(tracks, predictions, mode)).labels
const blank = track('无标签', 'B')
const jazz = track('夜曲', 'A', 'Jazz Session')

test('rebuilds the classifier and pins only the four required permissions and single entry', () => {
  assert.equal(execFileSync(process.execPath, [join(examples, 'classifier.mts')], { encoding: 'utf8' }), packed)
  const { manifest } = JSON.parse(packed)
  assert.deepEqual(manifest, {
    apiVersion: 2, id: 'org.xlmusic.classifier', name: '本地歌曲 AI 分类', version: '1.0.0', hosts: [],
    permissions: ['ui.extend', 'library.metadata', 'ai.classify', 'playlists.create'],
    contributes: [{
      slot: 'navigation', op: 'add', id: 'classify', label: 'AI 分类',
      icon: 'sparkles', command: 'open.classifier', position: 2,
    }],
  })
})

test('worker discovers four classification modes without platform or playback access', () => {
  const inspected = checkPlugin(file)
  assert.equal(inspected.platform, undefined)
  assert.equal(inspected.contributes[0].command, 'open.classifier')
  const { modes } = checkPlugin(file, describe)
  assert.deepEqual(modes.map(({ id, title }) => [id, title]), [
    ['genre', '曲风'], ['mood', '情绪'], ['scene', '场景'], ['language', '语种'],
  ])
  for (const label of ['爵士', '摇滚', '流行', '古典', '电子']) assert.ok(modes[0].labels.includes(label))
  for (const { labels } of modes) {
    assert.equal(new Set(labels).size, labels.length)
    assert.ok(labels.length >= 2 && labels.length <= 16)
    assert.ok(!labels.includes('未分类') && !labels.includes('待确认'))
  }
  assert.throws(() => checkPlugin(file, { action: 'catalog', operation: 'daily', offset: 0, limit: 1 }))
  assert.throws(() => checkPlugin(file, { action: 'resolve', title: 'A', artist: 'B', quality: 'standard' }))
  assert.throws(() => checkPlugin(join(examples, 'studio.xlplugin'), describe))
  assert.throws(() => checkPlugin(join(examples, 'strings.xlplugin'), request([blank])))
})

test('offline genre hints respect explicit markers and abstain on missing or conflicting metadata', () => {
  const tracks = [
    jazz, blank, track('夜曲 [Live]', 'Jazz'), track('夜曲', 'A', 'Jazz Rock'), track('Rockstar'),
    ...['钢琴版', 'Instrumental', 'Acoustic', '摇滚', '电子', 'EDM', 'Classical', 'K-Pop', '纯音乐'].map(t => track(t)),
  ]
  assert.deepEqual(classify('genre', tracks), [
    '爵士', null, null, null, null, '钢琴', '纯音乐', '原声', '摇滚', '电子', '电子', '古典', '流行', '纯音乐',
  ])
})

test('mood, scene and language use their own metadata hints without guessing from script or artist', () => {
  assert.deepEqual(classify('mood', [track('舒缓'), track('Upbeat'), track('Jazz Session')]), ['平静', '轻快', null])
  assert.deepEqual(classify('scene', [track('助眠'), track('Deep_Work'), track('', '', 'Workout')]), ['睡眠', '专注', '运动'])
  assert.deepEqual(classify('language', [
    track('夜曲'), track('海辺'), track('English Rose', 'Korean'), track('A (English Version)'),
    track('B [粤语版]'), track('C', '', 'Mandarin'), track('D (Instrumental)'),
  ]), [null, null, null, '英语', '粤语', '国语', '纯音乐'])
})

test('a 24-item batch preserves order, prefers approved model labels and fills nulls locally', () => {
  const tracks = Array.from({ length: 24 }, (_, i) => i % 2 ? blank : jazz)
  const predictions = tracks.map((_, i) => i % 3 ? null : '电子')
  const expected = tracks.map((_, i) => i % 3 === 0 ? '电子' : i % 2 ? null : '爵士')
  assert.deepEqual(classify('genre', tracks, predictions), expected)
  assert.deepEqual(classify('genre', [jazz, blank]), ['爵士', null])
  assert.deepEqual(classify('genre', [track('汉'.repeat(85) + 'a')]), [null])
})

test('worker rejects invalid metadata, private fields, invalid modes and unsanitized predictions', () => {
  const batch = request([blank])
  for (const invalid of [
    request([]), request(Array(25).fill(blank)), request([track('汉'.repeat(86))]),
    request([track('a\nb')]), request([track('', 'b\u202e')]), request([{ title: 'x', artist: 'A' }]),
    request([{ ...blank, path: 'never-send.mp3' }]), { ...batch, prompt: 'free text' },
    { ...batch, mode: 'undeclared' }, request([blank], []), request([blank], [null, null]),
    request([blank], ['待确认']), request([blank], ['未分类']), request([blank], ['通勤']),
    request([blank], [' 爵士']), request([blank], [{ label: '爵士' }]), { ...batch, package: '{}' },
  ]) assert.throws(() => checkPlugin(file, invalid), JSON.stringify(invalid))
})

test('signed third-party modes work and out-of-vocabulary or misaligned return values are rejected', t => {
  const dir = mkdtempSync(join(tmpdir(), 'xlmusic-classifier-'))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  const fixture = join(dir, 'sample.xlplugin')
  const { privateKey } = generateKeyPairSync('ed25519')
  const sample = packageClassifier(info, request => {
    if (request.operation === 'describe') return { modes: [{ id: 'edition', title: '版本', labels: ['现场', '原声'] }] }
    return { labels: request.tracks.map(item => item.title.includes('[Live]') ? '现场' : null) }
  })
  writeFileSync(fixture, signSource(sample, privateKey))
  assert.ok(checkPlugin(fixture).publisherKey)
  const modes = checkPlugin(fixture, describe)
  const classifyEdition = request([track('[Live]'), blank], undefined, 'edition')
  assert.deepEqual(checkPlugin(fixture, classifyEdition), { labels: ['现场', null] })
  for (const result of [{ labels: ['任意', null] }, { labels: [null] }, { labels: [null, null], extra: true }]) {
    const pkg = JSON.parse(sample)
    pkg.code = `r => r.operation === "describe" ? ${JSON.stringify(modes)} : ${JSON.stringify(result)}`
    writeFileSync(fixture, JSON.stringify(pkg))
    assert.deepEqual(checkPlugin(fixture, describe), modes)
    assert.throws(() => checkPlugin(fixture, classifyEdition))
  }
})
