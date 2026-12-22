// 봉인을 푼 안쪽(inner) 형식 (PROTOCOL 7장).
//
//   ver 1 (0x01) | type 1 (0x01 보통, 0x02 시작) | sender_id 16
//   -- type 0x02 일 때만 --
//   sender_sign_pub 32 | sender_dh_pub 32 | ek_pub 32 | opk_id 16 | hello_sig 64
//   -- 공통 --
//   header 40 (ratchet HEADER) | ct ≥16 (암호문 || 태그)
//
// inner 전체 길이는 256의 배수이고 512 이상이어야 한다(패딩, PROTOCOL 7장 — S13). 아니면 거부.

import 'dart:typed_data';

import 'bytes.dart';
import 'crypto_failure.dart';
import 'padding.dart';
import 'primitives.dart';
import 'ratchet.dart';

/// inner 판 번호.
const int innerVersion = 0x01;

/// type 값.
const int innerTypeNormal = 0x01;
const int innerTypePrekey = 0x02;

/// type 0x02 에만 있는 부분의 길이(32+32+32+16+64).
const int prekeyPartLength = 176;

/// inner 에서 평문을 뺀 나머지 길이(머리 18 + 헤더 40 + 태그 16, prekey 면 +176).
int innerOverhead({required bool prekey}) =>
    1 +
    1 +
    16 +
    (prekey ? prekeyPartLength : 0) +
    ratchetHeaderLength +
    aeadTagLength;

/// type 0x02 의 시작 정보(I 가 답을 받기 전까지 모든 봉투에 같은 값을 넣는다).
final class PrekeyPart {
  PrekeyPart({
    required List<int> senderSignPub,
    required List<int> senderDhPub,
    required List<int> ekPub,
    required List<int> opkId,
    required List<int> helloSig,
  }) : senderSignPub = Uint8List.fromList(senderSignPub).asUnmodifiableView(),
       senderDhPub = Uint8List.fromList(senderDhPub).asUnmodifiableView(),
       ekPub = Uint8List.fromList(ekPub).asUnmodifiableView(),
       opkId = Uint8List.fromList(opkId).asUnmodifiableView(),
       helloSig = Uint8List.fromList(helloSig).asUnmodifiableView() {
    if (this.senderSignPub.length != 32 ||
        this.senderDhPub.length != 32 ||
        this.ekPub.length != 32 ||
        this.opkId.length != 16 ||
        this.helloSig.length != 64) {
      throw const CryptoFailure('bad_inner');
    }
  }

  factory PrekeyPart.parse(List<int> bytes) {
    if (bytes.length != prekeyPartLength) {
      throw const CryptoFailure('bad_inner');
    }
    final r = ByteReader(Uint8List.fromList(bytes));
    return PrekeyPart(
      senderSignPub: r.take(32),
      senderDhPub: r.take(32),
      ekPub: r.take(32),
      opkId: r.take(16),
      helloSig: r.take(64),
    );
  }

  final Uint8List senderSignPub;
  final Uint8List senderDhPub;
  final Uint8List ekPub;
  final Uint8List opkId;
  final Uint8List helloSig;

  Uint8List encode() =>
      concatBytes([senderSignPub, senderDhPub, ekPub, opkId, helloSig]);
}

/// 해석한 inner.
final class Inner {
  Inner({
    required List<int> senderId,
    required this.prekey,
    required this.header,
    required List<int> ciphertext,
  }) : senderId = Uint8List.fromList(senderId).asUnmodifiableView(),
       ciphertext = Uint8List.fromList(ciphertext).asUnmodifiableView() {
    if (this.senderId.length != 16 || this.ciphertext.length < aeadTagLength) {
      throw const CryptoFailure('bad_inner');
    }
  }

  /// 보낸 기기 ID 16바이트.
  final Uint8List senderId;

  /// type 0x02 면 시작 정보, 0x01 이면 null.
  final PrekeyPart? prekey;

  final RatchetHeader header;

  /// 암호문 || 태그.
  final Uint8List ciphertext;

  /// type 값.
  int get type => prekey == null ? innerTypeNormal : innerTypePrekey;

  /// 바이트로. 길이가 256의 배수가 아니거나 512 미만이면(패딩을 잘못 붙였으면) [CryptoFailure].
  Uint8List encode() {
    final out = concatBytes([
      [innerVersion, type],
      senderId,
      if (prekey != null) prekey!.encode(),
      header.encode(),
      ciphertext,
    ]);
    if (out.length % paddingBlock != 0 || out.length < minInnerLength) {
      throw const CryptoFailure('bad_inner');
    }
    return out;
  }

  /// 바이트를 해석한다. 틀리면(길이가 256 배수가 아니거나 512 미만 포함) [CryptoFailure]('bad_inner').
  static Inner parse(List<int> bytes) {
    if (bytes.length < minInnerLength || bytes.length % paddingBlock != 0) {
      throw const CryptoFailure('bad_inner');
    }
    try {
      final r = ByteReader(Uint8List.fromList(bytes));
      if (r.u8() != innerVersion) throw const CryptoFailure('bad_inner');
      final type = r.u8();
      if (type != innerTypeNormal && type != innerTypePrekey) {
        throw const CryptoFailure('bad_inner');
      }
      final senderId = r.take(16);
      final prekey = type == innerTypePrekey
          ? PrekeyPart.parse(r.take(prekeyPartLength))
          : null;
      final header = RatchetHeader.parse(r.take(ratchetHeaderLength));
      final ct = r.rest();
      return Inner(
        senderId: senderId,
        prekey: prekey,
        header: header,
        ciphertext: ct,
      );
    } on CryptoFailure {
      throw const CryptoFailure('bad_inner');
    }
  }
}
