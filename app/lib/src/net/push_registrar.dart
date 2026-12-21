// 알림 토큰 등록기(S10b, docs/stages/S10.md, PROTOCOL 3.2).
//
// 앱이 앞으로 올 때마다 [PushRegistrar.sync] 를 부른다. 하는 일:
// 1. 알림이 이미 허락된 경우에만 네이티브에서 토큰을 받는다(여기서는 권한을 묻지 않음).
// 2. 아래 중 하나면 `PUT /v1/devices/me/push`:
//    - 토큰·종류가 마지막으로 성공한 것과 다름(해시로 비교),
//    - 마지막 성공 뒤 24시간이 지남(서버가 410 등으로 토큰을 지웠을 수 있음),
//    - 기기 시계가 뒤로 가 마지막 성공 시각이 미래임,
//    - 이 프로세스에서 아직 한 번도 넣지 않음(재등록 뒤 앱이 죽은 경우·서버 DB 를 되돌린 경우),
//    - 마지막 PUT 뒤 기기가 다시 등록됨(서버가 기기를 잊었다가 새로 만듦 → 토큰도 없음).
// 3. 토큰이 없으면(Firebase 값 없음·권한 거절) 전에 넣은 것이 있을 때만 `DELETE` 한 번.
// 실패(네트워크·429·5xx)는 조용히 넘기고 마지막 성공 값을 바꾸지 않는다 → 다음에 앞으로 올 때 다시.
// 한 번에 하나만 돈다.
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
  bool _askDone = false;

  /// 권한을 이미 물었음을 알고 있는지(메모리, DB 를 다시 읽지 않으려고).
  bool get askDone => _askDone;

  /// 토큰을 확인하고 필요하면 서버에 넣거나 지운다. 실패는 조용히 넘긴다.
  /// 도는 중에 또 불리면 같은 일을 함께 기다리고, 끝난 뒤 한 번 더 확인한다(그사이 권한이 바뀌었을 수 있음).
  Future<void> sync() {
    final running = _running;
    if (running != null) {
      _again = true;
      return running;
    }
    final f = _loop().whenComplete(() => _running = null);
    _running = f;
    return f;
  }

  Future<void> _loop() async {
    do {
      _again = false;
      try {
        await _once();
      } catch (_) {
        // 네트워크·서버·저장 실패: 다음에 앞으로 올 때 다시(내용은 남기지 않음).
      }
    } while (_again);
  }

  Future<void> _once() async {
    final granted = await _push.permissionStatus();
    final token = granted ? await _push.token() : null;
    await _withAuth((auth) async {
      if (token == null) {
        // 전에 넣은 것이 있을 때만 지운다.
        if (await _store.read(SettingKeys.pushLastHash) == null) return;
        await _api.clearPush(auth);
        await _store.remove(SettingKeys.pushLastHash);
        await _store.remove(SettingKeys.pushLastOkMs);
        return;
      }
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
      if (!due) return;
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
  Future<void> askIfNeeded(Future<bool> Function() shouldAsk) {
    final running = _asking;
    if (running != null) return running;
    final f = _ask(shouldAsk).whenComplete(() => _asking = null);
    _asking = f;
    return f;
  }

  Future<void> _ask(Future<bool> Function() shouldAsk) async {
    try {
      if (_askDone) return;
      if (await _store.read(SettingKeys.pushAsked) == '1') {
        _askDone = true;
        return;
      }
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
