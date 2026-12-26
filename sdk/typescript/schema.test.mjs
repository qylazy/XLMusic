// Optional editor parity check. The SDK, CLI and player do not depend on Ajv.
import assert from 'node:assert/strict'
import { execFileSync } from 'node:child_process'
import { generateKeyPairSync } from 'node:crypto'
import { mkdtempSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs'
import { createRequire } from 'node:module'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import test from 'node:test'
import { fileURLToPath } from 'node:url'
import { signSource } from '../examples/sign-source.mjs'
import { checkPlugin } from './check-plugin.mjs'
import { packagePlatform } from './index.ts'

const schema = JSON.parse(readFileSync(new URL('xlplugin.schema.json', import.meta.url)))
const defs = schema.definitions
const examples = fileURLToPath(new URL('../examples/', import.meta.url))
const sample = name => JSON.parse(readFileSync(join(examples, name)))
const studio = sample('studio.xlplugin')
const classifier = sample('classifier.xlplugin')
const classifyEntry = classifier.manifest.contributes[0]
const sense = JSON.parse(JSON.parse(readFileSync(new URL('../../apps/xl_music/assets/plugins/sense.xlplugin', import.meta.url))).payload)
const rankEntry = sense.manifest.contributes[0]
const strings = sample('strings.xlplugin')
const v1 = sample('bach.xlplugin')
const signed = sample('bach-signed.xlplugin')
const add = studio.manifest.contributes[0]
const modify = { slot: 'playlistTabs', op: 'modify', id: 'local' }
const remove = { ...modify, op: 'remove' }
const png = 'iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAFklEQVR4nGMwimoiCTGMahjVMHw1AAA7Qw4QEiEMjAAAAABJRU5ErkJggg=='

function manifest(pkg, patch) {
  return { ...pkg, manifest: { ...pkg.manifest, ...patch } }
}
function ui(...contributes) {
  return manifest(studio, { contributes })
}
function platform(permissions, extra = {}) {
  return JSON.parse(packagePlatform({
    id: 'org.example.catalog', name: '曲库', version: '0.1.2-beta.4+test',
    platform: { badge: 'FM1', color: '#1122aa' }, hosts: [], permissions, ...extra,
  }, () => ({ items: [] })))
}

test('the editor schema is self-contained and every reference resolves locally', () => {
  assert.equal(schema.$schema, 'http://json-schema.org/draft-07/schema#')
  function visit(node) {
    if (!node || typeof node !== 'object') return
    if (node.$ref) {
      assert.match(node.$ref, /^#\/definitions\/\w+$/)
      assert.ok(Object.hasOwn(defs, node.$ref.split('/').at(-1)), node.$ref)
    }
    for (const child of Object.values(node)) visit(child)
  }
  visit(schema)
})

function* valid() {
  for (const file of readdirSync(examples).filter(name => name.endsWith('.xlplugin'))) {
    yield [file, sample(file)]
  }
  const guide = readFileSync(new URL('../../docs/platform-plugins.md', import.meta.url), 'utf8')
  const example = guide.match(/albums\.xlplugin[^\n]*\r?\n\r?\n```json\r?\n([\s\S]*?)\r?\n```/)
  assert.ok(example, 'expected the albums.xlplugin example in the developer guide')
  yield ['guide example', JSON.parse(example[1])]
  yield ['dynamic catalog', JSON.parse(execFileSync(process.execPath, [join(examples, 'catalog.mts')]))]
  yield ['bundled XL Sense', sense]
  yield ['reordered rank permissions and custom entry', manifest(sense, {
    permissions: ['recommend.rank', 'ui.extend'],
    contributes: [{ ...rankEntry, id: 'custom', icon: 'album', position: undefined }],
  })]
  yield ['signed v2', JSON.parse(signSource(JSON.stringify(studio), generateKeyPairSync('ed25519').privateKey))]
  yield ['optional PNG', manifest(strings, { platform: { ...strings.manifest.platform, iconPng: png } })]
  yield ['combined permissions', manifest(strings, {
    permissions: defs.platformPermission.enum,
    contributes: studio.manifest.contributes,
  })]
  yield ['reordered classifier permissions, custom entry', manifest(classifier, {
    permissions: [...defs.classifierPermission.enum].reverse(),
    contributes: [{ ...classifyEntry, id: 'sort', label: '整理', icon: 'album', position: undefined }],
  })]
  for (const perm of ['library.playlists', 'library.recommendations', 'library.daily', 'library.favorites', 'search.tracks']) {
    yield [perm, platform([perm])]
  }
  for (const [slot, ids] of [
    ['navigation', defs.navigationId.enum], ['playlistTabs', defs.playlistTabId.enum], ['trackMenu', defs.trackMenuId.enum],
  ]) {
    for (const id of ids) {
      yield ['remove ' + slot + '/' + id, ui({ slot, id, op: 'remove' })]
      yield ['modify ' + slot + '/' + id, ui({ slot, id, op: 'modify', position: 0 })]
    }
  }
  for (const icon of defs.contribution.properties.icon.enum) yield [icon, ui({ ...modify, icon })]
  for (const command of defs.trackCommand.enum) yield [command, ui({ ...add, slot: 'trackMenu', command })]
  for (const command of defs.navigationCommand.enum) {
    const entry = { ...add, command, position: 31 }
    const permission = { 'open.platformPlaylists': 'library.playlists', 'open.platformFavorites': 'library.favorites' }[command]
    yield [command, permission ? platform([permission, 'ui.extend'], { contributes: [entry] }) : ui(entry)]
  }
}

function* invalid() {
  yield ['mixed envelope', { ...signed, ...v1 }]
  yield ['unexpected schema property', { ...v1, $schema: './xlplugin.schema.json' }]
  yield ['public key length', { ...signed, signature: { ...signed.signature, publicKey: 'abcd' } }]
  yield ['signature field', { ...signed, signature: { ...signed.signature, metadata: {} } }]
  yield ['signature padding', { ...signed, signature: { ...signed.signature, value: 'A'.repeat(88) } }]
  yield ['missing code', { manifest: studio.manifest }]
  yield ['workspace JS', { ...studio, code: ' ' }]
  yield ['platform without JS', { ...strings, code: '' }]
  yield ['NUL', { ...v1, code: '() => "\0"' }]
  yield ['v1 extra permission', manifest(v1, { permissions: ['audio.resolve', 'catalog.fetch'] })]
  yield ['v1 with platform', manifest(v1, { platform: { badge: 'FM', color: '#112233' } })]
  yield ['v1 with UI', manifest(v1, { contributes: [add] })]
  for (const [key, values] of Object.entries({
    apiVersion: [0, 3, '2', null], id: ['x', 'a..b', 'com1.foo', 'x.y-', 'a.' + 'b'.repeat(64)],
    name: ['', ' 带空格', '隐藏\u202e文字', 'x'.repeat(65)], version: ['v1.0', '01.0.0', '1.0.0-01'],
    hosts: [[], ['EXAMPLE.COM'], ['example.local'], ['xn--test.org'], ['*.example.org'],
      ['127.0.0.1'], ['a.org', 'a.org'], Array.from({ length: 9 }, (_, i) => i + '.org')],
    qualities: [null, [], ['a', 'a'], ['invalid/quality'], ['a'.repeat(33)]],
    permissions: [[], ['filesystem'], ['audio.resolve', 'audio.resolve']], unknown: [true],
  })) {
    for (const value of values) yield [key + ' ' + JSON.stringify(value), manifest(v1, { [key]: value })]
  }
  yield ['offline hosts', manifest(studio, { hosts: ['example.org'] })]
  yield ['offline quality', platform(['library.daily'], { qualities: ['high'] })]
  yield ['missing platform', manifest(studio, { permissions: ['ui.extend', 'library.daily'] })]
  yield ['no read permission', platform(['artwork.fetch'], { hosts: ['a.org'] })]
  yield ['missing track search', platform(['library.daily', 'search.artists'])]
  for (const key of ['artwork.fetch', 'catalog.fetch', 'audio.resolve', 'ui.extend', 'track.actions']) {
    yield ['missing companion for ' + key, platform(['library.daily', key])]
  }
  yield ['missing ui.extend', platform(['library.daily'], { contributes: [add] })]
  yield ['missing track.actions', manifest(strings, { permissions: ['audio.resolve', 'library.daily'] })]
  yield ['workspace with classifier command', ui(classifyEntry)]
  yield ['workspace with rank command', ui(rankEntry)]
  yield ['platform with rank command', platform(['ui.extend', 'library.daily'], { contributes: [rankEntry] })]
  yield ['classifier with rank command', manifest(classifier, { contributes: [rankEntry] })]
  yield ['rank without code', { ...sense, code: '' }]
  for (const patch of [
    { hosts: ['a.org'] }, { qualities: ['standard'] }, { platform: { badge: 'FM', color: '#112233' } },
    { contributes: [rankEntry, add] }, { contributes: undefined }, { contributes: [classifyEntry] },
    { contributes: [remove] }, { contributes: [add] }, { contributes: [{ ...rankEntry, slot: 'trackMenu' }] },
    { permissions: ['recommend.rank'] }, { permissions: ['ui.extend'] },
    ...['library.metadata', 'ai.classify', 'search.tracks', 'catalog.fetch', 'recommend.rank']
      .map(key => ({ permissions: [...sense.manifest.permissions, key] })),
  ]) yield ['invalid ranker ' + JSON.stringify(patch), manifest(sense, patch)]
  yield ['platform with classifier command', platform(['ui.extend', 'library.daily'], { contributes: [classifyEntry] })]
  yield ['classifier without code', { ...classifier, code: '' }]
  for (const patch of [
    { platform: { badge: 'AI', color: '#112233' } }, { qualities: ['standard'] }, { hosts: ['a.org'] },
    { contributes: [classifyEntry, add] }, { contributes: undefined }, { contributes: [add] },
    { contributes: [remove] }, { contributes: [{ ...classifyEntry, slot: 'trackMenu' }] },
    { permissions: [...classifier.manifest.permissions, 'search.tracks'] },
    { permissions: [...classifier.manifest.permissions, 'ui.extend'] },
  ]) yield ['invalid classifier ' + JSON.stringify(patch), manifest(classifier, patch)]
  for (const perm of classifier.manifest.permissions) {
    yield ['classifier missing ' + perm, manifest(classifier, {
      permissions: classifier.manifest.permissions.filter(item => item !== perm),
    })]
    if (perm !== 'ui.extend') yield ['platform with ' + perm, platform(['library.daily', perm])]
  }
  for (const patch of [
    { badge: 'abcd' }, { badge: 'a' }, { color: '#abc' }, { iconPng: 'data:image/png;base64,' + png },
    { iconPng: null }, { iconUrl: 'https://example.org/' }, { actions: [] }, { actions: null },
    { actions: [{ id: 'unsafe', title: 'x', command: 'open' }] }, { actions: [{ id: 'A', title: 'A' }] },
  ]) yield ['platform ' + JSON.stringify(patch), manifest(strings, { platform: { ...strings.manifest.platform, ...patch } })]
  yield ['empty contributions', ui()]
  yield ['duplicate rule', ui(remove, remove)]
  yield ['too many rules', ui(...Array.from({ length: 17 }, (_, i) => ({ ...add, id: 'new' + i })))]
  for (const entry of [
    modify, { ...modify, command: 'open.queue', label: 'x' }, { ...modify, icon: 'unknown' },
    { ...modify, id: 'history', position: 1 }, { ...modify, position: -1 }, { ...modify, position: 32 },
    { ...remove, label: 'x' }, { ...remove, position: 0 }, { ...remove, command: 'open.queue' },
    { ...remove, slot: 'settings' }, { ...remove, id: 'uninstall' }, { ...remove, extra: true },
    { ...add, slot: 'playlistTabs' }, { ...add, op: 'patch' }, { ...add, id: 'library' },
    { ...add, id: 'X' }, { ...add, command: undefined }, { ...add, icon: null }, { ...add, label: 'x'.repeat(17) },
    { ...add, command: 'search.artist' }, { ...add, slot: 'trackMenu' }, { ...add, command: 'arbitrary' },
    { ...add, command: 'open.platformPlaylists' }, { ...add, command: 'open.platformFavorites' },
  ]) yield ['contribution ' + JSON.stringify(entry), ui(entry)]
}

const cases = [...valid()].map(([name, pkg]) => ({ name, pkg, ok: true }))
for (const [name, pkg] of invalid()) cases.push({ name, pkg, ok: false })

test('the worker accepts and rejects the editor fixtures (' + cases.length + ' cases)', t => {
  const dir = mkdtempSync(join(tmpdir(), 'xlmusic-schema-'))
  t.after(() => rmSync(dir, { recursive: true, force: true }))
  const file = join(dir, 'fixture.xlplugin')
  for (const { name, pkg, ok } of cases) {
    writeFileSync(file, JSON.stringify(pkg))
    if (ok) assert.doesNotThrow(() => checkPlugin(file), name)
    else assert.throws(() => checkPlugin(file), name)
  }
})

const require = createRequire(import.meta.url)
let ajv
try {
  ajv = require.resolve('ajv')
} catch (error) {
  if (error.code !== 'MODULE_NOT_FOUND') throw error
}
test('Draft 7 validation agrees with the worker fixtures', { skip: !ajv && 'optional Ajv unavailable' }, () => {
  const Ajv = require(ajv)
  const validate = new Ajv({ strict: true, allErrors: true, logger: false }).compile(schema)
  for (const { name, pkg, ok } of cases) {
    const actual = validate(JSON.parse(JSON.stringify(pkg)))
    assert.equal(actual, ok, name + ' ' + JSON.stringify(validate.errors?.slice(0, 3)))
  }
})
