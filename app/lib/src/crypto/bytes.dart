// 바이트를 다루는 작은 도우미 모음(PROTOCOL 1장).
//
// - 정수는 빅엔디언(u32 = 4바이트, u64 = 8바이트).
// - 비밀 값 비교는 일정 시간 비교(내용에 따라 걸리는 시간이 달라지지 않게).
// - 비밀 값 지우기는 "최선 노력"이다: Dart 는 메모리를 스스로 옮기고(GC) 복사본을 만들 수
//   있어서, 우리가 가진 배열을 0으로 덮어도 다른 곳에 남은 복사본까지는 지우지 못한다.

import 'dart:typed_data';

import 'crypto_failure.dart';

/// u32 의 가장 큰 값(2^32 − 1).
const int maxU32 = 0xFFFFFFFF;

/// [value] 를 4바이트 빅엔디언으로 바꾼다. 0..2^32−1 만 받는다.
Uint8List u32be(int value) {
  if (value < 0 || value > maxU32) {
    throw ArgumentError.value(value, 'value', 'u32 범위 밖');
  }
  final out = Uint8List(4);
  ByteData.sublistView(out).setUint32(0, value, Endian.big);
  return out;
}

/// [value] 를 8바이트 빅엔디언으로 바꾼다. 0 이상만 받는다.
Uint8List u64be(int value) {
  if (value < 0) {
    throw ArgumentError.value(value, 'value', '음수는 안 됨');
  }
  final out = Uint8List(8);
  ByteData.sublistView(out).setUint64(0, value, Endian.big);
  return out;
}

/// 여러 바이트 덩어리를 차례로 이어 붙인다(PROTOCOL 1장의 `||`).
Uint8List concatBytes(List<List<int>> parts) {
  var total = 0;
  for (final p in parts) {
    total += p.length;
  }
  final out = Uint8List(total);
  var offset = 0;
  for (final p in parts) {
    out.setAll(offset, p);
    offset += p.length;
  }
  return out;
}

/// 두 바이트 배열이 같은지 일정 시간으로 비교한다(길이 고정 XOR 누적, PROTOCOL 1장).
/// 길이가 다르면 바로 false(길이는 비밀이 아니다).
bool constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) {
    return false;
  }
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= (a[i] ^ b[i]) & 0xFF;
  }
  return diff == 0;
}

/// 공개 값(비밀이 아닌 바이트)이 같은지 비교한다.
bool bytesEqual(List<int> a, List<int> b) => constantTimeEquals(a, b);

/// 바이트 배열을 사전 순으로 비교한다(작으면 음수). device_id 크기 비교에 쓴다(PROTOCOL 7·10·12장).
int compareBytes(List<int> a, List<int> b) {
  final n = a.length < b.length ? a.length : b.length;
  for (var i = 0; i < n; i++) {
    final d = a[i] - b[i];
    if (d != 0) {
      return d;
    }
  }
  return a.length - b.length;
}

/// 배열을 0으로 덮어 지운다. "최선 노력"(파일 머리 설명 참고).
void wipe(Uint8List bytes) {
  bytes.fillRange(0, bytes.length, 0);
}

/// 32바이트가 모두 0인지 일정 시간으로 본다(X25519 0 결과 검사, PROTOCOL 6.1).
bool isAllZero(List<int> bytes) {
  var acc = 0;
  for (final b in bytes) {
    acc |= b;
  }
  return acc == 0;
}

/// 비밀 바이트(열쇠·토큰 등)를 담는 상자.
///
/// - `toString()` 은 내용 대신 `SecretBytes(…32 bytes)` 만 보여 준다(로그에 새지 않게).
/// - 만들 때 받은 배열을 복사해 두므로 밖에서 원본을 바꿔도 영향이 없다.
/// - [bytes] 는 읽기 전용 보기를 돌려준다(실수로 고치지 못하게).
/// - [destroy] 는 내부 배열을 0으로 덮는다. 최선 노력이며 GC 복사본까지는 못 지운다.
final class SecretBytes {
  /// [source] 를 복사해 담는다.
  SecretBytes(List<int> source) : _bytes = Uint8List.fromList(source);

  /// 이미 새로 만든 배열을 복사 없이 넘겨받는다(넘긴 쪽은 그 배열을 더 쓰지 않아야 함).
  SecretBytes.adopt(Uint8List owned) : _bytes = owned;

  final Uint8List _bytes;

  /// 읽기 전용 보기.
  Uint8List get bytes => _bytes.asUnmodifiableView();

  /// 길이(바이트).
  int get length => _bytes.length;

  /// 새로 복사한 상자.
  SecretBytes copy() => SecretBytes(_bytes);

  /// 수정 가능한 새 복사본 배열(원시 연산에 넘길 때). 쓰고 나서 [wipe] 하는 것이 좋다.
  Uint8List copyBytes() => Uint8List.fromList(_bytes);

  /// 내용을 0으로 덮는다(최선 노력).
  void destroy() => wipe(_bytes);

  /// 일정 시간 비교.
  bool equals(SecretBytes other) => constantTimeEquals(_bytes, other._bytes);

  @override
  String toString() => 'SecretBytes(…${_bytes.length} bytes)';
}

/// 바이트를 앞에서부터 차례로 읽는 도우미. 모자라면 [CryptoFailure]('bad_format').
final class ByteReader {
  ByteReader(this._data);

  final Uint8List _data;
  int _offset = 0;

  /// 남은 바이트 수.
  int get remaining => _data.length - _offset;

  /// [n] 바이트를 복사해 읽는다.
  Uint8List take(int n) {
    if (n < 0 || n > remaining) {
      throw const CryptoFailure('bad_format');
    }
    final out = Uint8List.fromList(
      Uint8List.sublistView(_data, _offset, _offset + n),
    );
    _offset += n;
    return out;
  }

  /// 1바이트.
  int u8() {
    if (remaining < 1) {
      throw const CryptoFailure('bad_format');
    }
    return _data[_offset++];
  }

  /// u16 빅엔디언.
  int u16() {
    final b = take(2);
    return (b[0] << 8) | b[1];
  }

  /// u32 빅엔디언.
  int u32() {
    final b = take(4);
    return ByteData.sublistView(b).getUint32(0, Endian.big);
  }

  /// u64 빅엔디언. 맨 위 비트가 1이면(Dart int 로 음수가 되면) 형식 오류.
  int u64() {
    final b = take(8);
    if (b[0] & 0x80 != 0) {
      throw const CryptoFailure('bad_format');
    }
    return ByteData.sublistView(b).getUint64(0, Endian.big);
  }

  /// 남은 것을 모두 읽는다.
  Uint8List rest() => take(remaining);

  /// 다 읽었는지 확인한다. 남은 바이트가 있으면 형식 오류.
  void expectEnd() {
    if (remaining != 0) {
      throw const CryptoFailure('bad_format');
    }
  }
}
