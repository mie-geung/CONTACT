// 앱 사이 메시지(payload) 테스트 (PROTOCOL 8장).

import 'dart:convert';

import 'package:contact/src/crypto/b64u.dart';
import 'package:contact/src/crypto/crypto_failure.dart';
import 'package:contact/src/crypto/payload.dart';
import 'package:contact/src/crypto/primitives.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

final Matcher _bad = throwsA(
  isA<CryptoFailure>().having((e) => e.code, 'code', 'bad_payload'),
);

String _id() => b64uEncode(randomBytes(16));
String _k32() => b64uEncode(randomBytes(32));

/// 종류마다 올바른 JSON 맵 하나.
Map<String, Map<String, Object?>> _samples() {
  Map<String, Object?> base(String t, {int ep = 0}) => {
    'v': 1,
    't': t,
    'id': _id(),
    'at': t0,
    'ttl': 86400,
    'ep': ep,
  };
  return {
    'hello': {...base('hello'), 'name': '지수', 'token': _k32()},
    'text': {...base('text'), 'body': '안녕 👋'},
    'photo': {
      ...base('photo'),
      'blob': _id(),
      'key': _k32(),
      'sha256': _k32(),
      'size': 12345,
      'w': 2000,
      'h': 1500,
    },
    'delete': {
      ...base('delete'),
      'targets': [_id(), _id()],
    },
    'timer_request': {...base('timer_request'), 'req': _id(), 'to': 3600},
    'timer_accept': {...base('timer_accept', ep: 1), 'req': _id(), 'to': 3600},
    'timer_decline': {...base('timer_decline'), 'req': _id()},
    'timer_cancel': {...base('timer_cancel'), 'req': _id()},
    'screenshot': base('screenshot'),
    'profile': {...base('profile'), 'name': '새 이름'},
  };
}

List<int> _enc(Map<String, Object?> m) => utf8.encode(jsonEncode(m));

void main() {
  test('payload_each_type_roundtrip', () {
    final samples = _samples();
    expect(samples.length, 10);
    for (final entry in samples.entries) {
      final p = Payload.decode(_enc(entry.value));
      expect(p.type, entry.key);
      expect(p.id, entry.value['id']);
      expect(p.ttl, 86400);
      // 다시 만들고 다시 읽어도 같은 JSON.
      final again = Payload.decode(p.encode());
      expect(jsonDecode(utf8.decode(again.encode())), entry.value);
    }
    // 키 순서와 상관없이 읽는다.
    final m = samples['text']!;
    final reversed = Map.fromEntries(m.entries.toList().reversed);
    expect((Payload.decode(_enc(reversed)) as TextPayload).body, '안녕 👋');
    // 만든 객체 → 바이트.
    final h = hello();
    final decoded = Payload.decode(h.encode()) as HelloPayload;
    expect(decoded.name, h.name);
    expect(decoded.token, h.token);
    expect(decoded.ep, 0);
  });

  test('payload_missing_field_rejected', () {
    for (final entry in _samples().entries) {
      for (final key in entry.value.keys) {
        final m = Map.of(entry.value)..remove(key);
        expect(
          () => Payload.decode(_enc(m)),
          _bad,
          reason: '${entry.key}.$key',
        );
      }
    }
    // 형식이 틀림.
    final t = _samples()['text']!;
    for (final change in <Map<String, Object?>>[
      {'v': 2},
      {'v': '1'},
      {'t': 'read'},
      {'t': 1},
      {'id': 'AAAA'},
      {'id': '${_id()}='},
      {'at': -1},
      {'at': 1.5},
      {'at': '1'},
      {'ep': -1},
      {'ep': 0x100000000},
      {'body': ''},
      {'body': '   \n '},
      {'body': 5},
    ]) {
      expect(
        () => Payload.decode(_enc({...t, ...change})),
        _bad,
        reason: '$change',
      );
    }
    final s = _samples();
    expect(() => Payload.decode(_enc({...s['hello']!, 'ep': 1})), _bad);
    expect(() => Payload.decode(_enc({...s['hello']!, 'token': _id()})), _bad);
    expect(() => Payload.decode(_enc({...s['hello']!, 'name': ' 지수'})), _bad);
    expect(
      () => Payload.decode(_enc({...s['profile']!, 'name': 'a' * 31})),
      _bad,
    );
    expect(() => Payload.decode(_enc({...s['photo']!, 'size': 0})), _bad);
    expect(
      () => Payload.decode(_enc({...s['photo']!, 'size': 10485761})),
      _bad,
    );
    expect(() => Payload.decode(_enc({...s['photo']!, 'w': 4001})), _bad);
    expect(() => Payload.decode(_enc({...s['photo']!, 'h': 0})), _bad);
    expect(() => Payload.decode(_enc({...s['delete']!, 'targets': []})), _bad);
    expect(
      () => Payload.decode(
        _enc({...s['delete']!, 'targets': List.generate(51, (_) => _id())}),
      ),
      _bad,
    );
    expect(
      Payload.decode(
        _enc({...s['delete']!, 'targets': List.generate(50, (_) => _id())}),
      ),
      isA<DeletePayload>(),
    );
    expect(
      () => Payload.decode(
        _enc({
          ...s['delete']!,
          'targets': [1],
        }),
      ),
      _bad,
    );
    expect(() => Payload.decode(_enc({...s['timer_accept']!, 'ep': 0})), _bad);
    expect(
      () => Payload.decode(_enc({...s['timer_request']!, 'to': 60})),
      _bad,
    );
    // JSON 이 아님, 객체가 아님, 잘못된 UTF-8, 빈 입력.
    expect(() => Payload.decode(utf8.encode('[1,2]')), _bad);
    expect(() => Payload.decode(utf8.encode('{"v":1')), _bad);
    expect(() => Payload.decode(const [0xff, 0xfe]), _bad);
    expect(() => Payload.decode(const []), _bad);
    // 보내는 쪽도 규칙에 어긋난 메시지는 만들지 않는다.
    expect(
      () =>
          TextPayload(id: _id(), at: t0, ttl: 86400, ep: 0, body: '').encode(),
      _bad,
    );
    expect(
      () => const ProfilePayload(
        id: 'x',
        at: t0,
        ttl: 86400,
        ep: 0,
        name: 'a',
      ).encode(),
      _bad,
    );
  });

  test('payload_unknown_field_ignored', () {
    for (final entry in _samples().entries) {
      final m = {
        ...entry.value,
        'future': {'x': 1},
        'zz': [1, 2, 3],
        'TTL': 'unknown-case',
      };
      expect(Payload.decode(_enc(m)).type, entry.key);
    }
  });

  test('payload_ttl_not_allowed_rejected', () {
    for (final ttl in [0, 1, 3599, 7200, 86401, 604801, -3600]) {
      final m = {..._samples()['text']!, 'ttl': ttl};
      expect(() => Payload.decode(_enc(m)), _bad, reason: '$ttl');
    }
    expect(
      () => Payload.decode(_enc({..._samples()['text']!, 'ttl': '3600'})),
      _bad,
    );
    for (final ttl in allowedTtls) {
      final m = {..._samples()['text']!, 'ttl': ttl};
      expect(Payload.decode(_enc(m)).ttl, ttl);
    }
  });

  test('payload_text_4000_limit', () {
    final t = _samples()['text']!;
    // 코드 포인트로 센다(이모지는 UTF-16 두 칸이지만 1글자).
    expect(
      Payload.decode(_enc({...t, 'body': 'a' * 4000})),
      isA<TextPayload>(),
    );
    expect(
      Payload.decode(_enc({...t, 'body': '😀' * 4000})),
      isA<TextPayload>(),
    );
    expect(() => Payload.decode(_enc({...t, 'body': 'a' * 4001})), _bad);
    expect(() => Payload.decode(_enc({...t, 'body': '😀' * 4001})), _bad);
    expect(Payload.decode(_enc({...t, 'body': ' a '})), isA<TextPayload>());
  });

  test('payload_json_over_20KiB_rejected', () {
    final t = _samples()['text']!;
    // 크기는 JSON 바이트로 잰다(글 자체는 4,000글자 안이어도).
    final big = {...t, 'pad': 'x' * (20 * 1024)};
    expect(_enc(big).length, greaterThan(maxPayloadBytes));
    expect(() => Payload.decode(_enc(big)), _bad);
    // 정확히 20,480바이트는 받는다.
    final base = _enc({...t, 'pad': ''}).length;
    final exact = {...t, 'pad': 'x' * (maxPayloadBytes - base)};
    expect(_enc(exact).length, maxPayloadBytes);
    expect(Payload.decode(_enc(exact)), isA<TextPayload>());
    final over = {...t, 'pad': 'x' * (maxPayloadBytes - base + 1)};
    expect(() => Payload.decode(_enc(over)), _bad);
    // 4,000글자 4바이트 문자 = 16,000바이트 + 머리 → 20KiB 안.
    expect(
      TextPayload(
        id: _id(),
        at: t0,
        ttl: 3600,
        ep: 0,
        body: '😀' * 4000,
      ).encode().length,
      lessThan(maxPayloadBytes),
    );
  });
}
