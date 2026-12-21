// Double Ratchet (PROTOCOL 6.3). Signal 명세의 알고리즘을 그대로 옮기고 KDF 를 아래로 고정했다.
//
//   KDF_RK(rk, dh_out) = HKDF(ikm = dh_out, salt = rk, info = "CONTACT-v1 root", L = 64)
//                        → 새 rk = [0:32], 체인 열쇠 ck = [32:64]
//   KDF_CK(ck)         = mk = HMAC-SHA256(ck, 0x01), ck' = HMAC-SHA256(ck, 0x02)
//   ENCRYPT(mk, pt, ad): okm = HKDF(ikm = mk, salt = 0x00×32, info = "CONTACT-v1 msgkeys", L = 56)
//                        key = okm[0:32], nonce = okm[32:56], XChaCha20-Poly1305
//   HEADER = dh_pub(32) || pn(u32) || n(u32)   (40바이트), 메시지 AD = 세션 AD || HEADER
//
// ■ 순수 함수: [ratchetEncrypt]·[ratchetDecrypt] 는 입력 상태를 절대 바꾸지 않고 새 상태를
//   돌려준다. 같은 체인 상태로 두 번 암호화하면 같은 mk(→ 같은 key·nonce)를 다시 쓰게 되어
//   내용과 인증이 깨진다. 그래서 부르는 쪽(S3)은 새 상태와 보낼 봉투를 한 트랜잭션으로 저장한
//   뒤에만 보내고, 다시 보낼 때는 저장한 바이트를 그대로 보낸다(PROTOCOL 6.3·11장).
//   복호화도 복사본 위에서 하므로 실패하면 아무것도 바뀌지 않는다.
// ■ 시각은 인자(ms)로만 받는다(Clock 주입). 건너뛴 열쇠의 저장 시각에 쓴다.
// ■ 건너뛴 열쇠 한도(PROTOCOL 6.3, MAX_SKIP = 1000):
//   1) 지금 체인(헤더 dh = DHr): `n − Nr > 1000` 이면 그 메시지를 버린다.
//   2) 새 DH 단계: 옛 체인의 남은 열쇠(Nr..pn−1)는 `pn − Nr ≤ 1000` 일 때만 만든다. 넘으면
//      옛 체인 열쇠를 만들지 않고 버린 채 진행한다. 새 체인에서 `n > 1000` 이면 버린다.
//   3) 저장된 건너뛴 열쇠 합계가 1,000개를 넘으면 가장 먼저 저장한 것부터 지운다.
//   건너뛴 열쇠는 저장한 때부터 7일 뒤 지운다(복호화 때와 [pruneSkipped] 양쪽).
// ■ 비밀 값 지우기는 최선 노력이다(Dart GC 가 만든 복사본까지는 못 지움). 상태 객체는 만들 때
//   비밀 값을 모두 새로 복사해 두므로, 부르는 쪽은 저장을 마친 옛 상태에 [RatchetState.destroy]
//   를 불러도 새 상태에 영향이 없다.

import 'dart:convert';
import 'dart:typed_data';

import 'bytes.dart';
import 'crypto_failure.dart';
import 'primitives.dart';

/// 한 번에 건너뛸 수 있는 메시지 수.
const int maxSkip = 1000;

/// 세션당 저장하는 건너뛴 열쇠 최대 개수.
const int maxSkippedKeys = 1000;

/// 건너뛴 열쇠 보관 기간(7일, ms).
const int skippedKeyLifetimeMs = 7 * 24 * 60 * 60 * 1000;

/// 헤더 길이.
const int ratchetHeaderLength = 40;

/// 상태 직렬화 판 번호.
const int ratchetStateVersion = 0x01;

final Uint8List _rootInfo = ascii.encode('CONTACT-v1 root');
final Uint8List _msgKeysInfo = ascii.encode('CONTACT-v1 msgkeys');

/// ratchet 메시지 헤더: `dh_pub(32) || pn(u32) || n(u32)`.
final class RatchetHeader {
  RatchetHeader({required List<int> dhPub, required this.pn, required this.n})
    : dhPub = Uint8List.fromList(dhPub).asUnmodifiableView() {
    if (this.dhPub.length != 32 ||
        pn < 0 ||
        pn > maxU32 ||
        n < 0 ||
        n > maxU32) {
      throw const CryptoFailure('bad_header');
    }
  }

  /// 40바이트를 해석한다. 길이가 틀리면 [CryptoFailure]('bad_header').
  factory RatchetHeader.parse(List<int> bytes) {
    if (bytes.length != ratchetHeaderLength) {
      throw const CryptoFailure('bad_header');
    }
    final r = ByteReader(Uint8List.fromList(bytes));
    return RatchetHeader(dhPub: r.take(32), pn: r.u32(), n: r.u32());
  }

  final Uint8List dhPub;
  final int pn;
  final int n;

  /// 40바이트로.
  Uint8List encode() => concatBytes([dhPub, u32be(pn), u32be(n)]);
}

/// 저장해 둔 건너뛴 메시지 열쇠. 이름은 (헤더 dh_pub, n).
final class SkippedKey {
  SkippedKey._(List<int> dhPub, this.n, SecretBytes mk, this.storedAtMs)
    : dhPub = Uint8List.fromList(dhPub).asUnmodifiableView(),
      mk = mk.copy();

  final Uint8List dhPub;
  final int n;
  final SecretBytes mk;

  /// 저장한 시각(ms, 주입한 Clock).
  final int storedAtMs;

  SkippedKey _copy() => SkippedKey._(dhPub, n, mk, storedAtMs);

  bool _matches(List<int> dh, int number) =>
      n == number && bytesEqual(dhPub, dh);

  @override
  String toString() => 'SkippedKey(…)';
}

/// Double Ratchet 상태(값 객체). 만들 때 비밀 값을 모두 복사해 두며, 스스로 바뀌지 않는다.
final class RatchetState {
  RatchetState._({
    required DhKeyPair dhs,
    required List<int>? dhr,
    required SecretBytes rk,
    required SecretBytes? cks,
    required SecretBytes? ckr,
    required this.ns,
    required this.nr,
    required this.pn,
    required List<SkippedKey> skipped,
  }) : dhs = dhs.copy(),
       dhr = dhr == null ? null : Uint8List.fromList(dhr).asUnmodifiableView(),
       rk = rk.copy(),
       cks = cks?.copy(),
       ckr = ckr?.copy(),
       skipped = List.unmodifiable(skipped.map((k) => k._copy()));

  /// 내 지금 ratchet 열쇠쌍(DHs).
  final DhKeyPair dhs;

  /// 상대의 지금 ratchet 공개 열쇠(DHr). R 은 첫 메시지를 받기 전까지 없음.
  final Uint8List? dhr;

  /// 루트 열쇠(RK).
  final SecretBytes rk;

  /// 보내는 체인 열쇠(CKs). R 은 첫 메시지를 받기 전까지 없음.
  final SecretBytes? cks;

  /// 받는 체인 열쇠(CKr).
  final SecretBytes? ckr;

  /// 보낸 메시지 번호(Ns), 받은 메시지 번호(Nr), 앞 보내는 체인 길이(PN).
  final int ns;
  final int nr;
  final int pn;

  /// 건너뛴 열쇠들(먼저 저장한 것이 앞).
  final List<SkippedKey> skipped;

  /// 이 세션으로 더 보낼 수 있는지(Ns 넘침 방지, PROTOCOL 6.3).
  bool get canSend => cks != null && ns < maxU32;

  /// 비밀 값을 모두 0으로 덮는다(최선 노력). 저장을 마친 옛 상태에 부른다.
  void destroy() {
    dhs.destroy();
    rk.destroy();
    cks?.destroy();
    ckr?.destroy();
    for (final k in skipped) {
      k.mk.destroy();
    }
  }

  // ------------------------------------------------------------ 직렬화
  //
  // ver 1 | flags 1 (bit0 DHr, bit1 CKs, bit2 CKr) | dhs_priv 32 | dhs_pub 32 | [dhr 32] | rk 32
  // | [cks 32] | [ckr 32] | ns 4 | nr 4 | pn 4 | 개수 u16 | 개수 × (dh 32 | n 4 | mk 32 | 시각 8)

  /// 저장용 바이트(비밀 값을 담고 있으므로 S3 가 `db_key` 로 암호화해 저장한다).
  Uint8List toBytes() {
    final flags =
        (dhr != null ? 1 : 0) | (cks != null ? 2 : 0) | (ckr != null ? 4 : 0);
    final parts = <List<int>>[
      [ratchetStateVersion, flags],
      dhs.privateKey.bytes,
      dhs.publicKey,
      ?dhr,
      rk.bytes,
      ?cks?.bytes,
      ?ckr?.bytes,
      u32be(ns),
      u32be(nr),
      u32be(pn),
      [skipped.length >> 8, skipped.length & 0xFF],
    ];
    for (final k in skipped) {
      parts
        ..add(k.dhPub)
        ..add(u32be(k.n))
        ..add(k.mk.bytes)
        ..add(u64be(k.storedAtMs));
    }
    return concatBytes(parts);
  }

  /// [toBytes] 결과를 되살린다. 판·flags 조합·길이·개수·중복이 틀리면 [CryptoFailure]('bad_state').
  /// DHs 공개 열쇠가 비밀 열쇠와 맞는지는 비동기라 [restoreRatchetState] 가 본다.
  static RatchetState fromBytes(List<int> bytes) {
    // 가장 긴 상태: 2 + 64 + 32×4 + 12 + 2 + 1000×76.
    if (bytes.length > 2 + 64 + 128 + 12 + 2 + maxSkippedKeys * 76) {
      throw const CryptoFailure('bad_state');
    }
    try {
      final r = ByteReader(Uint8List.fromList(bytes));
      if (r.u8() != ratchetStateVersion) throw const CryptoFailure('bad_state');
      final flags = r.u8();
      // 가능한 조합은 셋뿐이다: 0 = R 이 첫 메시지를 받기 전(체인 없음), 3 = I 가 답을 받기 전
      // (DHr = R.opk_pub, CKs), 7 = 양쪽 체인 모두. 그 밖(예: CKr 있는데 DHr 없음)은 거부.
      if (flags != 0 && flags != 3 && flags != 7) {
        throw const CryptoFailure('bad_state');
      }
      final dhsPriv = SecretBytes.adopt(r.take(32));
      final dhsPub = r.take(32);
      final dhr = flags & 1 != 0 ? r.take(32) : null;
      final rk = SecretBytes.adopt(r.take(32));
      final cks = flags & 2 != 0 ? SecretBytes.adopt(r.take(32)) : null;
      final ckr = flags & 4 != 0 ? SecretBytes.adopt(r.take(32)) : null;
      final ns = r.u32();
      final nr = r.u32();
      final pn = r.u32();
      final count = r.u16();
      if (count > maxSkippedKeys) throw const CryptoFailure('bad_state');
      final skipped = <SkippedKey>[];
      final seen = <String>{};
      for (var i = 0; i < count; i++) {
        final dh = r.take(32);
        final n = r.u32();
        final mk = SecretBytes.adopt(r.take(32));
        final at = r.u64();
        if (!seen.add('${base64.encode(dh)}:$n')) {
          throw const CryptoFailure('bad_state');
        }
        skipped.add(SkippedKey._(dh, n, mk, at));
        mk.destroy();
      }
      r.expectEnd();
      // 체인이 하나도 없는 R 의 처음 상태는 번호·건너뛴 열쇠도 없어야 한다.
      if (flags == 0 && (ns != 0 || nr != 0 || pn != 0 || count != 0)) {
        throw const CryptoFailure('bad_state');
      }
      final state = RatchetState._(
        dhs: DhKeyPair.unchecked(dhsPriv, dhsPub),
        dhr: dhr,
        rk: rk,
        cks: cks,
        ckr: ckr,
        ns: ns,
        nr: nr,
        pn: pn,
        skipped: skipped,
      );
      dhsPriv.destroy();
      rk.destroy();
      cks?.destroy();
      ckr?.destroy();
      return state;
    } on CryptoFailure {
      throw const CryptoFailure('bad_state');
    }
  }

  @override
  String toString() => 'RatchetState(ns: $ns, nr: $nr, pn: $pn, …)';
}

/// 저장해 둔 상태를 되살리고 서로 맞는지까지 확인한다(S3 가 DB 에서 읽을 때 쓴다):
/// [RatchetState.fromBytes] 의 검사 + [checkRatchetKeys]. 틀리면 [CryptoFailure]('bad_state').
Future<RatchetState> restoreRatchetState(List<int> bytes) async {
  final state = RatchetState.fromBytes(bytes);
  try {
    await checkRatchetKeys(state);
  } on CryptoFailure {
    state.destroy();
    rethrow;
  }
  return state;
}

/// DHs 공개 열쇠를 비밀 열쇠로 다시 계산해 같은지 본다. 틀리면 [CryptoFailure]('bad_state').
Future<void> checkRatchetKeys(RatchetState state) async {
  final DhKeyPair again;
  try {
    again = await x25519KeyPairFromPrivate(state.dhs.privateKey.bytes);
  } on CryptoFailure {
    throw const CryptoFailure('bad_state');
  }
  final same = bytesEqual(again.publicKey, state.dhs.publicKey);
  again.destroy();
  if (!same) throw const CryptoFailure('bad_state');
}

// ---------------------------------------------------------------- KDF

/// KDF_RK: (새 rk, 체인 열쇠 ck).
Future<(SecretBytes, SecretBytes)> kdfRk(
  SecretBytes rk,
  SecretBytes dhOut,
) async {
  final okm = await hkdfSha256(
    ikm: dhOut.bytes,
    salt: rk.bytes,
    info: _rootInfo,
    length: 64,
  );
  final b = okm.bytes;
  final out = (SecretBytes(b.sublist(0, 32)), SecretBytes(b.sublist(32, 64)));
  okm.destroy();
  return out;
}

/// KDF_CK: (mk, 다음 ck). 내부용이지만 테스트도 쓴다.
Future<(SecretBytes, SecretBytes)> kdfCk(SecretBytes ck) async {
  final mk = await hmacSha256(ck.bytes, const [0x01]);
  final next = await hmacSha256(ck.bytes, const [0x02]);
  return (SecretBytes.adopt(mk), SecretBytes.adopt(next));
}

/// mk 에서 (key 32, nonce 24)를 펼친다. 내부용이지만 테스트도 쓴다.
Future<(SecretBytes, Uint8List)> messageKeyAndNonce(SecretBytes mk) async {
  final okm = await hkdfSha256(
    ikm: mk.bytes,
    salt: Uint8List(32),
    info: _msgKeysInfo,
    length: 56,
  );
  final b = okm.bytes;
  final out = (
    SecretBytes(b.sublist(0, 32)),
    Uint8List.fromList(b.sublist(32)),
  );
  okm.destroy();
  return out;
}

Future<Uint8List> _encryptWithMk(
  SecretBytes mk,
  List<int> pt,
  List<int> ad,
) async {
  final (key, nonce) = await messageKeyAndNonce(mk);
  try {
    return await xchachaEncrypt(
      key: key.bytes,
      nonce: nonce,
      plaintext: pt,
      aad: ad,
    );
  } finally {
    key.destroy();
    wipe(nonce);
  }
}

Future<Uint8List> _decryptWithMk(
  SecretBytes mk,
  List<int> ct,
  List<int> ad,
) async {
  final (key, nonce) = await messageKeyAndNonce(mk);
  try {
    return await xchachaDecrypt(
      key: key.bytes,
      nonce: nonce,
      ciphertext: ct,
      aad: ad,
    );
  } finally {
    key.destroy();
    wipe(nonce);
  }
}

// ---------------------------------------------------------------- 초기화 (PROTOCOL 6.3)

/// I 쪽 초기화: `DHs = 새 열쇠`, `DHr = R.opk_pub`, `(RK, CKs) = KDF_RK(SK, X25519(DHs, DHr))`.
/// DHs 는 늘 새로 만든다(바깥에서 넣을 수 없음 — 같은 열쇠를 다시 쓰지 않게).
Future<RatchetState> ratchetInitInitiator({
  required SecretBytes sk,
  required List<int> responderOpkPub,
}) async {
  final mine = await x25519NewKeyPair();
  SecretBytes? dh;
  SecretBytes? rk;
  SecretBytes? cks;
  try {
    dh = await x25519(mine.privateKey, responderOpkPub);
    (rk, cks) = await kdfRk(sk, dh);
    return RatchetState._(
      dhs: mine,
      dhr: responderOpkPub,
      rk: rk,
      cks: cks,
      ckr: null,
      ns: 0,
      nr: 0,
      pn: 0,
      skipped: const [],
    );
  } finally {
    // 상태 객체는 값을 복사해 두므로 여기 것은 성공·실패 모두 지운다.
    mine.destroy();
    dh?.destroy();
    rk?.destroy();
    cks?.destroy();
  }
}

/// R 쪽 초기화: `DHs = opk 열쇠쌍`, `RK = SK`, 체인 없음.
RatchetState ratchetInitResponder({
  required SecretBytes sk,
  required DhKeyPair opk,
}) {
  return RatchetState._(
    dhs: opk,
    dhr: null,
    rk: sk,
    cks: null,
    ckr: null,
    ns: 0,
    nr: 0,
    pn: 0,
    skipped: const [],
  );
}

// ---------------------------------------------------------------- 암호화·복호화

/// 암호화 결과.
final class RatchetEncryptResult {
  const RatchetEncryptResult(this.state, this.header, this.ciphertext);

  /// 새 상태(보낼 봉투와 한 트랜잭션으로 저장한 뒤에만 보낸다).
  final RatchetState state;
  final RatchetHeader header;

  /// 암호문 || 태그16.
  final Uint8List ciphertext;
}

/// 복호화 결과.
final class RatchetDecryptResult {
  const RatchetDecryptResult(this.state, this.plaintext);

  final RatchetState state;
  final Uint8List plaintext;
}

/// 7일 지난 건너뛴 열쇠를 뺀 새 상태(S3 만료 엔진용). 입력 상태는 바꾸지 않는다.
RatchetState pruneSkipped(RatchetState state, int nowMs) {
  return _with(state, skipped: _fresh(state.skipped, nowMs));
}

List<SkippedKey> _fresh(List<SkippedKey> keys, int nowMs) => [
  for (final k in keys)
    if (nowMs - k.storedAtMs < skippedKeyLifetimeMs) k,
];

RatchetState _with(
  RatchetState s, {
  DhKeyPair? dhs,
  List<int>? dhr,
  SecretBytes? rk,
  SecretBytes? cks,
  SecretBytes? ckr,
  int? ns,
  int? nr,
  int? pn,
  List<SkippedKey>? skipped,
}) {
  return RatchetState._(
    dhs: dhs ?? s.dhs,
    dhr: dhr ?? s.dhr,
    rk: rk ?? s.rk,
    cks: cks ?? s.cks,
    ckr: ckr ?? s.ckr,
    ns: ns ?? s.ns,
    nr: nr ?? s.nr,
    pn: pn ?? s.pn,
    skipped: skipped ?? s.skipped,
  );
}

/// 메시지 하나를 암호화한다. 입력 [state] 는 바꾸지 않고 새 상태를 돌려준다.
/// [ad] 는 세션 AD(6.2). 메시지 AD = ad || HEADER.
/// 보내는 체인이 없거나 Ns 가 끝에 닿았으면 [CryptoFailure]('cannot_send').
Future<RatchetEncryptResult> ratchetEncrypt(
  RatchetState state,
  List<int> plaintext,
  List<int> ad,
  int nowMs,
) async {
  final cks = state.cks;
  if (cks == null || !state.canSend) {
    throw const CryptoFailure('cannot_send');
  }
  final (mk, nextCk) = await kdfCk(cks);
  final header = RatchetHeader(
    dhPub: state.dhs.publicKey,
    pn: state.pn,
    n: state.ns,
  );
  try {
    final ct = await _encryptWithMk(
      mk,
      plaintext,
      concatBytes([ad, header.encode()]),
    );
    final next = _with(
      state,
      cks: nextCk,
      ns: state.ns + 1,
      skipped: _fresh(state.skipped, nowMs),
    );
    return RatchetEncryptResult(next, header, ct);
  } finally {
    mk.destroy();
    nextCk.destroy();
  }
}

/// [ck] 체인에서 [from]..[until]−1 번 열쇠를 만들어 건너뛴 열쇠로 돌려준다.
/// 돌려주는 ck 는 [until] 번 위치의 체인 열쇠.
Future<(SecretBytes, List<SkippedKey>)> _skip(
  SecretBytes ck,
  List<int> dh,
  int from,
  int until,
  int nowMs,
) async {
  var chain = ck.copy();
  final keys = <SkippedKey>[];
  for (var i = from; i < until; i++) {
    final (mk, next) = await kdfCk(chain);
    keys.add(SkippedKey._(dh, i, mk, nowMs));
    mk.destroy();
    chain.destroy();
    chain = next;
  }
  return (chain, keys);
}

/// 메시지 하나를 복호화한다. 입력 [state] 는 바꾸지 않고, 성공했을 때만 새 상태를 돌려준다.
/// 실패(태그·형식·한도·0 결과·다시 온 메시지)는 모두 [CryptoFailure] 이고, 이때 쓸 상태는
/// 여전히 입력 [state] 다(옛 체인을 버리거나 열쇠를 밀어내지 않음).
Future<RatchetDecryptResult> ratchetDecrypt(
  RatchetState state,
  RatchetHeader header,
  List<int> ciphertext,
  List<int> ad,
  int nowMs,
) async {
  final msgAd = concatBytes([ad, header.encode()]);
  var skipped = _fresh(state.skipped, nowMs);

  // 1) 건너뛴 열쇠 중에 있으면 그것으로 연다(그 열쇠는 지운다).
  for (var i = 0; i < skipped.length; i++) {
    final k = skipped[i];
    if (k._matches(header.dhPub, header.n)) {
      final pt = await _decryptWithMk(k.mk, ciphertext, msgAd);
      final rest = [...skipped]..removeAt(i);
      return RatchetDecryptResult(_with(state, skipped: rest), pt);
    }
  }

  if (header.n == maxU32) {
    throw const CryptoFailure('limit');
  }

  // 아래에서 새로 만드는 비밀 값은 모두 이 함수의 것(입력 상태와 나누지 않음).
  final temps = <SecretBytes>[];
  final tempPairs = <DhKeyPair>[];
  final added = <SkippedKey>[];
  try {
    var dhs = state.dhs;
    var dhr = state.dhr;
    var rk = state.rk;
    var cks = state.cks;
    var ckr = state.ckr;
    var ns = state.ns;
    var nr = state.nr;
    var pn = state.pn;

    if (dhr == null || !bytesEqual(header.dhPub, dhr)) {
      // 2) 새 DH 단계.
      if (ckr != null && dhr != null && header.pn > nr) {
        if (header.pn - nr <= maxSkip) {
          final (c, keys) = await _skip(ckr, dhr, nr, header.pn, nowMs);
          temps.add(c);
          added.addAll(keys);
        }
        // pn − Nr > 1000 이면 옛 체인 열쇠를 만들지 않고 버린 채 진행(PROTOCOL 6.3).
      }
      if (header.n > maxSkip) {
        throw const CryptoFailure('limit');
      }
      pn = ns;
      ns = 0;
      nr = 0;
      dhr = header.dhPub;
      final dh1 = await x25519(dhs.privateKey, dhr);
      temps.add(dh1);
      final (rk1, ckr1) = await kdfRk(rk, dh1);
      temps.addAll([rk1, ckr1]);
      final newDhs = await x25519NewKeyPair();
      tempPairs.add(newDhs);
      final dh2 = await x25519(newDhs.privateKey, dhr);
      temps.add(dh2);
      final (rk2, cks2) = await kdfRk(rk1, dh2);
      temps.addAll([rk2, cks2]);
      dhs = newDhs;
      rk = rk2;
      ckr = ckr1;
      cks = cks2;
    } else {
      // 3) 지금 체인.
      if (ckr == null || header.n < nr) {
        // 이미 받은(또는 받을 수 없는) 번호: 다시 온 메시지.
        throw const CryptoFailure('replay');
      }
      if (header.n - nr > maxSkip) {
        throw const CryptoFailure('limit');
      }
    }

    // 지금 받는 체인에서 nr..n−1 을 건너뛴 열쇠로 저장.
    final (c, keys) = await _skip(ckr, dhr, nr, header.n, nowMs);
    temps.add(c);
    added.addAll(keys);
    final (mk, nextCkr) = await kdfCk(c);
    temps.addAll([mk, nextCkr]);

    final pt = await _decryptWithMk(mk, ciphertext, msgAd);

    // 성공: 새로 저장한 열쇠를 더하고, 1,000개를 넘으면 가장 오래된 것부터 지운다.
    skipped = [...skipped, ...added];
    if (skipped.length > maxSkippedKeys) {
      skipped = skipped.sublist(skipped.length - maxSkippedKeys);
    }
    final next = RatchetState._(
      dhs: dhs,
      dhr: dhr,
      rk: rk,
      cks: cks,
      ckr: nextCkr,
      ns: ns,
      nr: header.n + 1,
      pn: pn,
      skipped: skipped,
    );
    return RatchetDecryptResult(next, pt);
  } finally {
    for (final k in added) {
      k.mk.destroy();
    }
    for (final t in temps) {
      t.destroy();
    }
    for (final p in tempPairs) {
      p.destroy();
    }
  }
}
