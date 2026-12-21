// 초대 웹 페이지의 순수 함수들(화면을 건드리지 않음). node 시험(web/test)이 그대로 불러 쓴다.
//
// 카드(PROTOCOL 5.1)에서 이름만 꺼낸다. 서명 검사는 하지 않는다(표시용, PROTOCOL 5.2).
// 카드는 주소의 `#` 뒤에만 있고 어느 서버에도 보내지 않는다.
//
// 카드 바이트: ver 1 | kind 1 | sign_pub 32 | dh_pub 32 | opk_id 16 | opk_pub 32 | token 32 | ttl 4
//              | issued 8 | name_len 1 | name n | sig 64   → 전체 길이 = 159 + n + 64

/** 카드 앞부분(이름 길이 바이트까지)의 길이. */
export const CARD_HEAD = 159;
/** 서명 길이. */
export const CARD_SIG = 64;
/** 카드 최대 바이트(이름 120바이트). */
export const CARD_MAX = CARD_HEAD + 120 + CARD_SIG;
/** b64u 글자 최대 길이(343바이트 → 458글자). */
export const B64U_MAX = Math.ceil((CARD_MAX * 4) / 3);
/** 화면에 보일 이름 최대 코드 포인트(넘으면 자름). */
export const NAME_SHOW_MAX = 40;

const B64U_RE = /^[A-Za-z0-9_-]+$/;
const ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';

/** b64u 글자로만 되어 있고 길이가 한도 안인지. 이 검사를 통과한 원문만 주소에 넣는다. */
export function isB64u(text) {
  return typeof text === 'string' && text.length > 0 && text.length <= B64U_MAX && B64U_RE.test(text);
}

/**
 * b64u(패딩 없음)를 바이트로 푼다. 정규형이 아니면(남는 비트가 0이 아님, 길이 % 4 == 1) null.
 * @param {string} text
 * @returns {Uint8Array|null}
 */
export function b64uDecode(text) {
  if (!isB64u(text) || text.length % 4 === 1) return null;
  const out = new Uint8Array(Math.floor((text.length * 6) / 8));
  let acc = 0;
  let bits = 0;
  let o = 0;
  for (const ch of text) {
    acc = (acc << 6) | ALPHABET.indexOf(ch);
    bits += 6;
    if (bits >= 8) {
      bits -= 8;
      out[o++] = (acc >> bits) & 0xff;
    }
    acc &= (1 << bits) - 1;
  }
  // 남는 비트가 0이 아니면 정규형이 아니다.
  if (acc !== 0) return null;
  return out;
}

// 지울 글자: 제어 문자(C0·DEL·C1)와 방향 바꿈 문자(PROTOCOL 8장 이름 규칙의 목록).
function isStripped(cp) {
  return (
    cp <= 0x1f ||
    (cp >= 0x7f && cp <= 0x9f) ||
    cp === 0x061c ||
    cp === 0x200e ||
    cp === 0x200f ||
    (cp >= 0x202a && cp <= 0x202e) ||
    (cp >= 0x2066 && cp <= 0x2069) ||
    cp === 0x2028 ||
    cp === 0x2029
  );
}

/** 이름을 화면에 넣기 좋게 다듬는다: 지울 글자 제거 → 앞뒤 공백 제거 → 40 코드 포인트로 자름. */
export function cleanName(name) {
  const kept = [];
  for (const ch of name) {
    if (!isStripped(ch.codePointAt(0))) kept.push(ch);
  }
  const trimmed = [...kept.join('').trim()];
  return trimmed.slice(0, NAME_SHOW_MAX).join('').trim();
}

/**
 * 카드 b64u 에서 종류와 이름을 꺼낸다. 틀리면 null.
 * @param {string} encoded `#` 뒤의 글자
 * @returns {{kind: number, name: string}|null}
 */
export function parseCard(encoded) {
  const bytes = b64uDecode(encoded);
  if (bytes === null) return null;
  if (bytes.length < CARD_HEAD + 1 + CARD_SIG || bytes.length > CARD_MAX) return null;
  if (bytes[0] !== 0x01) return null;
  const kind = bytes[1];
  if (kind !== 0x01 && kind !== 0x02) return null;
  const nameLen = bytes[CARD_HEAD - 1];
  if (nameLen < 1 || nameLen > 120) return null;
  if (bytes.length !== CARD_HEAD + nameLen + CARD_SIG) return null;
  let name;
  try {
    name = new TextDecoder('utf-8', { fatal: true }).decode(bytes.subarray(CARD_HEAD, CARD_HEAD + nameLen));
  } catch {
    return null;
  }
  const shown = cleanName(name);
  if (shown.length === 0) return null;
  return { kind, name: shown };
}

/** 주소의 hash(`#…`)에서 카드 글자를 꺼낸다. 앞의 `#` 하나만 뗀다. */
export function cardFromHash(hash) {
  if (typeof hash !== 'string') return '';
  return hash.startsWith('#') ? hash.slice(1) : hash;
}

/**
 * "앱 열기" 주소. Android 는 intent 주소로 우리 앱(app.mie.contact)에만 넘긴다(PROTOCOL 5.2).
 * [encoded] 가 b64u 검사를 통과하지 못하면 null(버튼을 숨김).
 */
export function appOpenHref(encoded, isAndroid) {
  if (!isB64u(encoded)) return null;
  return isAndroid
    ? `intent://i?c=${encoded}#Intent;scheme=miecontact;package=app.mie.contact;end`
    : `miecontact://i?c=${encoded}`;
}

/** 언어: 목록에서 처음 나오는 ko·en 중 ko 가 먼저면 한국어, 아니면 영어. */
export function pickLang(languages) {
  for (const l of languages || []) {
    const s = String(l).toLowerCase();
    if (s === 'ko' || s.startsWith('ko-')) return 'ko';
    if (s === 'en' || s.startsWith('en-')) return 'en';
  }
  return 'en';
}

/** 화면 글자(영·한). 이름이 들어가는 줄은 함수로 만들어 이름을 따로 넣는다. */
export const TEXT = {
  en: {
    nameLine1: (n) => [n, ' wants'],
    nameLine2: 'to talk with you',
    noName: 'Someone wants to talk with you',
    sub1: 'No sign-up. No phone number.',
    sub2: 'Messages disappear when time is up.',
    store: 'Coming soon',
    open: 'Open the app',
    footer: 'This link works once, for 24 hours.',
  },
  ko: {
    nameLine1: (n) => [n, '님이'],
    nameLine2: '대화하자고 해요',
    noName: '친구가 대화하자고 해요',
    sub1: '가입도 전화번호도 없이,',
    sub2: '정한 시간이 지나면 사라지는 대화.',
    store: '곧 나와요',
    open: '이미 있으면 앱 열기',
    footer: '이 링크는 24시간 동안 한 번만 쓸 수 있어요.',
  },
};
