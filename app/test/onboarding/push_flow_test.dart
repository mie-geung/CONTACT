// 알림(S10b)이 앱 시작 상태 기계(AppController)에 제대로 묶였는지:
// 앞으로 올 때 알림 지우기·토큰 등록, 첫 친구 연결 뒤 권한 한 번 묻기, "처음부터 다시" 뒤 지우기.
import 'dart:async';

import 'package:contact/src/app_state.dart';
import 'package:contact/src/crypto/card.dart';
import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/crypto/primitives.dart';
import 'package:contact/src/data/repos/identity_repo.dart';
import 'package:contact/src/data/repos/settings_repo.dart';
import 'package:contact/src/features/pairing/pairing_service.dart';
import 'package:contact/src/features/photo/photo_service.dart';
import 'package:contact/src/features/room/chat_service.dart';
import 'package:contact/src/features/safety/safety_service.dart';
import 'package:contact/src/net/fake_api_client.dart';
import 'package:contact/src/net/push_registrar.dart';
import 'package:contact/src/platform/push.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

/// 방 목록과 방 바뀜만 있는 작은 가짜 백엔드.
class _Backend implements PairingBackend {
  final StreamController<RoomChange> _changes =
      StreamController<RoomChange>.broadcast();
  final List<RoomSummary> list = [];
  int roomsCalls = 0;

  /// 방이 생겼다고 알린다(내가 연결했든 상대가 연결했든 실제 백엔드는 RoomChange 를 낸다).
  void addRoom(String id) {
    list.add(RoomSummary(id: id, name: 'Mina', ttl: 3600));
    _changes.add(RoomChange(roomId: id, connected: true));
  }

  /// 방은 그대로, 새 메시지만.
  void message(String id) => _changes.add(RoomChange(roomId: id));

  @override
  Future<List<RoomSummary>> rooms() async {
    roomsCalls++;
    return List.of(list);
  }

  @override
  Stream<RoomChange> get changes => _changes.stream;

  @override
  ChatService? get chat => null;

  @override
  SafetyService? get safety => null;

  @override
  PhotoService? get photos => null;

  @override
  void setForeground(bool foreground) {}

  @override
  Future<void> close() => _changes.close();

  @override
  Future<String> myName() async => 'Alex';

  @override
  Future<MyQr> createQr() => throw UnimplementedError();

  @override
  Future<String> createInviteLink() => throw UnimplementedError();

  @override
  Future<CardCheck> check(String text) => throw UnimplementedError();

  @override
  Future<String> connect(ContactCard card) => throw UnimplementedError();

  @override
  Future<RoomSummary?> room(String id) async => null;
}

Future<MemoryProfileStore> _registeredStore() async {
  final store = MemoryProfileStore();
  await store.saveKeys(await IdentityKeys.generate());
  store.profile = MyProfile(
    name: 'Alex',
    deliveryToken: randomBytes(32),
    registered: true,
  );
  return store;
}

class _Rig {
  _Rig({required this.profile, List<Object>? bootFailures})
    : bootFailures = bootFailures ?? [] {
    controller = AppController(
      config: okConfig,
      boot: () async {
        if (this.bootFailures.isNotEmpty) throw this.bootFailures.removeAt(0);
        return FakeSession(profile: profile);
      },
      api: (_, _) => api,
      wipe: () async => wipes++,
      backend: (_, _, _, _) => backend,
      push: push,
      pushStore: (_) => store,
    );
  }

  final MemoryProfileStore profile;
  final List<Object> bootFailures;
  final FakePush push = FakePush();
  final FakeApiClient api = FakeApiClient();
  final _Backend backend = _Backend();
  final MemoryPushStateStore store = MemoryPushStateStore();
  late final AppController controller;
  int wipes = 0;

  void lifecycle(AppLifecycleState s) =>
      controller.didChangeAppLifecycleState(s);

  void toBackground() {
    lifecycle(AppLifecycleState.inactive);
    lifecycle(AppLifecycleState.hidden);
    lifecycle(AppLifecycleState.paused);
  }

  void toForeground() {
    lifecycle(AppLifecycleState.hidden);
    lifecycle(AppLifecycleState.inactive);
    lifecycle(AppLifecycleState.resumed);
  }
}

/// 비동기 일(실제 암호 연산 포함)이 끝날 때까지 실제 시간으로 잠깐씩 돌린다.
Future<void> _settle() async {
  for (var i = 0; i < 30; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Rig rig;
  setUp(() async {
    rig = _Rig(profile: await _registeredStore());
  });
  tearDown(() async {
    await rig.controller.shutdown();
  });

  test('notifications_cleared_on_resume', () async {
    await rig.controller.start();
    await _settle();
    expect(rig.controller.phase, isA<Ready>());
    // 앱을 켠 것도 앞으로 온 것.
    expect(rig.push.clears, 1);
    rig.toBackground();
    await _settle();
    expect(rig.push.clears, 1);
    rig.toForeground();
    await _settle();
    expect(rig.push.clears, 2);
  });

  test('notifications_cleared_before_ready', () async {
    final r = _Rig(profile: MemoryProfileStore()); // 등록 전 → 이름 화면
    addTearDown(r.controller.shutdown);
    await r.controller.start();
    await _settle();
    expect(r.controller.phase, isA<NeedsName>());
    expect(r.push.clears, 1);
    r.toBackground();
    r.toForeground();
    await _settle();
    expect(r.push.clears, 2);
    // 준비 전에는 토큰도 권한도 건드리지 않는다.
    expect(r.push.permissionStatusCalls, 0);
    expect(r.push.requestCalls, 0);
    expect(r.controller.pushRegistrar, isNull);
  });

  test('registrar_runs_on_ready_and_resume', () async {
    // 이미 첫 친구 연결 뒤 묻기를 거친 사용자.
    rig.store.values[SettingKeys.pushAsked] = '1';
    rig.push
      ..granted = true
      ..nextToken = PushToken(kind: 'fcm', token: 't1');
    await rig.controller.start();
    await _settle();
    expect(rig.api.pushCalls, [('put', 'fcm', 't1')]);
    rig.push.nextToken = PushToken(kind: 'fcm', token: 't2');
    rig.toBackground();
    rig.toForeground();
    await _settle();
    expect(rig.api.pushCalls.last, ('put', 'fcm', 't2'));
    expect(rig.store.values[SettingKeys.pushLastHash], isNotNull);
  });

  test('no_token_before_first_friend_even_if_granted', () async {
    // Android 12 이하(권한 창 없음, 기본 허락)·이미 허락해 둔 iOS: 친구가 없으면 토큰을 받지 않는다.
    rig.push
      ..granted = true
      ..nextToken = PushToken(kind: 'fcm', token: 'early');
    await rig.controller.start();
    await _settle();
    rig.toBackground();
    rig.toForeground();
    await _settle();
    expect(rig.push.tokenCalls, 0);
    expect(rig.api.pushCalls, isEmpty);
    // 첫 친구 연결 → 창 없이 물은 것으로 치고 바로 등록.
    rig.backend.addRoom('r1');
    await _settle();
    expect(rig.push.requestCalls, 0);
    expect(rig.store.values[SettingKeys.pushAsked], '1');
    expect(rig.api.pushCalls, [('put', 'fcm', 'early')]);
  });

  test('reregister_in_foreground_resyncs_on_background', () async {
    rig.store.values[SettingKeys.pushAsked] = '1';
    rig.push
      ..granted = true
      ..nextToken = PushToken(kind: 'fcm', token: 't1');
    await rig.controller.start();
    await _settle();
    expect(rig.api.pushCalls, hasLength(1));
    // 뒤로 가도 재등록이 없으면 아무 호출 없음.
    final checks = rig.push.permissionStatusCalls;
    rig.toBackground();
    await _settle();
    expect(rig.push.permissionStatusCalls, checks);
    rig.toForeground();
    await _settle();
    final puts = rig.api.pushCalls.length;
    // 앞에 있는 동안 서버가 기기를 잊어 다시 등록됨 → 뒤로 갈 때 토큰을 다시 넣는다.
    final device = rig.api.lastPushDevice!;
    rig.api.registrations[device] = (rig.api.registrations[device] ?? 0) + 1;
    rig.toBackground();
    await _settle();
    expect(rig.api.pushCalls.length, puts + 1);
  });

  test('permission_asked_after_first_pair', () async {
    rig.push.permissionAnswers.add(PushPermission.denied);
    await rig.controller.start();
    await _settle();
    // 방이 없으면 묻지 않는다(시작하자마자 묻지 않음).
    expect(rig.push.requestCalls, 0);
    rig.backend.addRoom('r1');
    await _settle();
    expect(rig.push.requestCalls, 1);
    expect(rig.store.values[SettingKeys.pushAsked], '1');
    // 거절 뒤에는 다시 묻지 않는다: 새 메시지·새 친구·앞으로 옴 어느 것에도.
    rig.backend.message('r1');
    rig.backend.addRoom('r2');
    rig.toBackground();
    rig.toForeground();
    await _settle();
    expect(rig.push.requestCalls, 1);
  });

  test('permission_asked_for_incoming_pair', () async {
    // 상대가 내 QR·초대로 연결해 hello 로 방이 생긴 쪽(내가 connect 를 부르지 않음).
    rig.push
      ..permissionAnswers.add(PushPermission.granted)
      ..nextToken = PushToken(kind: 'fcm', token: 'tok');
    await rig.controller.start();
    await _settle();
    expect(rig.push.requestCalls, 0);
    rig.backend.addRoom('incoming');
    await _settle();
    expect(rig.push.requestCalls, 1);
    // 허락되면 바로 등록.
    expect(rig.api.pushCalls, [('put', 'fcm', 'tok')]);
  });

  test('permission_not_asked_in_background', () async {
    rig.push.permissionAnswers.add(PushPermission.denied);
    await rig.controller.start();
    await _settle();
    rig.toBackground();
    rig.backend.addRoom('r1');
    await _settle();
    expect(rig.push.requestCalls, 0);
    // 다음에 앞으로 올 때 묻는다.
    rig.toForeground();
    await _settle();
    expect(rig.push.requestCalls, 1);
  });

  test('permission_asked_on_launch_when_rooms_exist', () async {
    // S10b 로 올리기 전부터 방이 있던 사용자: 다음 실행(앞으로 옴)에 한 번.
    rig.backend.list.add(const RoomSummary(id: 'old', name: 'Mina', ttl: 3600));
    rig.push.permissionAnswers.add(PushPermission.unavailable);
    await rig.controller.start();
    await _settle();
    expect(rig.push.requestCalls, 1);
    // 창을 못 띄웠으면(unavailable) 물은 것으로 치지 않고 다음에 다시.
    expect(rig.store.values[SettingKeys.pushAsked], isNull);
    rig.toBackground();
    rig.toForeground();
    await _settle();
    expect(rig.push.requestCalls, 2);
  });

  test('wipe_clears_notifications', () async {
    final r = _Rig(profile: MemoryProfileStore(), bootFailures: [Exception()]);
    addTearDown(r.controller.shutdown);
    await r.controller.start();
    await _settle();
    expect(r.controller.phase, isA<BootFailed>());
    final before = r.push.clears;
    await r.controller.startOver();
    await _settle();
    expect(r.wipes, 1);
    expect(r.push.clears, before + 1);
    // 서버 쪽은 기기 삭제와 함께 토큰이 사라지므로 따로 DELETE 하지 않는다.
    expect(r.api.pushCalls, isEmpty);
  });

  test('no_push_argument_does_nothing', () async {
    final c = AppController(
      config: okConfig,
      boot: () async => FakeSession(profile: rig.profile),
      api: (_, _) => FakeApiClient(),
      wipe: () async {},
      backend: (_, _, _, _) => _Backend(),
    );
    addTearDown(c.shutdown);
    await c.start();
    await _settle();
    expect(c.phase, isA<Ready>());
    expect(c.pushRegistrar, isNull);
    c.didChangeAppLifecycleState(AppLifecycleState.resumed);
  });
}
