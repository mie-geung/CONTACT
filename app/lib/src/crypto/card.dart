// 연결 카드(QR·초대 링크) 만들기·서명·해석·검증, 주소 만들기·읽기 (PROTOCOL 5장).
//
// 카드를 보여 주는 쪽 = R(응답자), 읽는 쪽 = I(시작자).
//
// 바이너리 형식(5.1):
//   ver 1 | kind 1 | sign_pub 32 | dh_pub 32 | opk_id 16 | opk_pub 32 | token 32 | ttl 4
//   | issued 8 | name_len 1 | name n | sig 64
// sig = Ed25519(R.sign_priv, "CONTACT-v1-card" || sig 앞의 모든 바이트). 224~343바이트.
//
// 받는 쪽은 길이·ver·kind·ttl·이름·서명을 모두 검사하고 하나라도 틀리면 [CryptoFailure].
// 카드 안의 dh_pub·opk_pub 은 I 가 X3DH 를 계산할 때 0 결과 검사로 걸러진다(6.1).

import 'dart:convert';
import 'dart:typed_data';

import 'b64u.dart';
import 'bytes.dart';
import 'crypto_failure.dart';
import 'identity.dart';
import 'payload.dart';
import 'primitives.dart';

/// 카드 판 번호.
const int cardVersion = 0x01;

/// 카드 서명 맥락 문자열(PROTOCOL 6.1).
final Uint8List cardSigContext = ascii.encode('CONTACT-v1-card');

/// 카드 최소·최대 길이.
const int cardMinLength = 224;
const int cardMaxLength = 343;

/// 주소 글자 최대 길이(이보다 길면 읽지 않음).
const int cardAddressMaxLength = 600;

/// 앱 직접 열기 주소 앞부분(PROTOCOL 5.2).
const String appLinkPrefix = 'miecontact://i?c=';

/// 카드 종류.
enum CardKind {
  /// 화면에 보여 주는 QR(30분, 1회).
  qr(0x01),

  /// 초대 링크(서버 초대 ID = opk_id, 24시간).
  invite(0x02);

  const CardKind(this.code);

  /// 바이너리 값.
  final int code;

  static CardKind? _of(int code) {
    for (final k in values) {
      if (k.code == code) return k;
    }
    return null;
  }
}

/// 검증을 마친 카드 내용.
final class ContactCard {
  ContactCard._({
    required this.kind,
    required List<int> signPub,
    required List<int> dhPub,
    required List<int> opkId,
    required List<int> opkPub,
    required List<int> token,
    required this.ttl,
    required this.issuedMs,
    required this.name,
    required List<int> bytes,
  }) : signPub = Uint8List.fromList(signPub).asUnmodifiableView(),
       dhPub = Uint8List.fromList(dhPub).asUnmodifiableView(),
       opkId = Uint8List.fromList(opkId).asUnmodifiableView(),
       opkPub = Uint8List.fromList(opkPub).asUnmodifiableView(),
       token = SecretBytes(token),
       bytes = Uint8List.fromList(bytes).asUnmodifiableView();

  final CardKind kind;

  /// R 의 서명 공개 열쇠.
  final Uint8List signPub;

  /// R 의 교환 공개 열쇠.
  final Uint8List dhPub;

  /// 1회용 열쇠 ID(초대 링크면 서버 초대 ID).
  final Uint8List opkId;

  /// R 의 1회용 X25519 공개 열쇠.
  final Uint8List opkPub;

  /// R 의 배달 토큰(비밀).
  final SecretBytes token;

  /// R 의 새 대화 기본 시간(초).
  final int ttl;

  /// 만든 시각(R 의 시계, ms). 표시·참고용.
  final int issuedMs;

  /// R 의 이름(정규형).
  final String name;

  /// 서명까지 포함한 카드 원본 바이트.
  final Uint8List bytes;

  @override
  String toString() => 'ContactCard(…)';
}

Uint8List _body({
  required CardKind kind,
  required List<int> signPub,
  required List<int> dhPub,
  required List<int> opkId,
  required List<int> opkPub,
  required List<int> token,
  required int ttl,
  required int issuedMs,
  required List<int> nameBytes,
}) {
  return concatBytes([
    [cardVersion, kind.code],
    signPub,
    dhPub,
    opkId,
    opkPub,
    token,
    u32be(ttl),
    u64be(issuedMs),
    [nameBytes.length],
    nameBytes,
  ]);
}

/// 카드를 만들고 서명한다(R 쪽). [name] 은 이름 규칙으로 정리해 넣는다.
/// 정리한 이름이 규칙(1~30 코드 포인트, 120바이트)에 맞지 않으면 [CryptoFailure]('bad_card').
Future<Uint8List> buildCard({
  required IdentityKeys me,
  required CardKind kind,
  required List<int> opkId,
  required List<int> opkPub,
  required SecretBytes token,
  required int ttl,
  required int issuedMs,
  required String name,
}) async {
  final canonical = canonicalizeName(name);
  if (!isValidName(canonical) ||
      opkId.length != 16 ||
      opkPub.length != 32 ||
      token.length != 32 ||
      !allowedTtls.contains(ttl) ||
      issuedMs < 0) {
    throw const CryptoFailure('bad_card');
  }
  final body = _body(
    kind: kind,
    signPub: me.public.signPub,
    dhPub: me.public.dhPub,
    opkId: opkId,
    opkPub: opkPub,
    token: token.bytes,
    ttl: ttl,
    issuedMs: issuedMs,
    nameBytes: utf8.encode(canonical),
  );
  final sig = await ed25519Sign(me.sign, concatBytes([cardSigContext, body]));
  return concatBytes([body, sig]);
}

/// 카드 바이트를 해석하고 모두 검사한다(I 쪽). 틀리면 [CryptoFailure]('bad_card').
Future<ContactCard> parseCard(List<int> bytes) async {
  if (bytes.length < cardMinLength || bytes.length > cardMaxLength) {
    throw const CryptoFailure('bad_card');
  }
  final data = Uint8List.fromList(bytes);
  try {
    final r = ByteReader(data);
    if (r.u8() != cardVersion) throw const CryptoFailure('bad_card');
    final kind = CardKind._of(r.u8());
    if (kind == null) throw const CryptoFailure('bad_card');
    final signPub = r.take(32);
    final dhPub = r.take(32);
    final opkId = r.take(16);
    final opkPub = r.take(32);
    final token = r.take(32);
    final ttl = r.u32();
    final issued = r.u64();
    final nameLen = r.u8();
    if (nameLen < 1 || nameLen > maxNameBytes) {
      throw const CryptoFailure('bad_card');
    }
    final nameBytes = r.take(nameLen);
    final sig = r.take(64);
    r.expectEnd();
    if (!allowedTtls.contains(ttl)) throw const CryptoFailure('bad_card');
    final String name;
    try {
      name = utf8.decode(nameBytes);
    } on FormatException {
      throw const CryptoFailure('bad_card');
    }
    // 정규형이 아니면 거부(서명된 바이트를 고쳐 쓰지 않음, PROTOCOL 5.1).
    if (!isValidName(name)) throw const CryptoFailure('bad_card');
    final signed = Uint8List.sublistView(data, 0, data.length - 64);
    if (!await ed25519Verify(
      signPub,
      concatBytes([cardSigContext, signed]),
      sig,
    )) {
      throw const CryptoFailure('bad_card');
    }
    final card = ContactCard._(
      kind: kind,
      signPub: signPub,
      dhPub: dhPub,
      opkId: opkId,
      opkPub: opkPub,
      token: token,
      ttl: ttl,
      issuedMs: issued,
      name: name,
      bytes: data,
    );
    wipe(token);
    return card;
  } on CryptoFailure {
    throw const CryptoFailure('bad_card');
  }
}

// ---------------------------------------------------------------- 주소 (PROTOCOL 5.2)

const Set<String> _devHosts = {'127.0.0.1', 'localhost', '::1', '10.0.2.2'};

String _normalizedBase(String webBase) {
  final base = webBase.endsWith('/')
      ? webBase.substring(0, webBase.length - 1)
      : webBase;
  final uri = Uri.parse(base);
  // https 만. 단 개발용 내 컴퓨터 주소(루프백·Android 에뮬레이터의 10.0.2.2)는 http 도 받는다 —
  // 디버그 앱이 http 서버(기본 `http://127.0.0.1:8080`)로 돌 때 웹 주소도 그 서버를 따르기 때문(S5).
  // 릴리스 앱은 설정 검사(config.dart)가 이미 https 만 받는다.
  final devHttp = uri.scheme == 'http' && _devHosts.contains(uri.host);
  if ((uri.scheme != 'https' && !devHttp) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment) {
    throw ArgumentError.value(webBase, 'webBase', 'https 주소여야 함');
  }
  return base;
}

/// 초대 링크·QR 글자: `<webBase>/i/#<b64u(card)>` (PROTOCOL 5.2).
/// [webBase] 는 설정값 `CONTACT_WEB_BASE` (예: `https://mie-geung.github.io/contact`).
String cardWebLink(List<int> card, String webBase) =>
    '${_normalizedBase(webBase)}/i/#${b64uEncode(card)}';

/// QR 에 넣을 글자. 초대 링크와 같은 모양이다(PROTOCOL 5.2).
String cardQrText(List<int> card, String webBase) => cardWebLink(card, webBase);

/// 앱 직접 열기 주소: `miecontact://i?c=<b64u(card)>`.
String cardAppLink(List<int> card) => '$appLinkPrefix${b64uEncode(card)}';

/// 세 형식(https 링크, miecontact 링크, QR 글자)을 같은 해석기로 읽어 카드 바이트를 꺼낸다.
///
/// - https: `<webBase>/i/#<카드>` 와 글자 그대로 맞을 때만(호스트·경로 일치).
/// - `miecontact://i?c=<카드>` 정확히 그 모양일 때만.
/// - 그 밖의 주소, 600글자보다 긴 글자, b64u 가 틀린 것은 null(무시).
/// 카드 내용 검사(서명 등)는 [parseCard] 가 한다.
Uint8List? cardBytesFromAddress(String text, String webBase) {
  if (text.isEmpty || text.length > cardAddressMaxLength) return null;
  final String encoded;
  if (text.startsWith(appLinkPrefix)) {
    encoded = text.substring(appLinkPrefix.length);
  } else {
    // 설정의 웹 주소 + `/i/#` 와 글자 그대로 같아야 한다. 뒤는 b64u 글자만 허용되므로
    // 다른 호스트·경로·쿼리·사용자 정보·대소문자·퍼센트 인코딩 변형은 모두 걸러진다.
    final prefix = '${_normalizedBase(webBase)}/i/#';
    if (!text.startsWith(prefix)) return null;
    encoded = text.substring(prefix.length);
  }
  final Uint8List bytes;
  try {
    bytes = b64uDecode(encoded);
  } on CryptoFailure {
    return null;
  }
  if (bytes.length < cardMinLength || bytes.length > cardMaxLength) {
    return null;
  }
  return bytes;
}
