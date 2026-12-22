// 알림 토큰 등록기(S10b, docs/stages/S10.md 테스트 목록)와 Dart 알림 창구(platform/push.dart).
import 'dart:async';

import 'package:contact/src/core/clock.dart';
import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/crypto/primitives.dart';
import 'package:contact/src/data/repos/settings_repo.dart';
import 'package:contact/src/net/api_client.dart';
import 'package:contact/src/net/fake_api_client.dart';
import 'package:contact/src/net/push_registrar.dart';
import 'package:contact/src/platform/push.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final PushToken _tokA = PushToken(kind: 'fcm', token: 'fcm-token-A:abc');
final PushToken _tokB = PushToken(kind: 'fcm', token: 'fcm-token-B:def');

class _Env {
  _Env._(this.auth);

  /// [asked]: 첫 친구 연결 뒤 묻기를 이미 거쳤는지(기본 참 — 토큰 등록 시험은 그 뒤의 일을 본다).
  static Future<_Env> create({bool asked = true}) async {
    final keys = await IdentityKeys.generate();
    final e = _Env._(DeviceAuth(keys: keys, deliveryHash: randomBytes(32)));
    if (asked) e.store.values[SettingKeys.pushAsked] = '1';
    return e;
  }

  final DeviceAuth auth;
  final FakePush push = FakePush();
  final FakeApiClient api = FakeApiClient();
  final MemoryPushStateStore store = MemoryPushStateStore();
  final FakeClock clock = FakeClock(DateTime.utc(2026, 12, 21, 9));
  int authCalls = 0;

  PushRegistrar registrar() => PushRegistrar(
    push: push,
    api: api,
    store: store,
    clock: clock,
    withAuth: (use) async {
      authCalls++;
      await use(auth);
    },
  );

  List<(String, String, String)> get calls => api.pushCalls;
  int get puts => calls.where((c) => c.$1 == 'put').length;
  int get deletes => calls.where((c) => c.$1 == 'delete').length;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PushRegistrar', () {
    test('push_registrar_sends_on_change', () async {
      final e = await _Env.create();
      e.push
        ..granted = true
        ..nextToken = _tokA;
      final r = e.registrar();
      await r.sync();
      expect(e.calls, [('put', 'fcm', _tokA.token)]);
      // 같은 토큰·24시간 안 → 다시 보내지 않음.
      e.clock.advance(const Duration(hours: 1));
      await r.sync();
      expect(e.puts, 1);
      // 토큰이 바뀌면 보냄.
      e.push.nextToken = _tokB;
      await r.sync();
      expect(e.calls.last, ('put', 'fcm', _tokB.token));
      expect(e.puts, 2);
    });

    test('push_registrar_stop_cancels_inflight (S11a 넓은 검정 2번)', () async {
      final e = await _Env.create();
      e.push
        ..granted = true
        ..nextToken = _tokA
        ..tokenGate = Completer<void>();
      final r = e.registrar();
      final running = r.sync();
      await pumpEventQueue();
      expect(e.push.tokenCalls, 1, reason: '토큰을 기다리는 중');
      // 모두 지우기: 멈춘 뒤 토큰이 도착.
      final stopped = r.stop();
      e.push.tokenGate!.complete();
      await running;
      await stopped;
      expect(e.calls, isEmpty, reason: '멈춘 뒤에는 서버에 넣지 않음');
      expect(e.authCalls, 0, reason: '서명 정보도 만들지 않음');
      // 멈춘 뒤의 sync·묻기는 아무것도 하지 않는다.
      await r.sync();
      await r.askIfNeeded(() async => true);
      expect(e.push.tokenCalls, 1);
      expect(e.push.requestCalls, 0);
      expect(e.calls, isEmpty);
    });

    test('push_registrar_resends_after_24h', () async {
      final e = await _Env.create();
      e.push
        ..granted = true
        ..nextToken = _tokA;
      final r = e.registrar();
      await r.sync();
      e.clock.advance(const Duration(hours: 23, minutes: 59));
      await r.sync();
      expect(e.puts, 1);
      e.clock.advance(const Duration(minutes: 1));
      await r.sync();
      expect(e.puts, 2);
    });

    test('push_registrar_resends_after_reregister', () async {
      final e = await _Env.create();
      e.push
        ..granted = true
        ..nextToken = _tokA;
      final r = e.registrar();
      e.api.registrations[e.auth.deviceId] = 1;
      await r.sync();
      await r.sync();
      expect(e.puts, 1);
      // 서버가 기기를 잊어 HttpApiClient 가 다시 등록함 → 토큰도 다시.
      e.api.registrations[e.auth.deviceId] = 2;
      await r.sync();
      expect(e.puts, 2);
      await r.sync();
      expect(e.puts, 2);
    });

    test('push_registrar_uses_native_kind', () async {
      final e = await _Env.create();
      final hex = 'ab' * 32;
      e.push
        ..granted = true
        ..nextToken = PushToken(kind: 'apns_sandbox', token: hex);
      await e.registrar().sync();
      expect(e.calls, [('put', 'apns_sandbox', hex)]);
    });

    test('push_registrar_deletes_when_permission_off', () async {
      final e = await _Env.create();
      e.push
        ..granted = true
        ..nextToken = _tokA;
      final r = e.registrar();
      await r.sync();
      expect(e.puts, 1);
      // 권한을 끔 → 지우기 한 번(토큰은 묻지도 않음).
      e.push.granted = false;
      final tokenCalls = e.push.tokenCalls;
      await r.sync();
      expect(e.deletes, 1);
      expect(e.push.tokenCalls, tokenCalls);
      expect(e.store.values[SettingKeys.pushLastHash], isNull);
      expect(e.store.values[SettingKeys.pushLastOkMs], isNull);
      // 지운 뒤에는 다시 지우지 않는다.
      await r.sync();
      expect(e.deletes, 1);
      // 다시 켜면 다시 넣는다.
      e.push.granted = true;
      await r.sync();
      expect(e.puts, 2);
    });

    test('push_registrar_keeps_server_token_on_transient_null', () async {
      final e = await _Env.create();
      e.push
        ..granted = true
        ..nextToken = _tokA;
      final r = e.registrar();
      await r.sync();
      final before = Map.of(e.store.values);
      // 권한은 그대로인데 이번에만 토큰을 못 받음(iOS 등록 지연·Play 서비스 갱신·네트워크).
      e.push.nextToken = null;
      e.clock.advance(const Duration(hours: 25));
      await r.sync();
      await r.sync();
      // 서버 토큰을 지우지 않고, 마지막 성공 값도 그대로.
      expect(e.calls, [('put', 'fcm', _tokA.token)]);
      expect(e.store.values, before);
      // 다음에 받으면 다시 넣는다(24시간이 지났으므로).
      e.push.nextToken = _tokA;
      await r.sync();
      expect(e.puts, 2);
    });

    test('push_registrar_waits_for_first_friend', () async {
      // Android 12 이하·이미 허락해 둔 iOS: 권한 창 없이 허락돼 있어도, 첫 친구 연결 뒤 묻기 전에는
      // 토큰을 받지 않는다(Apple·Google 에 등록조차 하지 않음).
      final e = await _Env.create(asked: false);
      e.push
        ..granted = true
        ..nextToken = _tokA;
      final r = e.registrar();
      await r.sync();
      await r.sync();
      expect(e.push.tokenCalls, 0);
      expect(e.calls, isEmpty);
      // 첫 친구 연결 → 묻기(창 없이 허락으로 침) → 바로 등록.
      await r.askIfNeeded(() async => true);
      expect(e.push.requestCalls, 0);
      expect(e.push.tokenCalls, 1);
      expect(e.calls, [('put', 'fcm', _tokA.token)]);
    });

    test('push_registrar_skips_without_permission', () async {
      final e = await _Env.create();
      e.push
        ..granted = false
        ..nextToken = _tokA;
      await e.registrar().sync();
      expect(e.push.tokenCalls, 0);
      expect(e.calls, isEmpty);
      // 처음부터 넣은 것이 없으면 DELETE 도 하지 않는다.
      expect(e.push.requestCalls, 0);
    });

    test('push_registrar_sends_once_per_process', () async {
      final e = await _Env.create();
      e.push
        ..granted = true
        ..nextToken = _tokA;
      // 지난 실행에서 방금 성공한 값이 저장돼 있어도, 새 프로세스의 첫 실행은 한 번 보낸다.
      e.store.values[SettingKeys.pushLastHash] = await pushTokenHash(_tokA);
      e.store.values[SettingKeys.pushLastOkMs] =
          '${e.clock.now().millisecondsSinceEpoch}';
      final r = e.registrar();
      await r.sync();
      expect(e.puts, 1);
      await r.sync();
      expect(e.puts, 1);
    });

    test('push_registrar_stores_hash_not_token', () async {
      final e = await _Env.create();
      e.push
        ..granted = true
        ..nextToken = _tokA;
      await e.registrar().sync();
      expect(
        e.store.values[SettingKeys.pushLastHash],
        await pushTokenHash(_tokA),
      );
      expect(
        e.store.values[SettingKeys.pushLastOkMs],
        '${e.clock.now().millisecondsSinceEpoch}',
      );
      for (final v in e.store.values.values) {
        expect(v, isNot(contains('fcm-token')));
        expect(v, isNot(contains('abc')));
      }
      // 해시는 kind 도 가린다: 같은 토큰이라도 종류가 다르면 다른 값.
      final hex = 'cd' * 32;
      expect(
        await pushTokenHash(PushToken(kind: 'apns', token: hex)),
        isNot(await pushTokenHash(PushToken(kind: 'apns_sandbox', token: hex))),
      );
    });

    test('push_registrar_clock_backwards_resends', () async {
      final e = await _Env.create();
      e.push
        ..granted = true
        ..nextToken = _tokA;
      final r = e.registrar();
      await r.sync();
      // 기기 시계를 뒤로 돌림 → 마지막 성공 시각이 미래 → 24시간 지난 것으로 봄.
      e.clock.set(DateTime.utc(2026, 12, 20, 9));
      await r.sync();
      expect(e.puts, 2);
    });

    test('push_registrar_failure_keeps_last', () async {
      final e = await _Env.create();
      e.push
        ..granted = true
        ..nextToken = _tokA;
      final r = e.registrar();
      await r.sync();
      final before = Map.of(e.store.values);
      e.push.nextToken = _tokB;
      e.api.pushFailures.add(const ApiException(ApiErrorKind.network));
      await r.sync(); // 예외를 밖으로 내지 않는다.
      expect(e.store.values, before);
      // 다음에 앞으로 오면 다시.
      await r.sync();
      expect(e.calls.last, ('put', 'fcm', _tokB.token));
      expect(
        e.store.values[SettingKeys.pushLastHash],
        await pushTokenHash(_tokB),
      );
      // DELETE(권한 끔) 실패도 마지막 값을 지우지 않는다.
      e.push.granted = false;
      e.api.pushFailures.add(const ApiException(ApiErrorKind.internal));
      await r.sync();
      expect(e.store.values[SettingKeys.pushLastHash], isNotNull);
      await r.sync();
      expect(e.store.values[SettingKeys.pushLastHash], isNull);
    });

    test('push_registrar_single_flight', () async {
      final e = await _Env.create();
      e.push
        ..granted = true
        ..nextToken = _tokA;
      final r = e.registrar();
      final gate = e.api.pushGate = Completer<void>();
      final a = r.sync();
      // PUT 이 서버에 가 있는 동안 두 번 더 부른다.
      for (var i = 0; i < 100 && e.calls.isEmpty; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(e.calls, hasLength(1));
      final b = r.sync();
      final c = r.sync();
      expect(identical(a, b) && identical(b, c), isTrue);
      e.api.pushGate = null;
      gate.complete();
      await Future.wait([a, b, c]);
      expect(e.puts, 1);
    });

    test('push_registrar_sync_during_finish_is_not_lost', () async {
      // 도는 일이 막 끝나는 순간(마지막 "한 번 더?" 확인 뒤) 들어온 요청도 사라지지 않는다.
      // 그 틈을 정확히 맞히려고, 첫 PUT 뒤 마이크로태스크 0~20단계 늦게 부르는 경우를 모두 본다.
      for (var depth = 0; depth <= 20; depth++) {
        final e = await _Env.create();
        e.push
          ..granted = true
          ..nextToken = _tokA;
        late final PushRegistrar r;
        var armed = true;
        Future<void>? later;
        void hop(int n) {
          if (n == 0) {
            e.push.nextToken = _tokB;
            later = r.sync();
          } else {
            scheduleMicrotask(() => hop(n - 1));
          }
        }

        r = PushRegistrar(
          push: e.push,
          api: e.api,
          store: e.store,
          clock: e.clock,
          withAuth: (use) async {
            await use(e.auth);
            if (armed) {
              armed = false;
              hop(depth);
            }
          },
        );
        await r.sync();
        for (var i = 0; i < 50 && later == null; i++) {
          await Future<void>.delayed(Duration.zero);
        }
        await later;
        expect(e.calls.last, ('put', 'fcm', _tokB.token), reason: '$depth');
      }
    });

    test('push_registrar_resyncs_on_background_after_reregister', () async {
      final e = await _Env.create();
      e.push
        ..granted = true
        ..nextToken = _tokA;
      final r = e.registrar();
      e.api.registrations[e.auth.deviceId] = 1;
      // 아직 넣은 적이 없으면 아무것도 하지 않는다(네이티브도 안 부름).
      await r.syncIfReregistered();
      expect(e.push.permissionStatusCalls, 0);
      await r.sync();
      expect(e.puts, 1);
      // 재등록이 없으면 호출 없음.
      final checks = e.push.permissionStatusCalls;
      await r.syncIfReregistered();
      expect(e.push.permissionStatusCalls, checks);
      expect(e.puts, 1);
      // 앞에 있는 동안 재등록됨 → 뒤로 갈 때 다시 넣는다.
      e.api.registrations[e.auth.deviceId] = 2;
      await r.syncIfReregistered();
      expect(e.puts, 2);
    });

    test('push_registrar_auth_failure_is_quiet', () async {
      final e = await _Env.create();
      e.push
        ..granted = true
        ..nextToken = _tokA;
      final r = PushRegistrar(
        push: e.push,
        api: e.api,
        store: e.store,
        clock: e.clock,
        withAuth: (_) async => throw StateError('열쇠 없음'),
      );
      await r.sync();
      expect(e.calls, isEmpty);
      expect(e.store.values, {SettingKeys.pushAsked: '1'});
    });
  });

  group('PushRegistrar.askIfNeeded', () {
    Future<_Env> fresh() => _Env.create(asked: false);

    test('asks_once_and_registers_when_granted', () async {
      final e = await fresh();
      e.push
        ..nextToken = _tokA
        ..permissionAnswers.add(PushPermission.granted);
      final r = e.registrar();
      await r.askIfNeeded(() async => true);
      expect(e.push.requestCalls, 1);
      expect(e.store.values[SettingKeys.pushAsked], '1');
      expect(r.askDone, isTrue);
      expect(e.puts, 1);
      await r.askIfNeeded(() async => true);
      expect(e.push.requestCalls, 1);
    });

    test('denied_is_not_asked_again_even_in_new_process', () async {
      final e = await fresh();
      e.push.permissionAnswers.add(PushPermission.denied);
      await e.registrar().askIfNeeded(() async => true);
      expect(e.push.requestCalls, 1);
      // 새 프로세스(새 등록기, 같은 DB).
      final r2 = e.registrar();
      await r2.askIfNeeded(() async => true);
      expect(e.push.requestCalls, 1);
      expect(r2.askDone, isTrue);
    });

    test('unavailable_is_asked_again', () async {
      final e = await fresh();
      e.push.permissionAnswers.addAll([
        PushPermission.unavailable,
        PushPermission.denied,
      ]);
      final r = e.registrar();
      await r.askIfNeeded(() async => true);
      expect(e.store.values[SettingKeys.pushAsked], isNull);
      expect(r.askDone, isFalse);
      await r.askIfNeeded(() async => true);
      expect(e.push.requestCalls, 2);
      expect(e.store.values[SettingKeys.pushAsked], '1');
    });

    test('not_asked_when_condition_false', () async {
      final e = await fresh();
      final r = e.registrar();
      await r.askIfNeeded(() async => false);
      expect(e.push.requestCalls, 0);
      expect(e.store.values, isEmpty);
    });

    test('already_granted_counts_as_asked_without_dialog', () async {
      final e = await fresh();
      e.push
        ..granted = true
        ..nextToken = _tokA;
      final r = e.registrar();
      await r.askIfNeeded(() async => true);
      expect(e.push.requestCalls, 0);
      expect(e.store.values[SettingKeys.pushAsked], '1');
      expect(e.puts, 1);
    });
    test('ask_rechecks_when_room_appears_during_check', () async {
      // 묻기 판단(방 목록 읽기)이 도는 중에 방이 생김 → 끝난 뒤 한 번 더 판단해 바로 묻는다.
      final e = await fresh();
      e.push.permissionAnswers.add(PushPermission.denied);
      final r = e.registrar();
      final firstCheck = Completer<bool>();
      var rooms = 0;
      final a = r.askIfNeeded(() => firstCheck.future); // 방이 생기기 직전 값을 읽는 중
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      rooms = 1;
      final b = r.askIfNeeded(() async => rooms > 0); // 방이 막 생김
      expect(identical(a, b), isTrue);
      firstCheck.complete(false);
      await a;
      expect(e.push.requestCalls, 1);
      expect(e.store.values[SettingKeys.pushAsked], '1');
      // 묻기가 끝난 뒤의 새 신호는 아무것도 하지 않는다.
      await r.askIfNeeded(() async => true);
      expect(e.push.requestCalls, 1);
    });
  });

  group('platform push', () {
    test('push_rejects_bad_native_values', () {
      PushToken? read(Object? v) => PushToken.fromNative(v);
      expect(read({'kind': 'fcm', 'token': 'x'}), isNotNull);
      expect(read({'kind': 'apns', 'token': 'ab' * 32})?.kind, 'apns');
      expect(read(null), isNull);
      expect(read('fcm'), isNull);
      expect(read({'kind': 'gcm', 'token': 'x'}), isNull); // 모르는 종류
      expect(read({'kind': 'fcm', 'token': ''}), isNull); // 빈 토큰
      expect(read({'kind': 'fcm', 'token': 'a' * 4096}), isNotNull);
      expect(read({'kind': 'fcm', 'token': 'a' * 4097}), isNull); // 4,097바이트
      expect(read({'kind': 'fcm', 'token': 'a\nb'}), isNull); // 제어 문자
      expect(read({'kind': 'fcm', 'token': 'a\u007fb'}), isNull);
      expect(read({'kind': 'fcm', 'token': '토큰'}), isNull); // ASCII 아님
      expect(read({'kind': 'fcm', 'token': 1}), isNull);
      expect(read({'kind': 'fcm', 'token': 'x', 'extra': 1}), isNull);
      expect(() => PushToken(kind: 'x', token: 't'), throwsArgumentError);
      // 토큰이 글자로 새지 않는다.
      expect(
        PushToken(kind: 'fcm', token: 'secret').toString(),
        isNot(contains('secret')),
      );
    });

    test('method_channel_push_values', () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel(MethodChannelPush.channelName);
      final calls = <String>[];
      Object? answer;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return answer;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final p = MethodChannelPush();
      answer = true;
      expect(await p.permissionStatus(), isTrue);
      answer = 'granted';
      expect(await p.requestPermission(), PushPermission.granted);
      answer = 'denied';
      expect(await p.requestPermission(), PushPermission.denied);
      answer = 'something';
      expect(await p.requestPermission(), PushPermission.unavailable);
      answer = {'kind': 'apns_sandbox', 'token': 'ab' * 32};
      expect(
        await p.token(),
        PushToken(kind: 'apns_sandbox', token: 'ab' * 32),
      );
      answer = {'kind': 'apns', 'token': 'ab\u0000'};
      expect(await p.token(), isNull);
      answer = null;
      await p.clearAll();
      expect(calls, [
        'permissionStatus',
        'requestPermission',
        'requestPermission',
        'requestPermission',
        'token',
        'token',
        'clearAll',
      ]);
    });

    test('method_channel_push_errors_are_quiet', () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel(MethodChannelPush.channelName);
      final p = MethodChannelPush();
      // 네이티브 없음(MissingPluginException).
      expect(await p.permissionStatus(), isFalse);
      expect(await p.requestPermission(), PushPermission.unavailable);
      expect(await p.token(), isNull);
      await p.clearAll();
      // 네이티브 오류(PlatformException).
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'boom');
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      expect(await p.permissionStatus(), isFalse);
      expect(await p.requestPermission(), PushPermission.unavailable);
      expect(await p.token(), isNull);
      await p.clearAll();
    });
  });
}
