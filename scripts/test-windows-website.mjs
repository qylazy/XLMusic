// Exercise the actual WebView2 wrapper without any outside connections.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {dirname, join} from 'node:path';
import {test} from 'node:test';
import {Script, runInNewContext} from 'node:vm';

const load = path => readFileSync(new URL('../apps/xl_music/' + path, import.meta.url), 'utf8')
    .replaceAll('\r\n', '\n');
const wrapper = load('windows/runner/qq_site.js');
const swift = load('macos/Runner/AccountSiteReader.swift');
function extract(name) {
  const marker = 'private static let ' + name + ' = #"""\n';
  const start = swift.indexOf(marker);
  assert.notEqual(start, -1);
  const body = start + marker.length;
  const end = swift.indexOf('\n  """#', body);
  assert.ok(end > body);
  return swift.slice(body, end);
}

const origin = 'https://y.qq.com';
const profile = origin + '/n/ryqq_v2/profile';
const key = 'u:' + 'a'.repeat(64);

test('the Windows resource embeds the two macOS readers without alterations', () => {
  const avatar = extract('qqAvatarScript');
  const embedded = wrapper
    .replace('/*XL_VISIBLE_READER*/', () => avatar + '\n' + extract('readerScript'))
    .replace('/*XL_QQ_REQUEST*/', () => avatar + '\n' + extract('qqRequestScript'));
  new Script(embedded + '\n("id", "expected", "verify", 0, 1, "", "")');
  if (process.env.XL_WEB_READER) {
    const built = readFileSync(process.env.XL_WEB_READER, 'utf8').replaceAll('\r\n', '\n');
    assert.equal(built === embedded, true, 'Packaged script differs from the checked sources');
  }
});

async function fixture(section, {account = key, route = profile, change, reply = {}} = {}) {
  const sent = [], requests = [];
  const context = {
    location: {origin, href: route},
    navigator: {language: 'en'},
    window: {chrome: {webview: {postMessage: message => sent.push(message)}}},
    visibleProfile: {library: true, name: 'Fixture', qqAvatar: 'sample', extra: 'DO NOT COPY'},
    request: async (...args) => {
      requests.push(args);
      change?.(context);
      return {status: 'ok', qqAccountKey: key, ...reply};
    },
  };
  const invoke = runInNewContext(wrapper
    .replace('/*XL_VISIBLE_READER*/', 'return {...visibleProfile}')
    .replace('/*XL_QQ_REQUEST*/', 'return globalThis.request(...arguments)'), context);
  await invoke('request-id', profile, section, 50, 50, 'example', account);
  assert.equal(sent.length, 1);
  const [ticket, status, owner, ...body] = sent[0].split('|');
  assert.equal(ticket, 'request-id');
  return {requests, status, owner, body: body.join('|')};
}

test('only a verified profile can bind an account or request a page', async () => {
  const initial = await fixture('verify', {account: ''});
  assert.equal(initial.owner, key);
  assert.equal(initial.status, 'ok');
  assert.equal(JSON.parse(initial.body).signedIn, true);
  assert.ok(!initial.body.includes('DO NOT COPY'));
  const invalid = await fixture('daily', {account: ''});
  assert.equal(invalid.status, 'web_changed');
  assert.equal(invalid.requests.length, 0);
  assert.equal((await fixture('verify', {account: 'u:' + 'c'.repeat(64)})).status, 'web_changed');
});

test('page navigation or account changes invalidate a reply in flight', async () => {
  const wrong = await fixture('favoriteAdd', {route: origin + '/another'});
  assert.equal(wrong.requests.length, 0);
  const changed = await fixture('daily', {
    change: ({location}) => { location.href += '?x=1'; },
  });
  assert.equal(changed.status, 'web_changed');
  assert.equal(changed.body, '');
  const switched = await fixture('verify', {
    change: ({visibleProfile}) => { visibleProfile.qqAvatar = 'other'; },
  });
  assert.equal(switched.status, 'web_changed');
});

test('pagination, favorite changes and playback errors keep their own types', async () => {
  const reply = {items: [{name: 'A | B'}], nextOffset: 100, extra: 'ignore'};
  const daily = await fixture('daily', {reply});
  assert.equal(daily.owner, key);
  assert.deepEqual(daily.requests[0].slice(2, 7), ['daily', 50, 50, 'example', key]);
  assert.deepEqual(JSON.parse(daily.body), {items: reply.items, nextOffset: 100});
  const favorite = await fixture('favoriteRemove');
  assert.equal(favorite.body, '');
  assert.equal(favorite.requests.length, 1);
  const refused = await fixture('stream', {reply: {status: 'stream_not_authorized'}});
  assert.equal(refused.status, 'stream_not_authorized');
  assert.equal(refused.body, '');
});

function challengeTemplate() {
  const source = load('macos/Runner/NeteaseVerification.swift');
  let html = source.slice(source.indexOf('<!doctype html>'), source.indexOf('</html>') + 7);
  for (const field of ['staticHosts', 'captchaHosts', 'riskHosts', 'imageHosts']) {
    const list = source.match(new RegExp('let ' + field + ' = "([^"]+)"'))[1];
    html = html.replaceAll('\\#(' + field + ')', list);
  }
  const adapter = load('windows/runner/netease_verification.js');
  return html.replaceAll('\\#(nonce)', '__XL_NONCE__')
    .replace('const handler = window.webkit.messageHandlers.neteaseVerification;', () => adapter);
}

test('the Windows verification page preserves the exact SDK and CSP, with a per-window nonce', () => {
  const html = challengeTemplate();
  assert.equal(html.match(/__XL_NONCE__/g).length, 2);
  assert.match(html, /default-src 'none'; base-uri 'none'; form-action 'none'/);
  assert.doesNotMatch(html, /\\#\(|window.webkit/);
  assert.match(html, /script-src 'nonce-__XL_NONCE__'/);
  new Script(html.match(/<script nonce="__XL_NONCE__">([\s\S]+)<\/script>/)[1]);
  if (process.env.XL_WEB_READER) {
    const built = join(dirname(process.env.XL_WEB_READER), 'xl_verification.html');
    assert.equal(readFileSync(built, 'utf8').replaceAll('\r\n', '\n'), html);
  }
});

test('the one-way sign-in adapter ignores early and synthetic input, and stops on failure', () => {
  const messages = [];
  const listeners = new Map();
  const adapter = runInNewContext(load('windows/runner/netease_verification.js') + '\nhandler', {
    document: {
      createElement: () => ({setAttribute() {}, style: {}, remove() { messages.push('ready-ui'); }}),
      body: {appendChild(node) { assert.match(node.textContent, /NetEase/); }},
      currentScript: {nonce: 'local'},
      addEventListener: (name, fn) => listeners.set(name, fn),
    },
    navigator: {language: 'en'},
    window: {chrome: {webview: {postMessage: message => messages.push(message)}}},
  });
  adapter.postMessage({event: 'verified'});
  adapter.postMessage({event: 'ready'});
  adapter.postMessage({event: 'ready'});
  listeners.get('click')({isTrusted: false, target: {closest: () => true}});
  adapter.postMessage({event: 'verified'});
  adapter.postMessage({event: 'unavailable'});
  adapter.postMessage({event: 'ready'});
  assert.deepEqual(messages, ['ready-ui', 'local|ready', 'local|unavailable']);
});
