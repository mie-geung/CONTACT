// outbox 다시 보내기(같은 바이트)·앞에 있을 때만 가져오기(S5).

import 'package:contact/src/crypto/b64u.dart';
import 'package:contact/src/net/envelope_sender.dart';
import 'package:contact/src/net/poller.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'pairing_helpers.dart';

void main() {
  test('retry_delay_doubles_up_to_60s', () {
    expect(
      [for (var i = 0; i < 9; i++) retryDelay(i).inSeconds],
      [1, 2, 4, 8, 16, 32, 60, 60, 60],
    );
  });

  group('sender', () {
    late FakeNet net;
    setUp(() => net = FakeNet());
    tearDown(() => net.dispose());

    test('sender_retries_same_bytes', () async {
      final a = await Device.create(net, 'Alex');
      final b = await Device.create(net, '민지');
      final qr = await a.backend.createQr();
      final check = await b.backend.check(qr.text);
      // 첫 보내기는 서버 오류(503) → outbox 에 남고 다음 시각이 1초 뒤.
      net.server.sendFailures.add((503, 'internal'));
      await b.backend.connect((check as dynamic).card);
      expect(a.inbox(), 0);
      final items = await b.boot.storage.outbox.all();
      expect(items, hasLength(1));
      expect(items.single.attempts, 1);
      final stored = await b.boot.storage.outbox.envelope(items.single.id);
      // 1초 지나 다시: 저장된 바이트 그대로 나간다.
      net.advance(const Duration(seconds: 1));
      await b.backend.sender.flush();
      expect(await b.boot.storage.outbox.all(), isEmpty);
      expect(net.server.sentBodies, hasLength(1));
      expect(b64uEncode(net.server.sentBodies.single), b64uEncode(stored!));
      expect(a.inbox(), 1);
    });

    test('sender_drops_on_unknown_recipient_or_full', () async {
      for (final f in [
        (404, 'unknown_recipient'),
        (507, 'mailbox_full'),
        (507, 'server_full'),
      ]) {
        final a = await Device.create(net, 'Alex');
        final b = await Device.create(net, '민지');
        final qr = await a.backend.createQr();
        final check = await b.backend.check(qr.text);
        net.server.sendFailures.add(f);
        await b.backend.connect((check as dynamic).card);
        expect(await b.boot.storage.outbox.all(), isEmpty, reason: '$f');
      }
    });
  });

  test('polling_only_in_foreground', () {
    fakeAsync((fa) {
      var runs = 0;
      final p = ForegroundPoller(
        task: () async => runs++,
        interval: const Duration(seconds: 5),
      );
      // 준비 전에는 돌지 않는다.
      fa.elapse(const Duration(seconds: 20));
      expect(runs, 0);
      p.setReady(true);
      fa.flushMicrotasks();
      expect(runs, 1, reason: '켜지면 바로 한 번');
      fa.elapse(const Duration(seconds: 10));
      expect(runs, 3);
      // 뒤로 가면 멈춘다.
      p.setForeground(false);
      fa.elapse(const Duration(minutes: 1));
      expect(runs, 3);
      expect(p.active, isFalse);
      // 다시 앞으로.
      p.setForeground(true);
      fa.flushMicrotasks();
      expect(runs, 4);
      fa.elapse(const Duration(seconds: 5));
      expect(runs, 5);
      p.dispose();
      fa.elapse(const Duration(minutes: 1));
      expect(runs, 5);
    });
  });

  test('poller_does_not_overlap', () {
    fakeAsync((fa) {
      var running = 0;
      var maxRunning = 0;
      var runs = 0;
      final p = ForegroundPoller(
        task: () async {
          running++;
          runs++;
          if (running > maxRunning) maxRunning = running;
          await Future<void>.delayed(const Duration(seconds: 12));
          running--;
        },
      );
      p.setReady(true);
      fa.elapse(const Duration(seconds: 30));
      expect(maxRunning, 1);
      expect(runs, lessThan(4));
      p.dispose();
      fa.elapse(const Duration(seconds: 30));
    });
  });
}
