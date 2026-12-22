// 알림 토큰 등록기(S10b, docs/stages/S10.md, PROTOCOL 3.2).
//
// 앱이 앞으로 올 때마다 [PushRegistrar.sync] 를 부른다. 하는 일:
// 1. 알림이 허락돼 있고 "첫 친구 연결 뒤 묻기"([askIfNeeded])를 거친 뒤에만 네이티브에서 토큰을 받는다
//    (여기서는 권한을 묻지 않음). 친구가 하나도 없는 사용자의 기기는 Apple·Google 에 알림 등록조차 하지 않는다
//    — Android 12 이하·이미 허락해 둔 iOS 처럼 권한 창 없이 허락된 기기도 같다(MIE 원칙: 남는 정보 줄이기).
// 2. 아래 중 하나면 `PUT /v1/devices/me/push`:
//    - 토큰·종류가 마지막으로 성공한 것과 다름(해시로 비교),
//    - 마지막 성공 뒤 24시간이 지남(서버가 410 등으로 토큰을 지웠을 수 있음),
//    - 기기 시계가 뒤로 가 마지막 성공 시각이 미래임,
//    - 이 프로세스에서 아직 한 번도 넣지 않음(재등록 뒤 앱이 죽은 경우·서버 DB 를 되돌린 경우),
//    - 마지막 PUT 뒤 기기가 다시 등록됨(서버가 기기를 잊었다가 새로 만듦 → 토큰도 없음).
// 3. 권한이 꺼져 있으면 전에 넣은 것이 있을 때만 `DELETE` 한 번.
//    허락된 채 토큰을 **지금** 못 받으면(iOS 등록 지연·Play 서비스 갱신·네트워크·Firebase 값 없음)
//    아무것도 하지 않는다 — 서버에 있는 마지막 토큰은 아직 맞을 가능성이 크고, 지우면 다음에 앱을 열 때까지
//    알림이 끊긴다. 토큰이 정말 죽었으면 서버가 APNs·FCM 응답(410·UNREGISTERED)을 보고 스스로 지운다.
// 실패(네트워크·429·5xx)는 조용히 넘기고 마지막 성공 값을 바꾸지 않는다 → 다음에 앞으로 올 때 다시.
// 한 번에 하나만 돈다. 앱이 뒤로 갈 때는 [syncIfReregistered] 로 "앞에 있는 동안 재등록됐나"만 본다.
//
// 기기 DB 의 settings 에 남기는 것(토큰 원문은 남기지 않음):
// - `push_last_hash`: SHA-256(kind + 0x00 + token) 의 b64u — "바뀌었나" 비교용.
// - `push_last_ok_ms`: 마지막 성공 시각(기기 시계 ms).
// - `push_asked`: 알림 권한을 OS 창으로 물었는지("1").
// 토큰·해시는 로그·예외 메시지에 넣지 않는다.

import 'dart:async';
import 'dart:convert';

import '../core/clock.dart';
import '../crypto/b64u.dart';
import '../crypto/primitives.dart';
import '../data/repos/settings_repo.dart';
import '../platform/push.dart';
import 'api_client.dart';

/// 마지막 성공 뒤 이만큼 지나면 토큰이 같아도 다시 넣는다.
const Duration pushResendAfter = Duration(hours: 24);

/// 등록기가 쓰는 작은 저장소(실제: 기기 DB settings).
abstract interface class PushStateStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> remove(String key);
}

/// 기기 DB settings 표로 만든 [PushStateStore].
class SettingsPushStateStore implements PushStateStore {
  SettingsPushStateStore(this._settings);
  final SettingsRepo _settings;

  @override
  Future<String?> read(String key) => _settings.getString(key);

  @override
  Future<void> write(String key, String value) =>
      _settings.setString(key, value);

  @override
  Future<void> remove(String key) => _settings.delete(key);
}

/// 메모리 [PushStateStore](시험·저장소가 없는 가짜 부팅용).
class MemoryPushStateStore implements PushStateStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> remove(String key) async => values.remove(key);
}

/// 내 기기 서명 정보를 잠깐 만들어 [use] 에 빌려준다(다 쓰면 열쇠를 지우는 것은 부르는 쪽 몫).
typedef WithDeviceAuth =
    Future<void> Function(Future<void> Function(DeviceAuth auth) use);

/// (kind, token) 의 해시: SHA-256(kind + 0x00 + token) 의 b64u.
Future<String> pushTokenHash(PushToken t) async => b64uEncode(
  await sha256([...utf8.encode(t.kind), 0, ...utf8.encode(t.token)]),
);

/// 알림 토큰 등록기.
class PushRegistrar {
  PushRegistrar({
    required Push push,
    required ApiClient api,
    required PushStateStore store,
    required Clock clock,
    required WithDeviceAuth withAuth,
  }) : _push = push,
       _api = api,
       _store = store,
       _clock = clock,
       _withAuth = withAuth;

  final Push _push;
  final ApiClient _api;
  final PushStateStore _store;
  final Clock _clock;
  final WithDeviceAuth _withAuth;

  // 이 프로세스에서 마지막으로 PUT 에 성공했을 때의 기기와 그 기기의 등록 수. 없으면 아직 안 넣음.
  String? _lastDevice;
  int? _countAtLastPut;

  Future<void>? _running;
  bool _again = false;
  Future<void>? _asking;
  bool _askAgain = false;
  Future<bool> Function()? _askLatest;
  bool _askDone = false;
  bool _stopped = false;

  /// 권한을 이미 물었음을 알고 있는지(메모리, DB 를 다시 읽지 않으려고).
  bool get askDone => _askDone;

  /// 멈췄는지([stop]).
  bool get stopped => _stopped;

  /// 멈춘다(모두 지우기·앱 끝, S11a 넓은 검정 2번). 이 뒤로는 [sync]·[askIfNeeded] 가 아무것도 하지 않고,
  /// 도는 중인 차례도 다음 걸음(토큰 받은 뒤·서명 정보 만든 뒤)에서 서버에 보내지 않고 멈춘다.
  /// 돌려주는 Future 는 도는 차례가 끝날 때 끝난다(네이티브 `token()` 이 오래 걸리면 오래 걸릴 수 있으므로
  /// 부르는 쪽은 기다리지 않아도 된다 — 서버 클라이언트는 따로 닫는다).
  Future<void> stop() {
    _stopped = true;
    _again = false;
    _askAgain = false;
    final running = _running;
    return running == null ? Future<void>.value() : running.catchError((_) {});
  }

  /// 토큰을 확인하고 필요하면 서버에 넣거나 지운다. 실패는 조용히 넘긴다.
  /// 도는 중에 또 불리면 같은 일을 함께 기다리고, 끝난 뒤 한 번 더 확인한다(그사이 권한이 바뀌었을 수 있음).
  Future<void> sync() {
    if (_stopped) return Future<void>.value();
    final running = _running;
    if (running != null) {
      _again = true;
      return running;
    }
    return _running = _loop();
  }

  /// 마지막 PUT 뒤 이 기기가 다시 등록됐을 때만(서버가 기기를 잊음 → 토큰도 없음) [sync].
  /// 앱이 뒤로 갈 때 부른다: 앞에 있는 동안 재등록됐으면 뒤에 있는 동안 알림이 오도록 바로 다시 넣는다.
  /// 재등록이 없으면 네이티브·네트워크 호출 없이 끝난다.
  Future<void> syncIfReregistered() {
    final device = _lastDevice;
    final remembered = _countAtLastPut;
    if (device == null || remembered == null) return Future<void>.value();
    if (_api.registrationCount(device) <= remembered) {
      return Future<void>.value();
    }
    return sync();
  }

  // `_running` 은 이 함수 안에서(끝나기 직전, 같은 동기 구간) 비운다. 바깥 `whenComplete` 로 비우면
  // 마지막 `_again` 확인과 비우기 사이의 틈에 들어온 [sync] 요청이 사라질 수 있다.
  Future<void> _loop() async {
    try {
      do {
        _again = false;
        try {
          await _once();
        } catch (_) {
          // 네트워크·서버·저장 실패: 다음에 앞으로 올 때 다시(내용은 남기지 않음).
        }
      } while (_again && !_stopped);
    } finally {
      _running = null;
    }
  }

  // 첫 친구 연결 뒤 묻기를 거쳤는지(DB 의 `push_asked`, 한 번 읽으면 메모리에 기억).
  Future<bool> _asked() async {
    if (_askDone) return true;
    if (await _store.read(SettingKeys.pushAsked) == '1') {
      _askDone = true;
      return true;
    }
    return false;
  }

  Future<void> _once() async {
    if (_stopped) return;
    final granted = await _push.permissionStatus();
    if (_stopped) return;
    if (!granted) {
      // 권한을 껐다: 전에 넣은 것이 있을 때만 지운다(토큰은 묻지도 않음).
      if (await _store.read(SettingKeys.pushLastHash) == null) return;
      await _withAuth((auth) async {
        if (_stopped) return;
        await _api.clearPush(auth);
        await _store.remove(SettingKeys.pushLastHash);
        await _store.remove(SettingKeys.pushLastOkMs);
      });
      return;
    }
    // 아직 첫 친구 연결 뒤 묻기를 거치지 않았으면 토큰을 받지 않는다(Apple·Google 에 등록도 안 함).
    if (!await _asked()) return;
    final token = await _push.token();
    // 허락된 채 지금 못 받음: 서버의 마지막 토큰을 그대로 두고 다음에 다시(위 3번 설명).
    // 토큰을 기다리는 사이 멈췄으면(모두 지우기) 보내지 않는다.
    if (token == null || _stopped) return;
    await _withAuth((auth) async {
      final device = auth.deviceId;
      final hash = await pushTokenHash(token);
      final lastHash = await _store.read(SettingKeys.pushLastHash);
      final lastOk = int.tryParse(
        await _store.read(SettingKeys.pushLastOkMs) ?? '',
      );
      final now = _clock.now().millisecondsSinceEpoch;
      final remembered = _countAtLastPut;
      final due =
          remembered == null ||
          _lastDevice != device ||
          _api.registrationCount(device) > remembered ||
          lastHash != hash ||
          lastOk == null ||
          lastOk > now || // 기기 시계가 뒤로 감
          now - lastOk >= pushResendAfter.inMilliseconds;
      if (!due || _stopped) return;
      await _api.setPush(auth, token.kind, token.token);
      // PUT 안에서 재등록이 일어났을 수 있으므로 등록 수는 PUT 뒤에 읽는다.
      _lastDevice = device;
      _countAtLastPut = _api.registrationCount(device);
      await _store.write(SettingKeys.pushLastHash, hash);
      await _store.write(
        SettingKeys.pushLastOkMs,
        '${_clock.now().millisecondsSinceEpoch}',
      );
    });
  }

  /// 알림 권한을 아직 묻지 않았고 [shouldAsk] 가 참이면 OS 창으로 한 번 묻는다.
  /// 창을 실제로 띄웠을 때(허락·거절)만 "물었음"을 남긴다. 허락되면 바로 [sync].
  /// 이미 허락돼 있으면(예: Android 12 이하) 창 없이 물은 것으로 치고 [sync].
  /// 판단이 도는 중에 또 불리면(예: 막 방이 생김) 끝난 뒤 가장 새 [shouldAsk] 로 한 번 더 판단한다
  /// — 앞 판단이 방이 생기기 직전 값을 읽었어도 첫 친구 연결 "직후" 묻기가 미뤄지지 않게.
  Future<void> askIfNeeded(Future<bool> Function() shouldAsk) {
    if (_stopped) return Future<void>.value();
    final running = _asking;
    if (running != null) {
      _askAgain = true;
      _askLatest = shouldAsk;
      return running;
    }
    return _asking = _askLoop(shouldAsk);
  }

  Future<void> _askLoop(Future<bool> Function() shouldAsk) async {
    try {
      var next = shouldAsk;
      do {
        _askAgain = false;
        _askLatest = null;
        await _ask(next);
        next = _askLatest ?? next;
      } while (_askAgain && !_askDone);
    } finally {
      _askAgain = false;
      _askLatest = null;
      _asking = null;
    }
  }

  Future<void> _ask(Future<bool> Function() shouldAsk) async {
    try {
      if (await _asked()) return;
      if (!await shouldAsk()) return;
      final PushPermission answer;
      if (await _push.permissionStatus()) {
        answer = PushPermission.granted;
      } else {
        answer = await _push.requestPermission();
      }
      if (answer == PushPermission.unavailable) return;
      await _store.write(SettingKeys.pushAsked, '1');
      _askDone = true;
      if (answer == PushPermission.granted) await sync();
    } catch (_) {
      // 저장 실패 등: 다음에 다시 묻는다.
    }
  }
}
