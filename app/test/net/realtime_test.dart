// 실시간 연결(S6a, PROTOCOL 3.4)과 가져오기 묶기·폴링 예비(sync_service). 연결은 가짜(RealtimeConnector).

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:contact/src/net/poller.dart';
import 'package:contact/src/net/realtime.dart';
import 'package:contact/src/net/sync_service.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeSocket implements RealtimeSocket {
  final StreamController<Object?> ctrl = StreamController<Object?>();
  int? closedWith;

  @override
  Stream<Object?> get frames => ctrl.stream;

  void send(Object? frame) => ctrl.add(frame);

  /// 서버 쪽에서 끊음.
  void drop() => ctrl.close();

  @override
  Future<void> close(int code) async {
    closedWith = code;
    if (!ctrl.isClosed) await ctrl.close();
  }
}

class FakeConnector implements RealtimeConnector {
  final List<FakeSocket> sockets = [];
  final List<Map<String, String>> headers = [];
  final List<Uri> urls = [];
  int failNext = 0;
  int calls = 0;

  FakeSocket get last => sockets.last;

  @override
  Future<RealtimeSocket> connect(Uri url, Map<String, String> h) async {
    calls++;
    urls.add(url);
    headers.add(h);
    if (failNext > 0) {
      failNext--;
      throw const WebSocketException('401');
    }
    final s = FakeSocket();
    sockets.add(s);
    return s;
  }
}

/// 흔들기 없는 난수(늘 0).
class ZeroRandom implements Random {
  @override
  double nextDouble() => 0;
  @override
  int nextInt(int max) => 0;
  @override
  bool nextBool() => false;
}

class Counters {
  int signals = 0;
  int readies = 0;
  int upgradeFailures = 0;
  final List<bool> connected = [];
}

RealtimeClient client(FakeConnector c, Counters n, {Random? random}) =>
    RealtimeClient(
      connector: c,
      url: realtimeUrl('https://contact.example'),
      signHeaders: () async => {'X-Contact-Sig': 'sig'},
      onSignal: () => n.signals++,
      onReady: () => n.readies++,
      onUpgradeFailed: () => n.upgradeFailures++,
      onConnectedChanged: n.connected.add,
      random: random ?? ZeroRandom(),
    );

void main() {
  syncTests();

  test('realtime_url_and_headers', () {
    expect(
      realtimeUrl('https://contact.example').toString(),
      'wss://contact.example/v1/ws',
    );
    expect(
      realtimeUrl('http://127.0.0.1:8080').toString(),
      'ws://127.0.0.1:8080/v1/ws',
    );
    expect(() => realtimeUrl('ftp://x'), throwsArgumentError);
    fakeAsync((fa) {
      final c = FakeConnector();
      final rt = client(c, Counters());
      rt.setActive(true);
      fa.flushMicrotasks();
      expect(c.headers.single.keys, isNot(contains('Origin')));
      expect(rt.toString(), 'RealtimeClient(…)');
      rt.dispose();
      fa.flushMicrotasks();
    });
  });

  test('realtime_backoff', () {
    expect(
      [for (var i = 0; i < 9; i++) realtimeBackoff(i, 0).inSeconds],
      [1, 2, 4, 8, 16, 32, 60, 60, 60],
    );
    // 흔들기는 0~20%.
    for (var i = 0; i < 9; i++) {
      final base = realtimeBackoff(i, 0).inMilliseconds;
      final hi = realtimeBackoff(i, 0.9999).inMilliseconds;
      expect(hi, greaterThan(base));
      expect(hi, lessThanOrEqualTo((base * 1.2).round()));
    }
    // 실패가 이어지면 1·2·4 … 로 늘고, ready 를 받으면 처음으로.
    fakeAsync((fa) {
      final c = FakeConnector()..failNext = 3;
      final n = Counters();
      final rt = client(c, n);
      rt.setActive(true);
      fa.flushMicrotasks();
      expect(c.calls, 1);
      fa.elapse(const Duration(milliseconds: 999));
      expect(c.calls, 1);
      fa.elapse(const Duration(milliseconds: 1));
      expect(c.calls, 2);
      fa.elapse(const Duration(seconds: 2));
      expect(c.calls, 3);
      fa.elapse(const Duration(seconds: 4));
      expect(c.calls, 4, reason: '넷째에 성공');
      expect(n.upgradeFailures, 3);
      c.last.send('{"t":"ready","now":1}');
      fa.flushMicrotasks();
      expect(rt.connected, isTrue);
      expect(rt.attempt, 3, reason: 'ready 만으로는 간격을 되돌리지 않음');
      fa.elapse(realtimeStableAfter);
      expect(rt.attempt, 0, reason: '30초 살아 있으면 처음으로');
      // 끊기면 다시 1초부터.
      c.last.drop();
      fa.flushMicrotasks();
      expect(rt.connected, isFalse);
      fa.elapse(const Duration(seconds: 1));
      expect(c.calls, 5);
      rt.dispose();
      fa.flushMicrotasks();
    });
  });

  // ready 직후마다 끊는 서버: 간격이 1초로 되돌아가지 않고 늘어난다(S6a 넓은 검정 7번).
  test('realtime_backoff_grows_when_dropped_right_after_ready', () {
    fakeAsync((fa) {
      final c = FakeConnector();
      final n = Counters();
      final rt = client(c, n);
      rt.setActive(true);
      fa.flushMicrotasks();
      var handled = 0;
      void serveAndDrop() {
        while (handled < c.sockets.length) {
          final s = c.sockets[handled++];
          s.send('{"t":"ready","now":1}');
          fa.flushMicrotasks();
          s.drop();
          fa.flushMicrotasks();
        }
      }

      serveAndDrop();
      for (var i = 0; i < 64; i++) {
        fa.elapse(const Duration(seconds: 1));
        serveAndDrop();
      }
      // 1·2·4·8·16·32초 간격이면 64초에 연결 7번(첫 연결 포함). 되돌리면 64번 넘게.
      expect(c.calls, lessThanOrEqualTo(7));
      expect(n.readies, c.calls);
      rt.dispose();
      fa.flushMicrotasks();
    });
  });

  // 업그레이드가 시간 안에 끝나지 않으면 늦게 열린 소켓을 바로 닫는다(S6a 넓은 검정 10번, 실제 소켓).
  test('io_connector_closes_late_socket_after_timeout', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final closed = Completer<int?>();
    server.listen((req) async {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      final ws = await WebSocketTransformer.upgrade(req);
      ws.listen((_) {}, onDone: () => closed.complete(ws.closeCode));
    });
    addTearDown(() => server.close(force: true));
    const connector = IoRealtimeConnector(timeout: Duration(milliseconds: 100));
    await expectLater(
      connector.connect(
        Uri.parse('ws://127.0.0.1:${server.port}/v1/ws'),
        const {},
      ),
      throwsA(isA<TimeoutException>()),
    );
    expect(
      await closed.future.timeout(const Duration(seconds: 5)),
      1000,
      reason: '늦게 열린 연결은 앱이 닫음',
    );
  });

  test('realtime_new_triggers_fetch', () {
    fakeAsync((fa) {
      final c = FakeConnector();
      final n = Counters();
      final rt = client(c, n);
      rt.setActive(true);
      fa.flushMicrotasks();
      c.last.send('{"t":"ready","now":123}');
      fa.flushMicrotasks();
      expect(n.signals, 1, reason: 'ready 도 가져오기');
      expect(n.readies, 1, reason: 'ready 면 outbox 보내기');
      expect(n.connected, [true]);
      c.last.send('{"t":"new"}');
      c.last.send('{"t":"new"}');
      fa.flushMicrotasks();
      expect(n.signals, 3);
      expect(n.readies, 1);
      rt.dispose();
      fa.flushMicrotasks();
    });
  });

  test('realtime_ignores_bad_frames', () {
    fakeAsync((fa) {
      final c = FakeConnector();
      final n = Counters();
      final rt = client(c, n);
      rt.setActive(true);
      fa.flushMicrotasks();
      for (final f in <Object?>[
        'not json',
        '[]',
        '{"t":"other"}',
        '{"x":"new"}',
        '{"t":1}',
        '{"t":"new","pad":"${'a' * 1100}"}',
        [1, 2, 3],
        null,
      ]) {
        c.last.send(f);
      }
      fa.flushMicrotasks();
      expect(n.signals, 0);
      expect(n.readies, 0);
      expect(rt.connected, isFalse);
      expect(c.last.closedWith, isNull, reason: '이상한 프레임으로 닫지 않음');
      rt.dispose();
      fa.flushMicrotasks();
    });
  });

  test('realtime_closed_in_background', () {
    fakeAsync((fa) {
      final c = FakeConnector();
      final n = Counters();
      final rt = client(c, n);
      rt.setActive(true);
      fa.flushMicrotasks();
      c.last.send('{"t":"ready","now":1}');
      fa.flushMicrotasks();
      final s = c.last;
      rt.setActive(false);
      fa.flushMicrotasks();
      expect(s.closedWith, 1000);
      expect(rt.connected, isFalse);
      expect(n.connected, [true, false]);
      expect(rt.retryScheduled, isFalse);
      fa.elapse(const Duration(minutes: 5));
      expect(c.calls, 1, reason: '뒤에서는 다시 연결하지 않음');
      // 연결 중에 뒤로 가도 다시 연결 타이머가 남지 않는다.
      c.failNext = 1;
      rt.setActive(true);
      rt.setActive(false);
      fa.elapse(const Duration(minutes: 5));
      expect(rt.retryScheduled, isFalse);
      expect(c.calls, 2);
      // 앞으로 오면 다시 연결.
      rt.setActive(true);
      fa.flushMicrotasks();
      expect(c.calls, 3);
      rt.dispose();
      fa.flushMicrotasks();
      expect(c.last.closedWith, 1000);
    });
  });

  test('realtime_upgrade_failure_triggers_fetch', () {
    fakeAsync((fa) {
      final c = FakeConnector()..failNext = 1;
      final n = Counters();
      final rt = client(c, n);
      rt.setActive(true);
      fa.flushMicrotasks();
      expect(n.upgradeFailures, 1);
      expect(rt.retryScheduled, isTrue);
      fa.elapse(const Duration(seconds: 1));
      expect(c.calls, 2);
      rt.dispose();
      fa.flushMicrotasks();
    });
    // 서명 만들기가 실패해도 같은 길(가져오기 한 번 + 다시 연결).
    fakeAsync((fa) {
      final c = FakeConnector();
      final n = Counters();
      final rt = RealtimeClient(
        connector: c,
        url: realtimeUrl('https://contact.example'),
        signHeaders: () async => throw StateError('열쇠 없음'),
        onSignal: () => n.signals++,
        onUpgradeFailed: () => n.upgradeFailures++,
        random: ZeroRandom(),
      );
      rt.setActive(true);
      fa.flushMicrotasks();
      expect(n.upgradeFailures, 1);
      expect(c.calls, 0);
      rt.dispose();
      fa.flushMicrotasks();
    });
  });

  test('fetch_request_during_fetch_runs_again', () {
    fakeAsync((fa) {
      var runs = 0;
      final gate = <Completer<void>>[];
      final p = ForegroundPoller(
        task: () {
          runs++;
          final c = Completer<void>();
          gate.add(c);
          return c.future;
        },
        interval: const Duration(hours: 1),
      );
      p.setReady(true);
      fa.flushMicrotasks();
      expect(runs, 1);
      // 도는 동안 세 번 부탁 → 끝난 뒤 한 번만 더.
      final waits = [p.runNow(), p.runNow(), p.runNow()];
      var done = false;
      Future.wait(waits).then((_) => done = true);
      gate.last.complete();
      fa.flushMicrotasks();
      expect(runs, 2);
      expect(done, isFalse, reason: '"한 번 더"가 끝나야 끝남');
      gate.last.complete();
      fa.flushMicrotasks();
      expect(runs, 2);
      expect(done, isTrue);
      expect(p.running, isFalse);
      p.dispose();
    });
  });
}

class FakeFlusher implements OutboxFlusher {
  int starts = 0;
  int stops = 0;
  int flushes = 0;
  @override
  void start() => starts++;
  @override
  void stop() => stops++;
  @override
  Future<void> flush() async => flushes++;
}

void syncTests() {
  test('polling_only_without_realtime', () {
    fakeAsync((fa) {
      final c = FakeConnector();
      final f = FakeFlusher();
      var fetches = 0;
      final sync = SyncService(
        fetch: () async => fetches++,
        sender: f,
        realtime: (s) => RealtimeClient(
          connector: c,
          url: realtimeUrl('https://contact.example'),
          signHeaders: () async => const {},
          onSignal: () => unawaited(s.requestFetch()),
          onReady: s.onRealtimeReady,
          onUpgradeFailed: () => unawaited(s.requestFetch()),
          onConnectedChanged: s.onRealtimeConnected,
          random: ZeroRandom(),
        ),
      );
      sync.setReady(true);
      fa.flushMicrotasks();
      expect(sync.polling, isTrue, reason: '아직 실시간이 없으면 폴링');
      expect(fetches, 1);
      expect(f.starts, greaterThanOrEqualTo(1));
      fa.elapse(fallbackPollInterval);
      expect(fetches, 2);
      // 실시간 ready: 폴링 멈춤, 가져오기 + outbox 보내기.
      c.last.send('{"t":"ready","now":1}');
      fa.flushMicrotasks();
      expect(sync.polling, isFalse);
      expect(fetches, 3);
      expect(f.flushes, 1);
      fa.elapse(const Duration(minutes: 2));
      expect(fetches, 3, reason: '실시간이 열려 있으면 폴링하지 않음');
      c.last.send('{"t":"new"}');
      fa.flushMicrotasks();
      expect(fetches, 4);
      // 끊기면 폴링 예비가 다시(켜지는 순간 한 번).
      c.last.drop();
      fa.flushMicrotasks();
      expect(sync.polling, isTrue);
      expect(fetches, 5);
      // 뒤로 가면 모두 멈춤.
      fa.elapse(const Duration(seconds: 1));
      c.last.send('{"t":"ready","now":1}');
      fa.flushMicrotasks();
      sync.setForeground(false);
      fa.flushMicrotasks();
      expect(sync.polling, isFalse);
      expect(c.last.closedWith, 1000);
      expect(f.stops, greaterThanOrEqualTo(1));
      final before = fetches;
      fa.elapse(const Duration(minutes: 5));
      expect(fetches, before);
      // 앞으로 오면 가져오기 + 연결.
      final calls = c.calls;
      sync.setForeground(true);
      fa.flushMicrotasks();
      expect(fetches, before + 1);
      expect(c.calls, calls + 1);
      sync.dispose();
      fa.flushMicrotasks();
    });
  });
}
