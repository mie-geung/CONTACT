// outbox 다시 보내기(같은 바이트)·앞에 있을 때만 가져오기(S5).

import 'dart:typed_data';

import 'package:contact/src/crypto/b64u.dart';
import 'package:contact/src/crypto/primitives.dart';
import 'package:contact/src/data/repos/outbox_repo.dart';
import 'package:contact/src/net/api_client.dart';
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

    test('sender_drops_on_unknown_recipient_or_bad_request', () async {
      for (final f in [(404, 'unknown_recipient'), (400, 'bad_request')]) {
        final a = await Device.create(net, 'Alex');
        final b = await Device.create(net, '민지');
        final qr = await a.backend.createQr();
        final check = await b.backend.check(qr.text);
        net.server.sendFailures.add(f);
        await b.backend.connect((check as dynamic).card);
        expect(await b.boot.storage.outbox.all(), isEmpty, reason: '$f');
      }
    });

    // 메시지 행이 없는 hello 는 편지함·서버가 가득 차도(507) 버리지 않고 다시 보낸다(S6a 넓은 검정 8번).
    test('sender_keeps_hello_when_full', () async {
      for (final f in [(507, 'mailbox_full'), (507, 'server_full')]) {
        final a = await Device.create(net, 'Alex');
        final b = await Device.create(net, '민지');
        final qr = await a.backend.createQr();
        final check = await b.backend.check(qr.text);
        net.server.sendFailures.add(f);
        await b.backend.connect((check as dynamic).card);
        final left = await b.boot.storage.outbox.all();
        expect(left, hasLength(1), reason: '$f');
        expect(left.single.attempts, 1);
        expect(left.single.nextTry, greaterThan(b.boot.storage.nowMs()));
        net.advance(const Duration(seconds: 1));
        await b.backend.sender.flush();
        expect(await b.boot.storage.outbox.all(), isEmpty);
        expect(a.inbox(), 1);
      }
    });
  });

  group('sender order·errors (S5 넓은 검정 2·9번)', () {
    late FakeNet net;
    setUp(() => net = FakeNet());
    tearDown(() => net.dispose());

    // 같은 방 안에서는 넣은 순서대로만: hello 가 다시 보내기를 기다리는 동안 뒤의 것은 나가지 않는다.
    test('sender_keeps_order_within_room', () async {
      final a = await Device.create(net, 'Alex');
      final b = await Device.create(net, '민지');
      final qr = await a.backend.createQr();
      final check = await b.backend.check(qr.text);
      net.server.sendFailures.add((503, 'internal'));
      final roomId = await b.backend.connect((check as dynamic).card);
      final hello = (await b.boot.storage.outbox.all()).single;
      final helloBytes = await b.boot.storage.outbox.envelope(hello.id);
      // 뒤의 것은 조금 뒤에 넣는다(넣은 시각 순서).
      net.advance(const Duration(milliseconds: 10));
      final now = b.boot.storage.nowMs();
      await b.boot.storage.outbox.insert(
        OutboxDraft(
          roomId: roomId,
          msgId: b64uEncode(randomBytes(16)),
          envelope: Uint8List.fromList(randomBytes(300)),
          ttl: 86400,
          expiresAt: now + 86400000,
        ),
      );
      await b.backend.sender.flush();
      expect(net.server.sentBodies, isEmpty, reason: 'hello 보다 먼저 나가지 않음');
      expect(await b.boot.storage.outbox.all(), hasLength(2));
      net.advance(const Duration(milliseconds: 990));
      await b.backend.sender.flush();
      expect(await b.boot.storage.outbox.all(), isEmpty);
      expect(net.server.sentBodies, hasLength(2));
      expect(b64uEncode(net.server.sentBodies.first), b64uEncode(helloBytes!));
    });

    // 예상하지 못한 오류(ApiException 아님)가 나도 다른 항목은 계속 보내고, 다시 보내기 예약을 건다.
    test('sender_unexpected_error_continues_and_reschedules', () async {
      final a = await Device.create(net, 'Alex');
      final c = await Device.create(net, 'Chris');
      final b = await Device.create(net, '민지');
      for (final r in [a, c]) {
        final qr = await r.backend.createQr();
        final check = await b.backend.check(qr.text);
        net.server.sendFailures.add((503, 'internal'));
        await b.backend.connect((check as dynamic).card);
      }
      expect(await b.boot.storage.outbox.all(), hasLength(2));
      net.advance(const Duration(seconds: 1));
      final api = _ThrowOnce(b);
      final sender = EnvelopeSender(storage: b.boot.storage, api: api);
      sender.start();
      for (var i = 0; i < 500 && !sender.retryScheduled; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(api.calls, 2, reason: '첫 항목 오류 뒤에도 다음 항목을 보냄');
      expect(a.inbox() + c.inbox(), 1);
      final left = await b.boot.storage.outbox.all();
      expect(left, hasLength(1));
      expect(left.single.attempts, 2, reason: '오류 난 항목은 다음으로 미룸');
      expect(sender.retryScheduled, isTrue, reason: '다시 보내기 예약');
      sender.stop();
      // 미룬 시각(2초 뒤)이 되면 나간다.
      net.advance(const Duration(seconds: 2));
      await sender.flush();
      expect(await b.boot.storage.outbox.all(), isEmpty);
      expect(a.inbox() + c.inbox(), 2);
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

/// 첫 보내기에서 ApiException 이 아닌 오류를 던지는 클라이언트(나머지는 기기 클라이언트 그대로).
class _ThrowOnce extends HttpApiClient {
  _ThrowOnce(Device d)
    : _inner = d.api,
      super(
        origin: 'https://contact.example',
        time: d.api.time,
        client: d.net.server,
      );

  final HttpApiClient _inner;
  int calls = 0;

  @override
  Future<SentEnvelopeInfo> sendEnvelope({
    required List<int> token,
    required String to,
    required int ttl,
    required List<int> body,
  }) {
    calls++;
    if (calls == 1) throw StateError('저장소 오류 흉내');
    return _inner.sendEnvelope(token: token, to: to, ttl: ttl, body: body);
  }
}
