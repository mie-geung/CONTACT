// 처리방침·지원 페이지 시험(S11a, node 내장 시험: 저장소 맨 위에서 `node --test web/test/*.test.mjs` — CI 와 같은 명령). 외부 패키지 없음.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const root = join(here, '..', '..');
const dir = join(here, '..', 'contact');
const read = (f) => readFileSync(join(dir, f), 'utf8');
const pages = ['privacy.html', 'support.html'];

const CSP =
  "default-src 'none'; style-src 'self'; script-src 'self'; img-src 'self'; base-uri 'none'; form-action 'none'";

test('privacy_page_lists_stored_fields', () => {
  // PROTOCOL 3.3 표의 표·열 이름이 처리방침 표(영·한 둘 다)에 그대로 있어야 한다.
  const protocol = readFileSync(join(root, 'docs', 'PROTOCOL.md'), 'utf8');
  const sec = protocol.split('### 3.3')[1].split('### 3.4')[0];
  const rows = [...sec.matchAll(/^\| (devices|envelopes|blobs|invites) \| ([^|]+) \|/gm)];
  assert.equal(rows.length, 4, 'PROTOCOL 3.3 표 네 줄');
  const html = read('privacy.html');
  const [en, ko] = html.split('<section lang="ko"');
  for (const [, table, cols] of rows) {
    const names = [...cols.matchAll(/\b([a-z_]+)\b/g)].map((m) => m[1]).filter((n) => n.includes('_') || /^(id|seq|rseq|body|size)$/.test(n));
    for (const part of [en, ko]) {
      assert.ok(part.includes(`<code>${table}</code>`), `${table} 표`);
      for (const n of names) assert.ok(part.includes(n), `${table}.${n}`);
    }
  }
  // 저장하지 않는 것과 Cloudflare IP 를 밝힌다.
  assert.match(en, /does <strong>not<\/strong> store your name, phone number, contacts/);
  assert.match(en, /Cloudflare/);
  assert.match(en, /IP address/);
  assert.match(ko, /저장하지 않아요/);
  assert.match(ko, /Cloudflare/);
  assert.match(ko, /IP 주소/);
  assert.match(html, /\(Draft\)/);
  assert.match(html, /\(초안\)/);
});

test('pages_no_external_resources', () => {
  for (const f of [...pages, 'page.css']) {
    const text = read(f);
    const refs = [
      ...text.matchAll(/\b(?:src|href)\s*=\s*["']([^"']*)["']/gi),
      ...text.matchAll(/@import\s+(?:url\()?["']?([^"');]+)/gi),
      ...text.matchAll(/url\(\s*["']?([^"')]+)/gi),
    ].map((m) => m[1]);
    for (const r of refs) {
      assert.ok(!/^[a-z][a-z0-9+.-]*:/i.test(r) && !r.startsWith('//'), `${f}: 바깥 주소 ${r}`);
    }
  }
  for (const f of pages) {
    const html = read(f);
    assert.ok(html.includes(`<meta http-equiv="Content-Security-Policy" content="${CSP}">`), `${f}: CSP`);
    assert.ok(html.includes('<meta name="referrer" content="no-referrer">'), `${f}: referrer`);
    assert.ok(!/<script\b/i.test(html), `${f}: 스크립트 없음`);
    assert.ok(!/<style\b/i.test(html) && !/\sstyle\s*=/i.test(html), `${f}: 인라인 스타일 없음`);
    assert.ok(!/\son[a-z]+\s*=/i.test(html), `${f}: on…= 없음`);
    assert.match(html, /<section lang="en"/);
    assert.match(html, /<section lang="ko"/);
    for (const m of html.matchAll(/<a\b[^>]*href="(?!#)[^"]*"[^>]*>/gi)) {
      assert.match(m[0], /rel="noopener noreferrer"/);
    }
  }
});

test('privacy_page_admits_timing_and_firebase_id', () => {
  // S12 넓은 검정 3·11번: IP·시각 맞추기로 연락 관계를 짐작할 수 있음, 알림 시각, Firebase 설치 ID 를 밝힌다.
  const [en, ko] = read('privacy.html').split('<section lang="ko"');
  assert.match(en, /guess who is messaging whom/);
  assert.match(en, /when a notification is sent/);
  assert.match(en, /installation ID/);
  assert.match(ko, /누가 누구와 이야기하는지 짐작/);
  assert.match(ko, /알림이 언제 갔는지/);
  assert.match(ko, /설치 ID/);
  assert.doesNotMatch(en, /can't[^.]*see who sent/);
});

test('support_page_explains_reporting', () => {
  // S12 넓은 검정 12번: 지원 페이지에 신고하는 법(심사 1.2).
  const [en, ko] = read('support.html').split('<section lang="ko"');
  assert.match(en, /How do I report someone\?/);
  assert.match(ko, /신고는 어떻게 하나요\?/);
});
