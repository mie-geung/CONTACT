// 실시간 연결(PROTOCOL 3.4, S6a): 서버가 "새 봉투가 왔어요"(`new`)만 알려 주는 WebSocket.
//
// - 주소: 서버 주소의 https → wss(http → ws, 개발용) + `/v1/ws`. 업그레이드 요청은 4장 방식으로 서명한다
//   (`GET`, `/v1/ws`, 빈 본문). `Origin` 헤더는 보내지 않는다(서버가 400). 압축 제안 없음.
// - 받은 텍스트 프레임이 `{"t":"ready",...}`·`{"t":"new"}` 이면 가져오기를 부탁한다. 그 밖(모양이 다름,
//   1KiB 넘음, 바이너리)은 조용히 무시한다. 앱은 아무것도 보내지 않는다. `ready.now` 는 왕복 시간을 모르므로
//   시계 고치기에 쓰지 않는다.
// - `ready` 를 받으면 outbox 도 보낸다(연결이 돌아왔으니). 다시 연결 간격은 연결이 [realtimeStableAfter](30초)
//   동안 살아 있어야 처음(1초)으로 되돌린다 — `ready` 직후마다 끊는 서버(재시작 중, 같은 기기 연결을 서로
//   밀어내는 두 실행체 등)에서 1초마다 연결·가져오기·보내기를 끝없이 하지 않게(S6a 넓은 검정 7번).
// - 업그레이드가 [IoRealtimeConnector.timeout] 안에 끝나지 않으면 포기하되, 늦게라도 열린 소켓은 바로 닫는다
//   (듣는 이 없는 연결이 서버 자리를 차지하지 않게, S6a 넓은 검정 10번).
// - 끊기면(닫는 코드와 상관없이) 1, 2, 4 … 최대 60초에 무작위 0~20% 를 더해 다시 연결한다(여러 기기가
//   한꺼번에 몰리지 않게, 제안). 업그레이드 실패(dart:io 는 401·429 본문을 주지 않음)도 같은 간격으로 다시
//   연결하고 **가져오기를 한 번** 부탁한다 — 보통 요청이 `clock_skew`(시계 차이 고침)·`unknown_device`
//   (재등록)를 처리해 주기 때문이다.
// - 죽은 연결: ping 30초(답이 없으면 dart:io 가 닫음 → 다시 연결).
// - 앱이 앞에 있고 준비됐을 때만 연결한다([setActive]). 뒤로 가면 닫고(코드 1000) 다시 연결 타이머도 끈다.
// - 서명 헤더·주소는 로그에 찍지 않는다. 연결 객체의 toString 에 값이 없다.
//
// 실제 연결은 [RealtimeConnector] 인터페이스 뒤에 둔다(시험은 가짜).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// 받는 프레임의 최대 크기(서버 한도와 같음, 3.4).
const int maxRealtimeFrameBytes = 1024;

/// 죽은 연결을 알아채는 ping 간격.
const Duration realtimePingInterval = Duration(seconds: 30);

/// 연결이 이만큼 살아 있으면 다시 연결 간격을 처음으로 되돌린다.
const Duration realtimeStableAfter = Duration(seconds: 30);

/// 다시 연결 간격의 최댓값(흔들기 전).
const Duration realtimeMaxBackoff = Duration(seconds: 60);

/// 다시 연결 간격: 1, 2, 4 … 최대 60초에 [jitter](0 이상 1 미만)만큼 0~20% 를 더한다.
Duration realtimeBackoff(int attempt, double jitter) {
  final base = attempt >= 6 ? 60 : (1 << attempt);
  final s = base > 60 ? 60 : base;
  final j = jitter < 0 ? 0.0 : (jitter >= 1 ? 0.999999 : jitter);
  return Duration(milliseconds: (s * 1000 * (1 + 0.2 * j)).round());
}

/// 서버 주소(origin)로 실시간 연결 주소를 만든다. https → wss, http → ws.
Uri realtimeUrl(String origin) {
  final o = Uri.parse(origin);
  final scheme = switch (o.scheme) {
    'https' => 'wss',
    'http' => 'ws',
    _ => throw ArgumentError('서버 주소 모양'),
  };
  return Uri(
    scheme: scheme,
    host: o.host,
    port: o.hasPort ? o.port : null,
    path: realtimePath,
  );
}

/// 실시간 연결 경로(서명할 때도 이 글자 그대로).
const String realtimePath = '/v1/ws';

/// 열린 연결 하나.
abstract interface class RealtimeSocket {
  /// 받은 프레임(`String` = 텍스트, `List<int>` = 바이너리). 끊기면 끝난다.
  Stream<Object?> get frames;

  /// 닫는다.
  Future<void> close(int code);
}

/// 연결을 여는 쪽(실제: dart:io WebSocket, 시험: 가짜).
abstract interface class RealtimeConnector {
  /// [url] 로 [headers](서명 헤더)를 붙여 업그레이드한다. 실패하면 예외.
  Future<RealtimeSocket> connect(Uri url, Map<String, String> headers);
}

/// dart:io 로 여는 실제 연결.
class IoRealtimeConnector implements RealtimeConnector {
  const IoRealtimeConnector({this.timeout = const Duration(seconds: 15)});

  /// 업그레이드가 끝날 때까지 기다리는 시간.
  final Duration timeout;

  @override
  Future<RealtimeSocket> connect(Uri url, Map<String, String> headers) async {
    final pending = WebSocket.connect(
      url.toString(),
      headers: headers,
      compression: CompressionOptions.compressionOff,
    );
    final WebSocket ws;
    try {
      ws = await pending.timeout(timeout);
    } on TimeoutException {
      // timeout 은 연결 시도 자체를 멈추지 않는다: 늦게 열리면 바로 닫는다(실패면 할 일 없음).
      unawaited(
        pending.then<void>(
          (w) => w.close(1000).then<void>((_) {}, onError: (Object _) {}),
          onError: (Object _) {},
        ),
      );
      rethrow;
    }
    ws.pingInterval = realtimePingInterval;
    return _IoSocket(ws);
  }

  @override
  String toString() => 'IoRealtimeConnector(…)';
}

class _IoSocket implements RealtimeSocket {
  _IoSocket(this._ws);
  final WebSocket _ws;

  @override
  Stream<Object?> get frames => _ws;

  @override
  Future<void> close(int code) => _ws.close(code);

  @override
  String toString() => 'RealtimeSocket(…)';
}

/// 실시간 연결을 유지하는 쪽.
class RealtimeClient {
  RealtimeClient({
    required this.connector,
    required this.url,
    required this.signHeaders,
    required this.onSignal,
    this.onReady,
    this.onUpgradeFailed,
    this.onConnectedChanged,
    Random? random,
  }) : _random = random ?? Random();

  final RealtimeConnector connector;
  final Uri url;

  /// 업그레이드 요청 서명 헤더(`GET /v1/ws`, 빈 본문). 매번 새 nonce·새 시각.
  final Future<Map<String, String>> Function() signHeaders;

  /// `ready`·`new` 를 받았을 때(가져오기 부탁).
  final void Function() onSignal;

  /// `ready` 를 받았을 때(outbox 보내기).
  final void Function()? onReady;

  /// 업그레이드가 실패했을 때(가져오기 한 번 — 보통 요청이 clock_skew·unknown_device 를 처리).
  final void Function()? onUpgradeFailed;

  /// 연결이 쓸 수 있게 됨(`ready` 받음)/끊김. 폴링 예비를 끄고 켤 때 쓴다.
  final void Function(bool connected)? onConnectedChanged;

  final Random _random;

  bool _active = false;
  bool _disposed = false;
  int _attempt = 0;
  int _generation = 0;
  bool _connecting = false;
  bool _connected = false;
  RealtimeSocket? _socket;
  StreamSubscription<Object?>? _sub;
  Timer? _retry;
  Timer? _stable;

  /// `ready` 를 받은 연결이 열려 있는지.
  bool get connected => _connected;

  /// 다시 연결 타이머가 걸려 있는지(시험용).
  bool get retryScheduled => _retry != null;

  /// 지금까지 실패한 연속 횟수(다음 간격을 정함, 시험용).
  int get attempt => _attempt;

  /// 앱이 앞에 있고 준비됐으면 true(연결), 아니면 false(닫음).
  void setActive(bool active) {
    if (_disposed || active == _active) return;
    _active = active;
    if (active) {
      _attempt = 0;
      unawaited(_connect());
    } else {
      _generation++;
      _retry?.cancel();
      _retry = null;
      unawaited(_closeSocket(1000));
    }
  }

  Future<void> _connect() async {
    if (!_active || _disposed || _connecting || _socket != null) return;
    _retry?.cancel();
    _retry = null;
    _connecting = true;
    final gen = ++_generation;
    RealtimeSocket? socket;
    try {
      final headers = await signHeaders();
      socket = await connector.connect(url, headers);
    } catch (_) {
      socket = null;
    } finally {
      _connecting = false;
    }
    if (gen != _generation) {
      // 그사이 뒤로 갔다(또는 다시 앞으로 왔다): 이 시도는 버리고, 지금도 앞에 있으면 새로 연결한다.
      if (socket != null) {
        try {
          await socket.close(1000);
        } catch (_) {}
      }
      if (_active && !_disposed) unawaited(_connect());
      return;
    }
    if (socket == null) {
      if (!_active || _disposed) return;
      _safe(onUpgradeFailed);
      _scheduleRetry();
      return;
    }
    if (!_active || _disposed) {
      try {
        await socket.close(1000);
      } catch (_) {}
      return;
    }
    _socket = socket;
    _sub = socket.frames.listen(
      _onFrame,
      onError: (Object _) => _onClosed(socket!),
      onDone: () => _onClosed(socket!),
      cancelOnError: true,
    );
  }

  void _onFrame(Object? frame) {
    if (frame is! String || frame.length > maxRealtimeFrameBytes) return;
    if (utf8.encode(frame).length > maxRealtimeFrameBytes) return;
    final Object? m;
    try {
      m = jsonDecode(frame);
    } catch (_) {
      return;
    }
    if (m is! Map<String, dynamic>) return;
    final t = m['t'];
    if (t == 'ready') {
      // 간격은 바로 되돌리지 않고, 이 연결이 30초 살아 있으면 되돌린다.
      if (_stable == null) {
        final s = _socket;
        _stable = Timer(realtimeStableAfter, () {
          _stable = null;
          if (identical(_socket, s)) _attempt = 0;
        });
      }
      if (!_connected) {
        _connected = true;
        _safeBool(onConnectedChanged, true);
      }
      _safe(onSignal);
      _safe(onReady);
    } else if (t == 'new') {
      _safe(onSignal);
    }
  }

  void _onClosed(RealtimeSocket socket) {
    if (!identical(_socket, socket)) return;
    _socket = null;
    _sub = null;
    _setDisconnected();
    if (_active && !_disposed) _scheduleRetry();
  }

  void _setDisconnected() {
    _stable?.cancel();
    _stable = null;
    if (_connected) {
      _connected = false;
      _safeBool(onConnectedChanged, false);
    }
  }

  void _scheduleRetry() {
    _retry?.cancel();
    final wait = realtimeBackoff(_attempt, _random.nextDouble());
    if (_attempt < 30) _attempt++;
    _retry = Timer(wait, () {
      _retry = null;
      unawaited(_connect());
    });
  }

  Future<void> _closeSocket(int code) async {
    final s = _socket;
    final sub = _sub;
    _socket = null;
    _sub = null;
    _setDisconnected();
    // 듣기를 먼저 끊는다(닫힘 알림이 다시 연결을 예약하지 않게 — _onClosed 는 지금 연결이 아니면 무시하지만
    // 한 번 더 막음). 끊기의 완료는 기다리지 않는다.
    if (sub != null) unawaited(sub.cancel());
    if (s != null) {
      try {
        await s.close(code);
      } catch (_) {}
    }
  }

  static void _safe(void Function()? f) {
    if (f == null) return;
    try {
      f();
    } catch (_) {}
  }

  static void _safeBool(void Function(bool)? f, bool v) {
    if (f == null) return;
    try {
      f(v);
    } catch (_) {}
  }

  /// 끝내기.
  Future<void> dispose() async {
    _disposed = true;
    _active = false;
    _generation++;
    _retry?.cancel();
    _retry = null;
    await _closeSocket(1000);
  }

  @override
  String toString() => 'RealtimeClient(…)';
}
