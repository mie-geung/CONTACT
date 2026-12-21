// 초대 웹 페이지(I1)의 화면 채우기. 글자는 모두 textContent 로만 넣는다(HTML 로 해석하지 않음).
// 네트워크 요청은 하지 않는다(CSP default-src 'none' 이 막기도 함). 카드는 주소의 # 뒤에서만 읽는다.
import { appOpenHref, cardFromHash, parseCard, pickLang, TEXT } from './card-name.js';

function byId(id) {
  return document.getElementById(id);
}

function setText(id, text) {
  byId(id).textContent = text;
}

function render() {
  const lang = pickLang(navigator.languages || [navigator.language]);
  const t = TEXT[lang];
  document.documentElement.lang = lang;

  const encoded = cardFromHash(location.hash);
  const card = parseCard(encoded);
  const title = byId('title');
  title.textContent = '';
  if (card) {
    const line1 = document.createElement('span');
    for (const part of t.nameLine1(card.name)) line1.append(document.createTextNode(part));
    const line2 = document.createElement('span');
    line2.textContent = t.nameLine2;
    title.append(line1, document.createElement('br'), line2);
  } else {
    title.textContent = t.noName;
  }
  setText('sub1', t.sub1);
  setText('sub2', t.sub2);
  setText('store', t.store);
  setText('open', t.open);
  setText('footer', t.footer);

  const open = byId('open');
  const href = card ? appOpenHref(encoded, /Android/i.test(navigator.userAgent)) : null;
  if (href) {
    open.setAttribute('href', href);
    open.hidden = false;
  } else {
    open.removeAttribute('href');
    open.hidden = true;
  }
  // 24시간 안내는 초대 링크(kind 0x02)에만 맞는 말이다(QR 카드는 30분).
  byId('footer').hidden = !(card && card.kind === 0x02);
}

render();
window.addEventListener('hashchange', render);
