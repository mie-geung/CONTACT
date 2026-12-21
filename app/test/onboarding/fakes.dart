// 처음 켜기(S4) 화면 테스트용 가짜: 메모리 내 정보 저장, 가짜 부팅 결과.
// testWidgets 안에서 sqflite_common_ffi DB 를 직접 쓰지 않는다(가짜 시간과 FFI 스레드가 섞이면 멈춤).

import 'dart:async';
import 'dart:typed_data';

import 'package:contact/src/app.dart';
import 'package:contact/src/app_state.dart';
import 'package:contact/src/config.dart';
import 'package:contact/src/core/clock.dart';
import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/data/bootstrap.dart';
import 'package:contact/src/data/repos/identity_repo.dart';
import 'package:contact/src/features/pairing/pairing_service.dart';
import 'package:contact/src/features/pairing/plugins.dart';
import 'package:contact/src/net/api_client.dart';
import 'package:contact/src/net/fake_api_client.dart';
import 'package:contact/src/net/server_time.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 메모리에 두는 신분 열쇠·내 정보. 부른 순서를 [events] 에 남긴다.
class MemoryProfileStore implements ProfileStore {
  Uint8List? signSeed;
  Uint8List? dhPrivate;
  MyProfile? profile;
  final List<String> events = [];

  @override
  Future<IdentityKeys?> loadKeys() async {
    if (signSeed == null || dhPrivate == null) return null;
    return IdentityKeys.restore(signSeed: signSeed!, dhPrivate: dhPrivate!);
  }

  @override
  Future<MyProfile?> load() async {
    final p = profile;
    if (p == null) return null;
    return MyProfile(
      name: p.name,
      deliveryToken: p.deliveryToken == null
          ? null
          : Uint8List.fromList(p.deliveryToken!),
      registered: p.registered,
    );
  }

  @override
  Future<void> saveKeys(IdentityKeys keys) async {
    events.add('saveKeys');
    final s = keys.signSeed;
    final d = keys.dhPrivate;
    signSeed = s.copyBytes();
    dhPrivate = d.copyBytes();
    s.destroy();
    d.destroy();
  }

  @override
  Future<void> save(MyProfile p) async {
    events.add('save(registered: ${p.registered})');
    profile = MyProfile(
      name: p.name,
      deliveryToken: p.deliveryToken == null
          ? null
          : Uint8List.fromList(p.deliveryToken!),
      registered: p.registered,
    );
  }
}

/// 가짜 부팅 결과.
class FakeSession implements AppSession, HighWaterControl {
  FakeSession({
    this.resetReason = ResetReason.none,
    MemoryProfileStore? profile,
    Clock? clock,
  }) : profile = profile ?? MemoryProfileStore(),
       clock = clock ?? FakeClock(DateTime.utc(2026, 12, 21, 9));

  @override
  final ResetReason resetReason;

  @override
  final MemoryProfileStore profile;

  @override
  final Clock clock;

  @override
  Clock get deviceClock => clock;

  int resumes = 0;
  int closes = 0;
  bool lifecycleStarted = false;

  @override
  HighWaterControl get highWater => this;

  @override
  int get highWaterMs => clock.now().millisecondsSinceEpoch;

  @override
  Future<void> raiseTo(int ms) async {}

  @override
  Future<void> lowerTo(int ms) async {}

  int maxSeen = 0;

  @override
  Future<int> maxServerSeen() async => maxSeen;

  @override
  Future<void> recordServerSeen(int ms) async {
    if (ms > maxSeen) maxSeen = ms;
  }

  @override
  void startLifecycle() => lifecycleStarted = true;

  @override
  Future<void> onResume() async => resumes++;

  @override
  Future<void> close() async => closes++;
}

/// 정상 설정.
const ConfigResult okConfig = ConfigResult.ok(
  AppConfig(serverOrigin: 'https://contact.example'),
);

/// 화면 테스트 한 벌.
class Harness {
  Harness({
    FakeSession? session,
    this.config = okConfig,
    List<Object>? bootFailures,
    this.backend,
    this.plugins,
  }) : session = session ?? FakeSession(),
       bootFailures = bootFailures ?? [] {
    controller = AppController(
      config: config,
      boot: () async {
        boots++;
        final gate = bootGate;
        if (gate != null) await gate.future;
        if (this.bootFailures.isNotEmpty) throw this.bootFailures.removeAt(0);
        return this.session;
      },
      api: (cfg, time) {
        serverTime = time;
        return api;
      },
      backend: backend == null ? null : (s, a, t, c) => backend!,
      wipe: () async {
        wipes++;
        if (wipeFailures.isNotEmpty) throw wipeFailures.removeAt(0);
      },
    );
  }

  final FakeSession session;
  final ConfigResult config;

  /// 친구 연결(S5) 가짜. 둘 다 있어야 + 버튼·링크 받기가 켜진다.
  final PairingBackend? backend;
  final PairingPlugins? plugins;
  final List<Object> bootFailures;
  final List<Object> wipeFailures = [];
  final FakeApiClient api = FakeApiClient();
  late final AppController controller;
  ServerTime? serverTime;
  int boots = 0;

  /// 부팅을 붙잡아 둘 때(시작 화면 확인).
  Completer<void>? bootGate;
  int wipes = 0;

  Future<void> pump(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
  }) async {
    await tester.pumpWidget(
      ContactApp(
        controller: controller,
        clock: session.clock,
        locale: locale,
        plugins: plugins,
      ),
    );
    await settle(tester);
  }

  /// 암호 연산(순수 Dart, 실제 비동기)이 끝날 때까지 돌린다.
  static Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
    }
  }
}

/// 테스트용: ApiException 하나.
ApiException apiError(ApiErrorKind kind) => ApiException(kind);
