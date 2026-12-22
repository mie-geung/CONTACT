// 앱 시작 상태 기계(S4).
//
//   부팅 중(화면 1) ─┬─ 실패(설정 오류 | 저장 오류) → 시작 실패 화면
//                    ├─ 이름 정하기(화면 2) ── 시작하기 → 열쇠 만들기·저장·서버 등록 ─┐
//                    └─ 대화 목록(화면 3) ◀────────────────────────────────────────────┘
//
// 부팅 = 저장소 시작(Bootstrap) → 신분 열쇠·내 정보 읽기. 이것으로 어디로 갈지 정한다:
// - 저장소를 새로 시작했다(`resetReason != none`) → 이름 화면.
// - 열쇠와 내 정보가 있고 등록이 끝났다 → 대화 목록(다시 켜면 바로).
// - 내 정보는 있는데 등록 전에 꺼졌다 → 이름 화면(저장된 이름을 미리 채움). 시작하기를 누르면
//   **같은 열쇠·같은 배달 토큰**으로 다시 등록한다(서버는 같은 열쇠면 200, 멱등).
// - 열쇠와 내 정보가 어긋났다(한쪽만 있음) → 이름 화면, 열쇠·토큰을 새로 만든다.
//
// 저장소·서버는 작은 인터페이스([AppSession], [ProfileStore], [ApiClient]) 뒤에 두어 화면 테스트는
// 메모리 가짜로 돈다. 비밀 바이트(열쇠·토큰)는 쓰고 나면 0으로 덮고 위젯 상태에 두지 않는다.
// 오류 내용은 화면·로그에 내지 않는다(종류만).

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';

import 'config.dart';
import 'core/clock.dart';
import 'crypto/bytes.dart';
import 'crypto/delivery_token.dart';
import 'crypto/identity.dart';
import 'crypto/payload.dart';
import 'data/bootstrap.dart';
import 'data/storage.dart';
import 'data/wipe_marker.dart';
import 'features/pairing/pairing_service.dart';
import 'data/repos/identity_repo.dart';
import 'data/repos/settings_repo.dart';
import 'net/api_client.dart';
import 'net/push_registrar.dart';
import 'net/server_time.dart';
import 'platform/push.dart';

/// 시작 실패의 종류.
enum BootFailureKind {
  /// 빌드 설정(서버 주소 등)이 틀림. 지워도 고쳐지지 않으므로 "처음부터 다시" 없음.
  config,

  /// 저장소(비밀 보관함·DB)를 열지 못함. 다시 시도·처음부터 다시.
  storage,
}

/// 마지막 등록 실패의 종류(버튼 아래 한 줄을 고를 때).
enum RegisterError {
  /// 실패 없음.
  none,

  /// 연결 실패·서버 오류 등.
  network,

  /// 서버가 요청이 너무 많다고 함(429). `Retry-After` 동안 버튼을 잠시 끈다.
  rateLimited,

  /// 기기 안 저장(열쇠·내 정보) 실패.
  storage,
}

/// 429 에 `Retry-After` 가 없을 때 기다릴 시간.
const Duration defaultRegisterRetryAfter = Duration(seconds: 30);

/// 429 로 버튼을 끄는 가장 긴 시간(서버가 엉뚱하게 긴 값을 줘도 앱이 멈춘 듯 보이지 않게).
const Duration maxRegisterRetryAfter = Duration(minutes: 10);

/// 앱이 지금 어느 단계인지.
sealed class AppPhase {
  const AppPhase();
}

/// 부팅 중(시작 화면).
final class Booting extends AppPhase {
  const Booting();
}

/// 시작 실패.
final class BootFailed extends AppPhase {
  const BootFailed(this.kind);
  final BootFailureKind kind;
}

/// 이름 정하기. [prefill] 은 등록 전에 꺼졌을 때 저장된 이름.
final class NeedsName extends AppPhase {
  const NeedsName({this.prefill});
  final String? prefill;
}

/// 준비 끝(대화 목록).
final class Ready extends AppPhase {
  const Ready();
}

/// 신분 열쇠·내 정보 저장(실제로는 [IdentityRepo]).
abstract interface class ProfileStore {
  Future<IdentityKeys?> loadKeys();
  Future<MyProfile?> load();
  Future<void> saveKeys(IdentityKeys keys);
  Future<void> save(MyProfile profile);
}

/// [IdentityRepo] 를 [ProfileStore] 로.
class RepoProfileStore implements ProfileStore {
  RepoProfileStore(this._repo);
  final IdentityRepo _repo;

  @override
  Future<IdentityKeys?> loadKeys() => _repo.loadKeys();

  @override
  Future<MyProfile?> load() => _repo.load();

  @override
  Future<void> saveKeys(IdentityKeys keys) => _repo.saveKeys(keys);

  @override
  Future<void> save(MyProfile profile) => _repo.save(profile);
}

/// 부팅이 끝난 저장소 묶음(앱이 켜져 있는 동안).
abstract interface class AppSession {
  /// 이번 부팅에서 저장소를 새로 시작했다면 그 까닭.
  ResetReason get resetReason;

  ProfileStore get profile;

  /// 앱 시계(되감기 막기).
  Clock get clock;

  /// 기기 시계(서버 시각으로 최고 시각을 낮출지 판단할 때).
  Clock get deviceClock;

  /// 서버 시각으로 최고 시각을 고치는 쪽.
  HighWaterControl get highWater;

  /// 최고 시각 1분 저장 시작 + 앱이 뒤로 갈 때 저장하도록 등록.
  void startLifecycle();

  /// 앱이 앞으로 왔을 때(지난 것 지우기·하루 한 번 VACUUM·타이머).
  Future<void> onResume();

  /// 끝내기(저장 멈춤·관찰 해제·만료 엔진 끄기·DB 닫기).
  Future<void> close();
}

/// 실제 저장소([BootResult])로 만든 [AppSession].
class StorageSession implements AppSession, HighWaterControl {
  StorageSession(this._r, {required this.deviceClock});

  final BootResult _r;

  @override
  final Clock deviceClock;

  late final ProfileStore _profile = RepoProfileStore(_r.storage.identity);
  bool _observing = false;
  int? _maxServerSeen;

  @override
  ResetReason get resetReason => _r.resetReason;

  /// 열린 저장소(친구 연결·받기·보내기, S5).
  Storage get storage => _r.storage;

  /// 만료 엔진이 무언가 지웠을 때(대화 화면 다시 그리기, S6a).
  Stream<void> get expiryChanges => _r.engine.changes;

  @override
  ProfileStore get profile => _profile;

  @override
  Clock get clock => _r.clock;

  @override
  HighWaterControl get highWater => this;

  @override
  int get highWaterMs => _r.clock.highWaterMs;

  // 상식 범위 밖의 시각으로는 최고 시각을 바꾸지 않는다(ServerTime 이 이미 거르지만 한 번 더).
  @override
  Future<void> raiseTo(int ms) async {
    if (!isPlausibleServerNow(ms)) return;
    _r.clock.raiseHighWaterTo(ms);
    await _r.highWater.save();
    await _r.engine.sweep();
  }

  @override
  Future<void> lowerTo(int ms) async {
    if (!isPlausibleServerNow(ms)) return;
    _r.clock.lowerHighWaterTo(ms);
    await _r.highWater.save();
    await _r.engine.scheduleNext();
  }

  @override
  Future<int> maxServerSeen() async {
    final cached = _maxServerSeen;
    if (cached != null) return cached;
    final v = await _r.storage.settings.getInt(SettingKeys.maxServerSeen);
    return _maxServerSeen = (v != null && isPlausibleServerNow(v)) ? v : 0;
  }

  @override
  Future<void> recordServerSeen(int ms) async {
    if (!isPlausibleServerNow(ms)) return;
    if (ms <= await maxServerSeen()) return;
    await _r.storage.settings.setInt(SettingKeys.maxServerSeen, ms);
    _maxServerSeen = ms;
  }

  @override
  void startLifecycle() {
    if (_observing) return;
    _observing = true;
    _r.highWater.start();
    WidgetsBinding.instance.addObserver(_r.highWater);
  }

  @override
  Future<void> onResume() => _r.engine.onResume();

  @override
  Future<void> close() async {
    _r.highWater.stop();
    if (_observing) {
      WidgetsBinding.instance.removeObserver(_r.highWater);
      _observing = false;
    }
    try {
      await _r.highWater.save();
    } catch (_) {
      // 닫는 중 저장 실패는 무시(1분마다 저장해 두었음).
    }
    await _r.engine.dispose();
    await _r.storage.close();
  }
}

/// 저장소를 여는 함수(실제: Bootstrap.run → [StorageSession]).
typedef BootFn = Future<AppSession> Function();

/// 기기 안의 앱 데이터를 모두 지우는 함수("처음부터 다시").
typedef WipeFn = Future<void> Function();

/// 서버 클라이언트를 만드는 함수.
typedef ApiFactory = ApiClient Function(AppConfig config, ServerTime time);

/// 준비가 끝났을 때(등록 완료) 친구 연결·받기·보내기 묶음을 만드는 함수(S5).
typedef BackendFactory =
    PairingBackend Function(
      AppSession session,
      ApiClient api,
      ServerTime time,
      AppConfig config,
    );

/// 알림 등록기가 쓸 저장소를 만드는 함수(S10b). 실제: 기기 DB settings.
typedef PushStoreFactory = PushStateStore Function(AppSession session);

/// "모두 지우기"(S11a)에서 서버 기기 지우기를 기다리는 가장 긴 시간. 요청 하나 한도(15초)에 여유를 둔다.
const Duration deleteServerTimeout = Duration(seconds: 20);

/// 시작 상태 기계.
class AppController extends ChangeNotifier with WidgetsBindingObserver {
  AppController({
    required this.config,
    required BootFn boot,
    required ApiFactory api,
    required WipeFn wipe,
    BackendFactory? backend,
    Push? push,
    PushStoreFactory? pushStore,
    WipeMarker? wipeMarker,
  }) : _bootFn = boot,
       _apiFactory = api,
       _wipe = wipe,
       _backendFactory = backend,
       _push = push,
       _pushStoreFactory = pushStore,
       _wipeMarker = wipeMarker;

  final ConfigResult config;
  final BootFn _bootFn;
  final ApiFactory _apiFactory;
  final WipeFn _wipe;
  final BackendFactory? _backendFactory;

  // "지우는 중" 표시(S11a 넓은 검정 3번). null 이면(기존 시험) 표시 없이 지운다.
  final WipeMarker? _wipeMarker;

  // 알림(S10b). [_push] 가 null 이면(기존 시험) 알림 일은 아무것도 하지 않는다.
  final Push? _push;
  final PushStoreFactory? _pushStoreFactory;
  PushRegistrar? _pushRegistrar;
  StreamSubscription<RoomChange>? _roomChangesSub;

  AppPhase _phase = const Booting();
  PairingBackend? _backend;
  bool _foreground = true;
  AppSession? _session;
  ApiClient? _api;
  ServerTime? _time;
  bool _registering = false;
  RegisterError _registerError = RegisterError.none;
  Timer? _retryAfterTimer;
  bool _wiping = false;
  bool _wipeFailed = false;
  bool _started = false;
  bool _disposed = false;

  AppPhase get phase => _phase;

  /// 등록 중(버튼 비활성).
  bool get registering => _registering;

  /// 마지막 등록이 실패(버튼 아래 한 줄).
  bool get registerFailed => _registerError != RegisterError.none;

  /// 마지막 등록 실패의 종류.
  RegisterError get registerError => _registerError;

  /// 429 를 받아 `Retry-After` 동안 기다리는 중(버튼 비활성).
  bool get registerWaiting => _retryAfterTimer != null;

  /// "처음부터 다시" 중.
  bool get wiping => _wiping;

  /// "처음부터 다시" 지우기가 실패(같은 화면에 한 줄).
  bool get wipeFailed => _wipeFailed;

  /// 지금 쓰는 서버 클라이언트(부팅 뒤).
  ApiClient? get api => _api;

  /// 서버 시각(부팅 뒤).
  ServerTime? get serverTime => _time;

  /// 부팅 뒤의 저장소.
  AppSession? get session => _session;

  /// 친구 연결·받기·보내기(준비가 끝난 뒤, S5). 만드는 함수가 없으면(S4 시험) null.
  PairingBackend? get backend => _backend;

  /// 알림 토큰 등록기(준비가 끝난 뒤, S10b). 알림이 없으면 null.
  PushRegistrar? get pushRegistrar => _pushRegistrar;

  /// 알림 채널(S11b: 알림 안내 화면의 "설정 열기"). 없으면 null.
  Push? get push => _push;

  void _set(AppPhase p) {
    if (_disposed) return;
    if (p is Ready) _ensureBackend();
    _phase = p;
    if (p is Ready) _ensurePush();
    notifyListeners();
  }

  // ------------------------------------------------------------ 알림(S10b)

  // 준비가 끝나면 한 번 만든다: 토큰 등록기 + 방 바뀜 듣기(첫 친구 연결 뒤 권한 묻기).
  // 그리고 바로 한 번 돌린다(앱을 켠 것도 "앞으로 옴").
  void _ensurePush() {
    final push = _push;
    final s = _session;
    final api = _api;
    if (push == null || _pushRegistrar != null || s == null || api == null) {
      return;
    }
    PushStateStore store;
    try {
      store = _pushStoreFactory?.call(s) ?? MemoryPushStateStore();
    } catch (_) {
      store = MemoryPushStateStore();
    }
    _pushRegistrar = PushRegistrar(
      push: push,
      api: api,
      store: store,
      clock: s.deviceClock,
      withAuth: (use) => _withDeviceAuth(s, use),
    );
    _roomChangesSub = _backend?.changes.listen((_) => _maybeAskPush());
    _pushOnForeground();
  }

  // 내 신분 열쇠·배달 토큰으로 서명 정보를 잠깐 만든다. 다 쓰면 열쇠·토큰을 지운다.
  static Future<void> _withDeviceAuth(
    AppSession s,
    Future<void> Function(DeviceAuth auth) use,
  ) async {
    final keys = await s.profile.loadKeys();
    final me = await s.profile.load();
    final raw = me?.deliveryToken;
    if (keys == null || raw == null || raw.length != deliveryTokenLength) {
      keys?.destroy();
      if (raw != null) wipe(raw);
      throw StateError('내 열쇠 없음');
    }
    final token = SecretBytes.adopt(raw);
    try {
      await use(await DeviceAuth.fromToken(keys, token));
    } finally {
      token.destroy();
      keys.destroy();
    }
  }

  // 앱이 앞으로 왔을 때(준비 뒤): 토큰 확인 + (아직이면) 권한 묻기.
  void _pushOnForeground() {
    final reg = _pushRegistrar;
    if (reg == null || _disposed) return;
    unawaited(reg.sync());
    _maybeAskPush();
  }

  // 첫 친구 연결 뒤 한 번 권한을 묻는다: 방이 하나라도 있고 앱이 앞에 있을 때만.
  // (내가 연결한 쪽뿐 아니라 상대가 내 QR·초대로 연결해 방이 생긴 쪽도 — 방 바뀜을 듣는다.)
  void _maybeAskPush() {
    final reg = _pushRegistrar;
    if (reg == null || reg.askDone || _disposed) return;
    unawaited(
      reg.askIfNeeded(() async {
        final b = _backend;
        if (!_foreground || _disposed || _phase is! Ready || b == null) {
          return false;
        }
        try {
          return (await b.rooms()).isNotEmpty;
        } catch (_) {
          return false;
        }
      }),
    );
  }

  // 화면에 떠 있는 알림을 모두 지운다(앞으로 올 때마다, 준비 전에도 — 알림엔 내용이 없음).
  void _clearNotifications() {
    final push = _push;
    if (push == null) return;
    unawaited(() async {
      try {
        await push.clearAll();
      } catch (_) {}
    }());
  }

  // 준비가 끝나면 한 번 만든다(실시간 연결·폴링 예비·outbox 보내기 시작, S6a).
  void _ensureBackend() {
    final f = _backendFactory;
    final s = _session;
    final api = _api;
    final time = _time;
    final cfg = config.config;
    if (_backend != null || f == null || s == null || api == null) return;
    if (time == null || cfg == null) return;
    try {
      final b = _backend = f(s, api, time, cfg);
      b.setForeground(_foreground);
    } catch (_) {
      // 만들지 못하면 친구 연결 없이 대화 목록만(내용은 남기지 않음).
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// 시작한다(한 번).
  Future<void> start() async {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    // 앱을 켠 것도 앞으로 온 것: 남은 알림을 지운다(S10b).
    _clearNotifications();
    final cfg = config.config;
    if (cfg == null) {
      _set(const BootFailed(BootFailureKind.config));
      return;
    }
    await _boot(cfg);
  }

  Future<void> _boot(AppConfig cfg) async {
    _set(const Booting());
    // 앞 실행이 "모두 지우기" 도중 꺼졌으면 무엇보다 먼저 지우기를 끝낸다(받기·보내기·알림 등록 전에).
    if (await _wipePending()) {
      if (!await _resumeWipe(cfg)) {
        if (!_disposed) _set(const BootFailed(BootFailureKind.storage));
        return;
      }
      if (_disposed) return;
    }
    final AppSession s;
    try {
      s = await _bootFn();
    } catch (_) {
      // BootstrapException·보관함 오류·DB 열기 예외 등. 내용은 내지 않는다.
      _set(const BootFailed(BootFailureKind.storage));
      return;
    }
    if (_disposed) {
      await s.close();
      return;
    }
    final AppPhase next;
    try {
      next = await _decide(s);
    } catch (_) {
      await _closeQuietly(s);
      _set(const BootFailed(BootFailureKind.storage));
      return;
    }
    if (_disposed) {
      await _closeQuietly(s);
      return;
    }
    _session = s;
    final time = _time = ServerTime(
      clock: s.clock,
      deviceClock: s.deviceClock,
      control: s.highWater,
    );
    _api = _apiFactory(cfg, time);
    s.startLifecycle();
    _set(next);
  }

  Future<AppPhase> _decide(AppSession s) async {
    if (s.resetReason != ResetReason.none) return const NeedsName();
    final keys = await s.profile.loadKeys();
    final me = await s.profile.load();
    final hasKeys = keys != null;
    keys?.destroy();
    final token = me?.deliveryToken;
    if (token != null) wipe(token);
    if (!hasKeys || me == null) return const NeedsName();
    if (me.registered) return const Ready();
    return NeedsName(prefill: me.name);
  }

  Future<void> _closeQuietly(AppSession s) async {
    try {
      await s.close();
    } catch (_) {}
  }

  /// 시작 실패 화면의 "다시 시도".
  Future<void> retryBoot() async {
    final cfg = config.config;
    if (cfg == null || _phase is! BootFailed || _wiping) return;
    _wipeFailed = false;
    await _boot(cfg);
  }

  /// 시작 실패 화면의 "처음부터 다시"(확인 대화상자를 거친 뒤): 모두 지우고 다시 부팅.
  Future<void> startOver() async {
    final cfg = config.config;
    if (cfg == null || _phase is! BootFailed || _wiping) return;
    _wiping = true;
    _wipeFailed = false;
    _notify();
    try {
      await _wipe();
      // "모두 지우기"를 이어 하다 실패해 여기로 왔을 수 있다: 다 지웠으니 표시도 지운다.
      await _wipeMarker?.clear();
    } catch (_) {
      _wiping = false;
      _wipeFailed = true;
      _notify();
      return;
    }
    _wiping = false;
    // 기기 데이터를 지웠다: 떠 있는 알림도 지운다(서버 쪽 토큰은 기기 삭제와 함께 사라짐, S10b).
    _clearNotifications();
    await _boot(cfg);
  }

  /// 설정의 "모두 지우기"(S11a, 확인 대화상자를 거친 뒤). 준비 상태에서만, 지우는 중이면 아무것도 안 함.
  ///
  /// 순서(docs/stages/S11.md, S11a 넓은 검정 1~3·7·8번으로 고침):
  /// ① 시작 화면으로 ② 기기에 "지우는 중" 표시(중간에 꺼지면 다음 부팅이 이어서 지움)
  /// ③ **지금 서버 클라이언트를 닫는다** — 진행 중인 가져오기·ack·사진 내려받기·알림 토큰 등록이 바로 끊기고,
  ///    닫힌 클라이언트는 `unknown_device` 를 받아도 재등록하지 않는다(지운 기기가 서버에 되살아나지 않게)
  /// ④ 받기·보내기·실시간·알림 등록기를 멈추고 도는 가져오기가 끝나기를 기다림(이미 끊겨 곧 끝남)
  /// ⑤ **새 서버 클라이언트**로 `DELETE /v1/devices/me`(재등록 없음, 최대 20초) — 이 요청 앞에 옛 클라이언트의
  ///    요청은 모두 끝났거나 끊겼다 ⑥ DB 닫기 ⑦ 기기 안 전부 지우기 ⑧ 기기의 알림 토큰 버리기·떠 있는 알림 지우기
  /// ⑨ 표시 지우기 ⑩ 다시 부팅 → 이름 화면.
  /// ⑤가 실패해도(연결 없음·서버 오류) ⑦은 한다(제안 — 서버 기기는 90일 미사용 청소로 지워짐).
  /// ⑦이 실패하면 시작 실패 화면(저장 오류)으로 — 거기서 "처음부터 다시"로 다시 지울 수 있고, 표시가 남아 있으므로
  /// 앱을 다시 켜도 지우기를 다시 한다.
  /// 쌓인 화면(설정 등)은 부르는 쪽이 먼저 닫는다.
  Future<void> deleteEverything() async {
    final cfg = config.config;
    final s = _session;
    final api = _api;
    final time = _time;
    if (cfg == null ||
        _phase is! Ready ||
        _wiping ||
        s == null ||
        api == null ||
        time == null) {
      return;
    }
    _wiping = true;
    _wipeFailed = false;
    _set(const Booting());
    try {
      await _wipeMarker?.set();
    } catch (_) {
      // 표시를 못 써도 지우기는 한다(꺼지면 이어 하지 못할 뿐).
    }
    _api = null;
    _time = null;
    try {
      api.close();
    } catch (_) {}
    await _stopBackend();
    await _deleteOnServer(cfg, s, time);
    _session = null;
    await _closeQuietly(s);
    if (_disposed) return;
    if (!await _wipeLocal()) {
      _wiping = false;
      if (!_disposed) _set(const BootFailed(BootFailureKind.storage));
      return;
    }
    _wiping = false;
    if (_disposed) return;
    await _boot(cfg);
  }

  // 새 서버 클라이언트로 서버의 내 기기를 지운다(재등록 없음). 실패는 조용히(서버 기기는 90일 청소로 지워짐).
  Future<void> _deleteOnServer(
    AppConfig cfg,
    AppSession s,
    ServerTime time,
  ) async {
    ApiClient? fresh;
    try {
      final f = fresh = _apiFactory(cfg, time);
      await _withDeviceAuth(
        s,
        (auth) => f.deleteMe(auth),
      ).timeout(deleteServerTimeout);
    } catch (_) {
      // 서버에 닿지 못함·내 열쇠 없음: 기기 안은 그래도 지운다(내용은 남기지 않음).
    } finally {
      try {
        fresh?.close();
      } catch (_) {}
    }
  }

  // 기기 안을 모두 지우고 알림 토큰·떠 있는 알림을 지운 뒤 "지우는 중" 표시를 지운다. 기기 안 지우기가 실패하면 false.
  Future<bool> _wipeLocal() async {
    try {
      await _wipe();
    } catch (_) {
      return false;
    }
    final push = _push;
    if (push != null) {
      try {
        await push.deleteToken();
      } catch (_) {}
    }
    _clearNotifications();
    try {
      await _wipeMarker?.clear();
    } catch (_) {
      // 다음 부팅이 한 번 더 지운다(지울 것이 없으므로 같은 결과).
    }
    return true;
  }

  Future<bool> _wipePending() async {
    final m = _wipeMarker;
    if (m == null) return false;
    try {
      return await m.isSet();
    } catch (_) {
      return true;
    }
  }

  // 앞 실행의 "모두 지우기"를 이어서 끝낸다: 저장소를 열 수 있으면 서버에 기기 지우기를 한 번(재등록 없이) 보내고,
  // 기기 안을 지운다. 받기·보내기·알림 등록은 시작하지 않는다. 기기 안 지우기가 실패하면 false.
  Future<bool> _resumeWipe(AppConfig cfg) async {
    _wiping = true;
    try {
      AppSession? s;
      try {
        s = await _bootFn();
      } catch (_) {
        s = null; // 열지 못함: 서버 지우기 없이 기기 안만 지운다.
      }
      if (s != null) {
        if (s.resetReason == ResetReason.none) {
          final time = ServerTime(
            clock: s.clock,
            deviceClock: s.deviceClock,
            control: s.highWater,
          );
          await _deleteOnServer(cfg, s, time);
        }
        await _closeQuietly(s);
      }
      return await _wipeLocal();
    } finally {
      _wiping = false;
    }
  }

  // 받기·보내기·실시간 연결·알림 등록기를 멈춘다(모두 지우기·끝내기).
  Future<void> _stopBackend() async {
    final sub = _roomChangesSub;
    _roomChangesSub = null;
    try {
      await sub?.cancel();
    } catch (_) {}
    final reg = _pushRegistrar;
    _pushRegistrar = null;
    // 기다리지 않는다: 네이티브 토큰 받기가 오래 걸릴 수 있고, 서버 클라이언트는 이미 닫혀 보내지 못한다.
    if (reg != null) unawaited(reg.stop());
    final backend = _backend;
    _backend = null;
    try {
      await backend?.close();
    } catch (_) {}
  }

  /// 화면 2 "시작하기". [rawName] 은 입력 그대로(여기서 정리한다).
  ///
  /// 순서: ① 신분 열쇠·배달 토큰 만들기(등록 전에 꺼졌던 경우는 있는 것을 다시 씀)
  /// ② 열쇠 저장 ③ 내 정보 저장(등록 전) ④ 서버 등록 ⑤ 내 정보 저장(등록 끝) ⑥ 대화 목록.
  /// 토큰을 서버에 보내기 **전에** 저장해야 꺼졌다 켜져도 같은 토큰으로 다시 등록할 수 있다.
  Future<void> register(String rawName) async {
    final s = _session;
    final api = _api;
    if (_registering ||
        registerWaiting ||
        _phase is! NeedsName ||
        s == null ||
        api == null) {
      return;
    }
    final name = canonicalizeName(rawName);
    if (!isValidName(name)) return;
    _registering = true;
    _registerError = RegisterError.none;
    _notify();

    IdentityKeys? keys;
    SecretBytes? token;
    Uint8List? tokenCopy;
    var ok = false;
    var error = RegisterError.none;
    Duration? retryAfter;
    try {
      final store = s.profile;
      keys = await store.loadKeys();
      final existing = await store.load();
      final oldToken = existing?.deliveryToken;
      if (keys != null &&
          existing != null &&
          !existing.registered &&
          oldToken != null &&
          oldToken.length == deliveryTokenLength) {
        // 등록 전에 꺼졌던 경우: 같은 열쇠·같은 토큰. 이름만 바뀌었으면 고쳐 둔다.
        token = SecretBytes.adopt(oldToken);
        if (existing.name != name) {
          tokenCopy = token.copyBytes();
          await store.save(
            MyProfile(name: name, deliveryToken: tokenCopy, registered: false),
          );
          wipe(tokenCopy);
        }
      } else {
        if (oldToken != null) wipe(oldToken);
        keys?.destroy();
        keys = await IdentityKeys.generate();
        token = newDeliveryToken();
        await store.saveKeys(keys);
        tokenCopy = token.copyBytes();
        await store.save(
          MyProfile(name: name, deliveryToken: tokenCopy, registered: false),
        );
        wipe(tokenCopy);
      }
      final auth = await DeviceAuth.fromToken(keys, token);
      await api.register(auth);
      tokenCopy = token.copyBytes();
      await store.save(
        MyProfile(name: name, deliveryToken: tokenCopy, registered: true),
      );
      ok = true;
    } on ApiException catch (e) {
      // 네트워크·429·5xx. 열쇠·토큰은 저장돼 있으므로 다시 누르면 같은 것으로 등록.
      if (e.kind == ApiErrorKind.rateLimited) {
        error = RegisterError.rateLimited;
        retryAfter = e.retryAfter ?? defaultRegisterRetryAfter;
      } else {
        error = RegisterError.network;
      }
    } catch (_) {
      // 기기 안 저장 실패 등(내용은 내지 않음).
      error = RegisterError.storage;
    } finally {
      if (tokenCopy != null) wipe(tokenCopy);
      token?.destroy();
      keys?.destroy();
      _registering = false;
    }
    if (_disposed) return;
    if (ok) {
      _set(const Ready());
    } else {
      _registerError = error;
      final wait = retryAfter;
      if (wait != null) {
        _retryAfterTimer?.cancel();
        _retryAfterTimer = Timer(
          wait > maxRegisterRetryAfter ? maxRegisterRetryAfter : wait,
          () {
            _retryAfterTimer = null;
            _notify();
          },
        );
      }
      _notify();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final fg = state == AppLifecycleState.resumed;
    if (fg != _foreground &&
        (fg ||
            state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden)) {
      _foreground = fg;
      _backend?.setForeground(fg);
      if (!fg) {
        // 앞에 있는 동안 기기가 다시 등록됐으면(서버가 기기를 잊음 → 토큰 없음) 뒤로 가기 전에 토큰을 다시 넣는다.
        // 재등록이 없으면 아무 호출도 하지 않는다.
        final reg = _pushRegistrar;
        if (reg != null && !_disposed) unawaited(reg.syncIfReregistered());
      }
    }
    if (state == AppLifecycleState.resumed) {
      _clearNotifications();
      _pushOnForeground();
      final s = _session;
      if (s != null) {
        unawaited(
          s.onResume().catchError((Object _) {
            // 지우기 실패는 만료 엔진이 다시 시도한다(내용은 남기지 않음).
          }),
        );
      }
    }
  }

  /// 앱 위젯이 사라질 때: 관찰 해제·서버 연결 닫기·저장소 닫기.
  Future<void> shutdown() async {
    if (_disposed) return;
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _retryAfterTimer?.cancel();
    _retryAfterTimer = null;
    // 서버 클라이언트를 먼저 닫아 진행 중 요청을 끊는다(멈추기가 그 요청을 오래 기다리지 않게).
    final api = _api;
    _api = null;
    try {
      api?.close();
    } catch (_) {}
    await _stopBackend();
    final s = _session;
    _session = null;
    if (s != null) await _closeQuietly(s);
  }

  @override
  void dispose() {
    unawaited(shutdown());
    super.dispose();
  }
}
