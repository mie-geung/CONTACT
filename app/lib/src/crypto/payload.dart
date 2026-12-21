// 앱 사이 메시지(payload JSON) 모델과 검사 (PROTOCOL 8장, 14장).
//
// - 키 순서와 상관없이 해석하고, 모르는 필드는 무시한다(앞으로 판 올림 대비, PROTOCOL 1장).
// - 필수 필드가 없거나 형식이 틀리면 [CryptoFailure]('bad_payload') → 부르는 쪽은 버리고 ack.
// - JSON 바이트는 20KiB(20,480바이트)까지(패딩 전).
// - 이름 규칙(8장): NFC → 금지 문자 제거 → 앞뒤 공백 제거 → 다시 NFC. 받는 쪽은
//   `정리(name) == name` 이고 1~30 코드 포인트, UTF-8 120바이트 이하이고 보이는 글자가
//   하나 이상일 때만 받는다.
//
// 만들 때도 같은 검사를 거친다([Payload.encode] 가 자기 결과를 다시 해석해 본다).
// 그래서 규칙에 어긋난 메시지는 보내지도 못한다.

import 'dart:convert';
import 'dart:typed_data';

import 'package:unorm_dart/unorm_dart.dart' as unorm;

import 'b64u.dart';
import 'bytes.dart';
import 'crypto_failure.dart';

/// 허용되는 사라지는 시간(초): 1시간, 24시간, 7일 (PROTOCOL 14장).
const Set<int> allowedTtls = {3600, 86400, 604800};

/// payload JSON 최대 크기(바이트, 패딩 전).
const int maxPayloadBytes = 20 * 1024;

/// 글(`text`)의 최대 길이(유니코드 코드 포인트).
const int maxTextCodePoints = 4000;

/// 이름 최대 길이(코드 포인트).
const int maxNameCodePoints = 30;

/// 이름 최대 길이(UTF-8 바이트).
const int maxNameBytes = 120;

/// 사진 blob 최대 크기(10MiB).
const int maxPhotoBytes = 10 * 1024 * 1024;

/// 사진 가로·세로 최대값(받을 때).
const int maxPhotoSide = 4000;

/// `delete` 대상 최대 개수.
const int maxDeleteTargets = 50;

// ---------------------------------------------------------------- 이름 규칙

bool _isForbiddenNameRune(int r) {
  // 제어 문자(C0, DEL, C1) — 줄바꿈 포함.
  if (r < 0x20 || (r >= 0x7F && r <= 0x9F)) return true;
  // 줄·문단 나눔 문자.
  if (r == 0x2028 || r == 0x2029) return true;
  // 방향 바꿈 문자(U+061C ARABIC LETTER MARK 포함, S2 고침).
  if (r == 0x061C || r == 0x200E || r == 0x200F) return true;
  if (r >= 0x202A && r <= 0x202E) return true;
  if (r >= 0x2066 && r <= 0x2069) return true;
  return false;
}

// 화면에 아무것도 그리지 않는 글자(유니코드 Default_Ignorable_Code_Point 전부 + 공백 문자
// White_Space + 한글 채움·점자 빈칸). 이름 **안에** 있을 수는 있지만(이모지의 ZWJ·변형 선택자,
// 페르시아어 ZWNJ 등) 이런 글자만으로 된 이름은 빈 이름처럼 보여 사칭에 쓰이므로 받지 않는다
// (PROTOCOL 8장, (제안)).
bool _isInvisibleRune(int r) {
  // Default_Ignorable_Code_Point (Unicode 15.1 DerivedCoreProperties).
  if (r == 0x00AD || r == 0x034F || r == 0x061C) return true;
  if (r == 0x115F || r == 0x1160) return true; // 한글 초성·중성 채움
  if (r == 0x17B4 || r == 0x17B5) return true;
  if (r >= 0x180B && r <= 0x180F) return true;
  if (r >= 0x200B && r <= 0x200F) return true;
  if (r >= 0x202A && r <= 0x202E) return true;
  if (r >= 0x2060 && r <= 0x206F) return true;
  if (r == 0x3164) return true; // 한글 채움 문자
  if (r >= 0xFE00 && r <= 0xFE0F) return true;
  if (r == 0xFEFF) return true;
  if (r == 0xFFA0) return true; // 반각 한글 채움
  if (r >= 0xFFF0 && r <= 0xFFF8) return true;
  if (r >= 0x1BCA0 && r <= 0x1BCA3) return true;
  if (r >= 0x1D173 && r <= 0x1D17A) return true;
  if (r >= 0xE0000 && r <= 0xE0FFF) return true;
  // White_Space.
  if ((r >= 0x09 && r <= 0x0D) || r == 0x20 || r == 0x85 || r == 0xA0) {
    return true;
  }
  if (r == 0x1680 || (r >= 0x2000 && r <= 0x200A)) return true;
  if (r == 0x2028 || r == 0x2029 || r == 0x202F || r == 0x205F) return true;
  if (r == 0x3000) return true;
  // 점자 빈칸(보이지 않지만 위 목록에 없음).
  if (r == 0x2800) return true;
  return false;
}

String _withoutLoneSurrogates(String s) {
  // 짝 없는 서로게이트(올바른 UTF-8 로 바꿀 수 없는 글자)는 이름이 될 수 없어 먼저 뺀다.
  // 올바른 글자로만 된 이름에는 아무 영향이 없다.
  final out = StringBuffer();
  for (final r in s.runes) {
    if (r >= 0xD800 && r <= 0xDFFF) continue;
    out.writeCharCode(r);
  }
  return out.toString();
}

/// 이름 정리(PROTOCOL 8장): NFC → 금지 문자 제거 → 앞뒤 공백 제거 → 다시 NFC.
/// 보내는 쪽(카드·hello·profile)은 이 결과를 넣는다.
String canonicalizeName(String input) {
  var s = unorm.nfc(_withoutLoneSurrogates(input));
  final out = StringBuffer();
  for (final r in s.runes) {
    if (!_isForbiddenNameRune(r)) out.writeCharCode(r);
  }
  s = out.toString().trim();
  return unorm.nfc(s);
}

/// 받은 이름이 규칙에 맞는지: `정리(name) == name`, 1~30 코드 포인트, UTF-8 120바이트 이하,
/// 보이는 글자가 하나 이상(보이지 않는 글자만으로 된 이름 거부, (제안)).
bool isValidName(String name) {
  if (canonicalizeName(name) != name) return false;
  final cps = name.runes.length;
  if (cps < 1 || cps > maxNameCodePoints) return false;
  if (name.runes.every(_isInvisibleRune)) return false;
  return utf8.encode(name).length <= maxNameBytes;
}

// ---------------------------------------------------------------- 공통

Never _bad() => throw const CryptoFailure('bad_payload');

int _int(Map<String, dynamic> m, String key, {int min = 0, int max = 1 << 53}) {
  final v = m[key];
  if (v is! int || v < min || v > max) _bad();
  return v;
}

String _b64u(Map<String, dynamic> m, String key, int length) {
  final v = m[key];
  if (v is! String || !isB64u(v, length)) _bad();
  return v;
}

int _ttl(Map<String, dynamic> m, String key) {
  final v = m[key];
  if (v is! int || !allowedTtls.contains(v)) _bad();
  return v;
}

String _name(Map<String, dynamic> m) {
  final v = m['name'];
  if (v is! String || !isValidName(v)) _bad();
  return v;
}

/// 앱 사이 메시지 하나. 공통 필드: `v`(1), `t`, `id`, `at`, `ttl`, `ep` (PROTOCOL 8장).
sealed class Payload {
  const Payload({
    required this.id,
    required this.at,
    required this.ttl,
    required this.ep,
  });

  /// 메시지 ID(b64u 16바이트).
  final String id;

  /// 보낸 기기 시계(ms). 표시용.
  final int at;

  /// 이 메시지의 사라지는 시간(초).
  final int ttl;

  /// 보낼 때의 방 시간 판.
  final int ep;

  /// 종류 이름(`t`).
  String get type;

  Map<String, Object?> _extra();

  /// JSON 바이트로 만든다. 규칙에 맞지 않으면 [CryptoFailure]('bad_payload').
  Uint8List encode() {
    final map = <String, Object?>{
      'v': 1,
      't': type,
      'id': id,
      'at': at,
      'ttl': ttl,
      'ep': ep,
      ..._extra(),
    };
    final bytes = utf8.encode(jsonEncode(map));
    // 받는 쪽과 똑같은 검사를 거친다(규칙에 어긋난 메시지를 보내지 않게).
    Payload.decode(bytes);
    return bytes;
  }

  /// JSON 바이트를 해석·검사한다. 틀리면 [CryptoFailure]('bad_payload').
  static Payload decode(List<int> bytes) {
    if (bytes.isEmpty || bytes.length > maxPayloadBytes) _bad();
    final Object? json;
    try {
      json = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      _bad();
    }
    if (json is! Map<String, dynamic>) _bad();
    final m = json;
    if (m['v'] != 1 || m['v'] is! int) _bad();
    final t = m['t'];
    if (t is! String) _bad();
    final id = _b64u(m, 'id', 16);
    final at = _int(m, 'at');
    final ttl = _ttl(m, 'ttl');
    final ep = _int(m, 'ep', max: maxU32);
    switch (t) {
      case 'hello':
        if (ep != 0) _bad();
        return HelloPayload(
          id: id,
          at: at,
          ttl: ttl,
          name: _name(m),
          token: _b64u(m, 'token', 32),
        );
      case 'text':
        final body = m['body'];
        if (body is! String) _bad();
        final cps = body.runes.length;
        if (cps < 1 || cps > maxTextCodePoints || body.trim().isEmpty) _bad();
        return TextPayload(id: id, at: at, ttl: ttl, ep: ep, body: body);
      case 'photo':
        return PhotoPayload(
          id: id,
          at: at,
          ttl: ttl,
          ep: ep,
          blob: _b64u(m, 'blob', 16),
          key: _b64u(m, 'key', 32),
          sha256: _b64u(m, 'sha256', 32),
          size: _int(m, 'size', min: 1, max: maxPhotoBytes),
          w: _int(m, 'w', min: 1, max: maxPhotoSide),
          h: _int(m, 'h', min: 1, max: maxPhotoSide),
        );
      case 'delete':
        final targets = m['targets'];
        if (targets is! List ||
            targets.isEmpty ||
            targets.length > maxDeleteTargets) {
          _bad();
        }
        final list = <String>[];
        for (final x in targets) {
          if (x is! String || !isB64u(x, 16)) _bad();
          list.add(x);
        }
        return DeletePayload(id: id, at: at, ttl: ttl, ep: ep, targets: list);
      case 'timer_request':
        return TimerRequestPayload(
          id: id,
          at: at,
          ttl: ttl,
          ep: ep,
          req: _b64u(m, 'req', 16),
          to: _ttl(m, 'to'),
        );
      case 'timer_accept':
        if (ep < 1) _bad();
        return TimerAcceptPayload(
          id: id,
          at: at,
          ttl: ttl,
          ep: ep,
          req: _b64u(m, 'req', 16),
          to: _ttl(m, 'to'),
        );
      case 'timer_decline':
        return TimerDeclinePayload(
          id: id,
          at: at,
          ttl: ttl,
          ep: ep,
          req: _b64u(m, 'req', 16),
        );
      case 'timer_cancel':
        return TimerCancelPayload(
          id: id,
          at: at,
          ttl: ttl,
          ep: ep,
          req: _b64u(m, 'req', 16),
        );
      case 'screenshot':
        return ScreenshotPayload(id: id, at: at, ttl: ttl, ep: ep);
      case 'profile':
        return ProfilePayload(id: id, at: at, ttl: ttl, ep: ep, name: _name(m));
      default:
        _bad();
    }
  }
}

/// `hello`: 연결 시작. I 의 이름과 배달 토큰. `ep` 는 항상 0.
final class HelloPayload extends Payload {
  const HelloPayload({
    required super.id,
    required super.at,
    required super.ttl,
    required this.name,
    required this.token,
  }) : super(ep: 0);

  /// 보낸 사람 이름(정규형).
  final String name;

  /// I 의 delivery_token (b64u 32바이트). 비밀이므로 로그에 찍지 않는다.
  final String token;

  @override
  String get type => 'hello';

  @override
  Map<String, Object?> _extra() => {'name': name, 'token': token};
}

/// `text`: 글 말풍선.
final class TextPayload extends Payload {
  const TextPayload({
    required super.id,
    required super.at,
    required super.ttl,
    required super.ep,
    required this.body,
  });

  final String body;

  @override
  String get type => 'text';

  @override
  Map<String, Object?> _extra() => {'body': body};
}

/// `photo`: 사진(blob 은 따로 올림).
final class PhotoPayload extends Payload {
  const PhotoPayload({
    required super.id,
    required super.at,
    required super.ttl,
    required super.ep,
    required this.blob,
    required this.key,
    required this.sha256,
    required this.size,
    required this.w,
    required this.h,
  });

  final String blob;

  /// 사진 열쇠(b64u 32바이트). 비밀.
  final String key;
  final String sha256;
  final int size;
  final int w;
  final int h;

  @override
  String get type => 'photo';

  @override
  Map<String, Object?> _extra() => {
    'blob': blob,
    'key': key,
    'sha256': sha256,
    'size': size,
    'w': w,
    'h': h,
  };
}

/// `delete`: 내가 보낸 메시지 지우기.
final class DeletePayload extends Payload {
  const DeletePayload({
    required super.id,
    required super.at,
    required super.ttl,
    required super.ep,
    required this.targets,
  });

  final List<String> targets;

  @override
  String get type => 'delete';

  @override
  Map<String, Object?> _extra() => {'targets': targets};
}

/// `timer_request`: 방 시간 바꾸자는 요청(PROTOCOL 10장).
final class TimerRequestPayload extends Payload {
  const TimerRequestPayload({
    required super.id,
    required super.at,
    required super.ttl,
    required super.ep,
    required this.req,
    required this.to,
  });

  final String req;
  final int to;

  @override
  String get type => 'timer_request';

  @override
  Map<String, Object?> _extra() => {'req': req, 'to': to};
}

/// `timer_accept`: 요청 수락. `ep` = 새 판(1 이상).
final class TimerAcceptPayload extends Payload {
  const TimerAcceptPayload({
    required super.id,
    required super.at,
    required super.ttl,
    required super.ep,
    required this.req,
    required this.to,
  });

  final String req;
  final int to;

  @override
  String get type => 'timer_accept';

  @override
  Map<String, Object?> _extra() => {'req': req, 'to': to};
}

/// `timer_decline`: 요청 거절.
final class TimerDeclinePayload extends Payload {
  const TimerDeclinePayload({
    required super.id,
    required super.at,
    required super.ttl,
    required super.ep,
    required this.req,
  });

  final String req;

  @override
  String get type => 'timer_decline';

  @override
  Map<String, Object?> _extra() => {'req': req};
}

/// `timer_cancel`: 내 요청 취소.
final class TimerCancelPayload extends Payload {
  const TimerCancelPayload({
    required super.id,
    required super.at,
    required super.ttl,
    required super.ep,
    required this.req,
  });

  final String req;

  @override
  String get type => 'timer_cancel';

  @override
  Map<String, Object?> _extra() => {'req': req};
}

/// `screenshot`: 상대가 화면을 캡처함.
final class ScreenshotPayload extends Payload {
  const ScreenshotPayload({
    required super.id,
    required super.at,
    required super.ttl,
    required super.ep,
  });

  @override
  String get type => 'screenshot';

  @override
  Map<String, Object?> _extra() => const {};
}

/// `profile`: 이름 바꿈.
final class ProfilePayload extends Payload {
  const ProfilePayload({
    required super.id,
    required super.at,
    required super.ttl,
    required super.ep,
    required this.name,
  });

  final String name;

  @override
  String get type => 'profile';

  @override
  Map<String, Object?> _extra() => {'name': name};
}
