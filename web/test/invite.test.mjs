// 초대 웹 페이지 시험(node 내장 시험: `node --test web/test/`). 외부 패키지 없음.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync, readdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

import {
  appOpenHref,
  b64uDecode,
  cardFromHash,
  parseCard,
  pickLang,
  B64U_MAX,
} from '../contact/i/card-name.js';

const here = dirname(fileURLToPath(import.meta.url));
const webRoot = join(here, '..');
const pageDir = join(webRoot, 'contact', 'i');
const read = (p) => readFileSync(join(pageDir, p), 'utf8');
const pageFiles = readdirSync(pageDir);

const CSP =
  "default-src 'none'; style-src 'self'; script-src 'self'; img-src 'self'; base-uri 'none'; form-action 'none'";

// 카드 바이트를 만든다(서명은 아무 값 — 웹 페이지는 서명을 보지 않는다).
function cardBytes(nameBytes, { ver = 1, kind = 2, lenByte, extra = 0 } = {}) {
  const head = new Uint8Array(159);
  head[0] = ver;
  head[1] = kind;
  head[158] = lenByte ?? nameBytes.length;
  const out = new Uint8Array(159 + nameBytes.length + 64 + extra);
  out.set(head, 0);
  out.set(nameBytes, 159);
  return out;
}
function b64u(bytes) {
  return Buffer.from(bytes).toString('base64url');
}
const enc = (s) => new TextEncoder().encode(s);

test('web_invite_page_no_external_resources', () => {
  for (const f of pageFiles) {
    const text = read(f);
    // src=, href=, @import, url(), import ... from 에 바깥 주소(스킴·//)가 없어야 한다.
    const refs = [
      ...text.matchAll(/\b(?:src|href)\s*=\s*["']([^"']*)["']/gi),
      ...text.matchAll(/@import\s+(?:url\()?["']?([^"');]+)/gi),
      ...text.matchAll(/url\(\s*["']?([^"')]+)/gi),
      ...text.matchAll(/\bfrom\s+["']([^"']+)["']/g),
      ...text.matchAll(/\bimport\s*\(\s*["']([^"']+)["']/g),
    ].map((m) => m[1]);
    for (const r of refs) {
      assert.ok(!/^[a-z][a-z0-9+.-]*:/i.test(r) && !r.startsWith('//'), `${f}: 바깥 주소 ${r}`);
    }
    assert.ok(!/\bfetch\s*\(|XMLHttpRequest|WebSocket|sendBeacon|EventSource/.test(text), `${f}: 네트워크 요청`);
  }
});

test('web_invite_no_inline_script_or_style', () => {
  const html = read('index.html');
  for (const m of html.matchAll(/<script\b([^>]*)>([\s\S]*?)<\/script>/gi)) {
    assert.match(m[1], /\bsrc=/, '인라인 script');
    assert.equal(m[2].trim(), '', 'script 안에 내용');
  }
  assert.ok(!/<style\b/i.test(html), '<style> 있음');
  assert.ok(!/\sstyle\s*=/i.test(html), 'style= 속성 있음');
  assert.ok(!/\son[a-z]+\s*=/i.test(html), 'on…= 속성 있음');
  assert.ok(!/javascript:/i.test(html), 'javascript: 주소');
  assert.match(html, /<script type="module" src="invite.js"><\/script>/);
  assert.match(read('invite.js'), /from '\.\/card-name\.js'/);
});

test('web_invite_csp_meta', () => {
  const html = read('index.html');
  assert.ok(html.includes(`<meta http-equiv="Content-Security-Policy" content="${CSP}">`));
  assert.ok(html.includes('<meta name="referrer" content="no-referrer">'));
  assert.ok(html.includes('<meta name="robots" content="noindex">'));
  // 바깥 링크(가게 링크가 생기면)는 noopener noreferrer.
  for (const m of html.matchAll(/<a\b[^>]*>/gi)) {
    assert.match(m[0], /rel="noopener noreferrer"/);
  }
});

test('web_invite_name_textcontent_only', () => {
  for (const f of pageFiles.filter((f) => f.endsWith('.js') || f.endsWith('.html'))) {
    const text = read(f);
    for (const bad of ['innerHTML', 'outerHTML', 'insertAdjacentHTML', 'document.write', 'eval(', 'new Function', 'setTimeout(\'', 'srcdoc']) {
      assert.ok(!text.includes(bad), `${f}: ${bad}`);
    }
  }
});

test('web_card_name_parse', () => {
  // 정상
  const ok = parseCard(b64u(cardBytes(enc('지훈'))));
  assert.deepEqual(ok, { kind: 2, name: '지훈' });
  assert.deepEqual(parseCard(b64u(cardBytes(enc('Alex'), { kind: 1 }))), { kind: 1, name: 'Alex' });
  // 방향 바꿈·제어 문자 제거
  assert.equal(parseCard(b64u(cardBytes(enc('A\u202Eli\u2066ce\u0007')))).name, 'Alice');
  // 40 코드 포인트에서 자름(이모지 = 코드 포인트 하나)
  const long = '😀'.repeat(30);
  assert.equal([...parseCard(b64u(cardBytes(enc(long)))).name].length, 30);
  const long2 = 'a'.repeat(50);
  assert.equal(parseCard(b64u(cardBytes(enc(long2)))).name, 'a'.repeat(40));
  // 잘못된 UTF-8
  assert.equal(parseCard(b64u(cardBytes(new Uint8Array([0xff, 0xfe])))), null);
  // 길이 틀림
  assert.equal(parseCard(b64u(cardBytes(enc('Al'), { lenByte: 3 }))), null);
  assert.equal(parseCard(b64u(cardBytes(enc('Al'), { extra: 1 }))), null);
  assert.equal(parseCard(b64u(cardBytes(enc('Al'), { lenByte: 0 }))), null);
  // ver·kind 틀림
  assert.equal(parseCard(b64u(cardBytes(enc('Al'), { ver: 2 }))), null);
  assert.equal(parseCard(b64u(cardBytes(enc('Al'), { kind: 3 }))), null);
  // 지울 글자만 있는 이름
  assert.equal(parseCard(b64u(cardBytes(enc('\u202E\u200F')))), null);
  // b64u 가 아닌 글자·패딩·너무 김·정규형 아님
  const good = b64u(cardBytes(enc('Al')));
  assert.equal(parseCard(good + '='), null);
  assert.equal(parseCard(good.replace(/.$/, '+')), null);
  assert.equal(parseCard('<img src=x>'), null);
  assert.equal(parseCard('A'.repeat(B64U_MAX + 4)), null);
  assert.equal(b64uDecode('AB'), null, '남는 비트가 0이 아님');
  assert.deepEqual([...b64uDecode('AA')], [0]);
  assert.equal(parseCard(''), null);
});

test('web_app_open_href_and_lang', () => {
  const c = b64u(cardBytes(enc('Al')));
  assert.equal(appOpenHref(c, false), `miecontact://i?c=${c}`);
  assert.equal(appOpenHref(c, true), `intent://i?c=${c}#Intent;scheme=miecontact;package=app.mie.contact;end`);
  assert.equal(appOpenHref(c + '"><x', false), null);
  assert.equal(appOpenHref('', true), null);
  assert.equal(cardFromHash('#abc'), 'abc');
  assert.equal(pickLang(['ko-KR', 'en']), 'ko');
  assert.equal(pickLang(['fr', 'ko']), 'ko');
  assert.equal(pickLang(['en-US', 'ko']), 'en');
  assert.equal(pickLang(['ja']), 'en');
  assert.equal(pickLang(undefined), 'en');
});

test('web_well_known_json_valid', () => {
  const aasa = JSON.parse(readFileSync(join(webRoot, '.well-known', 'apple-app-site-association'), 'utf8'));
  const d = aasa.applinks.details;
  assert.equal(d.length, 1);
  assert.deepEqual(d[0].appIDs.map((s) => s.split('.').slice(1).join('.')), ['app.mie.contact']);
  assert.deepEqual(d[0].components, [{ '/': '/contact/i/*' }]);
  const al = JSON.parse(readFileSync(join(webRoot, '.well-known', 'assetlinks.json'), 'utf8'));
  assert.equal(al[0].target.package_name, 'app.mie.contact');
  assert.equal(al[0].target.namespace, 'android_app');
  assert.match(al[0].target.sha256_cert_fingerprints[0], /^([0-9A-F]{2}:){31}[0-9A-F]{2}$/);
});
