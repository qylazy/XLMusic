import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import test from 'node:test'
import { fileURLToPath } from 'node:url'
import { checkPlugin } from './check-plugin.mjs'
import { packageRecommender } from './index.ts'

const examples = fileURLToPath(new URL('../examples/', import.meta.url))
const file = fileURLToPath(new URL('../../apps/xl_music/assets/plugins/sense.xlplugin', import.meta.url))
const candidate = (artist, score = 100) => ({ artist, score, familiar: true, recent: false })
const rank = (...candidates) => ({ action: 'rank', candidates })

test('the SDK rebuilds the bundled XL Sense package without extra grants', () => {
  const packed = execFileSync(process.execPath, [join(examples, 'sense.mts')], { encoding: 'utf8' })
  assert.equal(packed, JSON.parse(readFileSync(file, 'utf8')).payload)
  assert.deepEqual(JSON.parse(packed).manifest, {
    apiVersion: 2, id: 'org.xlmusic.sense', name: 'XL Sense', version: '1.0.0', hosts: [],
    permissions: ['ui.extend', 'recommend.rank'],
    contributes: [{
      slot: 'navigation', op: 'add', id: 'sense', label: 'XL Sense',
      icon: 'radio', position: 1, command: 'open.sense',
    }],
  })
  assert.equal(checkPlugin(file).contributes[0].command, 'open.sense')
})

test('the bundled worker preserves the strongest match and diversifies similar scores', () => {
  const tracks = [candidate(0, 500), candidate(0), candidate(1), candidate(2)]
  assert.deepEqual(checkPlugin(file, rank(...tracks)), { order: [0, 2, 3, 1] })
  const batch = Array.from({ length: 128 }, (_, i) => candidate(i % 10, -i * 10))
  const { order } = checkPlugin(file, rank(...batch))
  assert.deepEqual(order.sort((a, b) => a - b), batch.map((_, i) => i))
})

test('only anonymous, bounded candidates may enter a rank-only worker', () => {
  const item = candidate(1)
  for (const request of [
    rank(), rank(...Array(129).fill(item)), rank([100, 1, true, false]), rank({ ...item, score: 2.5 }),
    rank({ ...item, artist: -1 }), rank({ ...item, artist: 65536 }),
    rank({ ...item, title: 'private' }), rank({ ...item, path: 'private.mp3' }),
    { ...rank(item), history: [] }, { ...rank(item), package: '{}' },
    { action: 'describe' }, { action: 'catalog', operation: 'daily', offset: 0, limit: 1 },
    { action: 'resolve', title: 'A', artist: 'B', quality: 'standard' },
  ]) assert.throws(() => checkPlugin(file, request), JSON.stringify(request))
  for (const name of ['classifier', 'studio', 'strings', 'bach']) {
    assert.throws(() => checkPlugin(join(examples, name + '.xlplugin'), rank(item)))
  }
})

test('a third-party ranker returns only a complete permutation of this batch', t => {
  const dir = mkdtempSync(join(tmpdir(), 'xlmusic-ranker-'))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  const path = join(dir, 'sample.xlplugin')
  const packed = packageRecommender({
    id: 'org.example.reverse', name: 'Reverse', version: '0.1.0',
    entry: { id: 'reverse', label: 'Reverse', icon: 'radio' },
  }, ({ operation, candidates }) => {
    if (operation !== 'rank') throw new Error()
    return { order: candidates.map((_, i) => i).reverse() }
  })
  writeFileSync(path, packed)
  const request = rank(candidate(0), candidate(1))
  assert.deepEqual(checkPlugin(path, request), { order: [1, 0] })
  for (const result of [
    { order: [0, 0] }, { order: [1] }, { order: [0, 1, 2] }, { order: [0, 2] },
    { order: [-1, 0] }, { order: [0, '1'] }, { order: [0, 1], play: true },
    { tracks: ['new-song'] }, [0, 1], null,
  ]) {
    const code = '() => (' + JSON.stringify(result) + ')'
    writeFileSync(path, JSON.stringify({ ...JSON.parse(packed), code }))
    assert.throws(() => checkPlugin(path, request), JSON.stringify(result))
  }
})
