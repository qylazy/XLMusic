import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { generateKeyPairSync } from 'node:crypto'
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { test } from 'node:test'
import { fileURLToPath } from 'node:url'
import { signSource } from '../examples/sign-source.mjs'
import { checkPlugin } from './check-plugin.mjs'
import { packagePlatform, packageWorkspace } from './index.ts'

const examples = fileURLToPath(new URL('../examples/', import.meta.url))
const strings = join(examples, 'strings.xlplugin')
const studio = join(examples, 'studio.xlplugin')
const build = name => execFileSync(process.execPath, [join(examples, name + '.mts')], { encoding: 'utf8' })
const page = (operation, extra) => ({ action: 'catalog', operation, offset: 0, limit: 20, ...extra })
const resolve = { action: 'resolve', title: 'BWV 1007', artist: 'Chris', quality: 'standard' }

function tempPackage(t, content) {
  const dir = mkdtempSync(join(tmpdir(), 'xlmusic-sdk-'))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  const file = join(dir, 'test.xlplugin')
  writeFileSync(file, content)
  return file
}

test('rebuilds the v1 and v2 packages and preserves v1 signatures', () => {
  for (const name of ['bach', 'strings']) {
    assert.equal(build(name), readFileSync(join(examples, name + '.xlplugin'), 'utf8'))
  }
  const signed = join(examples, 'bach-signed.xlplugin')
  assert.ok(checkPlugin(signed).publisherKey)
  assert.match(checkPlugin(signed, resolve), /Played_by_Chris\.ogg$/)
})

test('a data-only workspace round-trips and never handles audio or catalog calls', () => {
  const pkg = JSON.parse(readFileSync(studio, 'utf8'))
  assert.deepEqual(JSON.parse(packageWorkspace(pkg.manifest)), pkg)
  assert.deepEqual(checkPlugin(studio).contributes, pkg.manifest.contributes)
  assert.throws(() => checkPlugin(studio, page('daily')))
  assert.throws(() => checkPlugin(studio, resolve))
})

test('discovers the same recording through every enabled route and resolves its scoped ID', () => {
  assert.equal(checkPlugin(strings).platform.badge, 'ST')
  const track = checkPlugin(strings, page('favorites')).items[0]
  assert.equal(track.id, 'bwv1007-prelude-chris')
  for (const section of ['playlists', 'recommendations']) {
    const playlistId = checkPlugin(strings, page(section)).items[0].id
    assert.deepEqual(checkPlugin(strings, page('tracks', { section, playlistId })).items, [track])
  }
  const artist = checkPlugin(strings, page('artists', { query: 'chris' })).items[0]
  assert.equal(artist.name, track.subtitle)
  for (const request of [
    page('daily'),
    page('search', { query: artist.name }),
    page('search', { query: '巴赫 BWV' }),
    page('action', { actionId: 'performer', trackId: track.id }),
  ]) {
    assert.deepEqual(checkPlugin(strings, request).items, [track])
    assert.deepEqual(checkPlugin(strings, { ...request, offset: 1 }).items, [])
  }
  assert.deepEqual(checkPlugin(strings, page('search', { query: 'unrelated' })).items, [])
  const playback = { ...resolve, title: track.name, trackId: track.id }
  assert.equal(checkPlugin(strings, playback), checkPlugin(join(examples, 'bach.xlplugin'), resolve))
  assert.throws(() => checkPlugin(strings, { ...playback, trackId: 'wrong' }))
  assert.throws(() => checkPlugin(strings, page('action', { actionId: 'unknown', trackId: track.id })))
  assert.throws(() => checkPlugin(strings, page('daily', { response: '{}' })))
})

test('a signed platform can publish a shortcut to its own playlist page', t => {
  const payload = packagePlatform({
    id: 'org.xlmusic.combo',
    name: '平台快捷入口',
    version: '1.0.0',
    permissions: ['library.playlists', 'ui.extend'],
    hosts: [],
    platform: { badge: 'CB', color: '#5166BD' },
    contributes: [{
      slot: 'navigation', op: 'add', id: 'mine', label: '示例歌单',
      icon: 'playlist', command: 'open.platformPlaylists',
    }],
  }, () => ({ items: [] }))
  const { privateKey } = generateKeyPairSync('ed25519')
  const signed = signSource(payload, privateKey)
  const file = tempPackage(t, signed)
  const info = checkPlugin(file)
  assert.equal(info.publisherKey, JSON.parse(signed).signature.publicKey)
  assert.equal(info.contributes[0].command, 'open.platformPlaylists')
  assert.deepEqual(checkPlugin(file, page('playlists')).items, [])
  writeFileSync(file, signed.replace('平台快捷入口', '其他名称'))
  assert.throws(() => checkPlugin(file))
})

test('the JSON adapter encodes search terms and maps a mock continuation without networking', t => {
  const file = tempPackage(t, build('catalog'))
  const request = page('search', { query: 'Bach & Chris', offset: 5, limit: 1 })
  assert.deepEqual(checkPlugin(file, request), {
    url: 'https://music.example.org/tracks?q=Bach%20%26%20Chris&offset=5&limit=1',
  })
  const songs = [{ key: '1', title: 'BWV 1007', artist: 'Chris' }]
  const response = JSON.stringify({ songs, hasMore: true })
  assert.deepEqual(checkPlugin(file, { ...request, response }), {
    items: [{ id: '1', name: 'BWV 1007', subtitle: 'Chris' }], nextOffset: 6,
  })
  assert.throws(() => checkPlugin(file, { ...request, response: '{}' }))
  assert.throws(() => checkPlugin(file, { ...request, package: '{}' }))
  assert.throws(() => checkPlugin(file, resolve))
})
