// S5 최종 검정 F2(S6a): too_early 창(10분)은 서버 시각끼리 재고(서버 지금 − server_ts), 한 가져오기에
// 일시 실패가 하나라도 있었으면 창이 지난 것도 버리지 않는다(그 실패가 hello 였을 수 있음).

import 'package:contact/src/crypto/b64u.dart';
import 'package:contact/src/crypto/card.dart';
import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/crypto/payload.dart';
import 'package:contact/src/crypto/primitives.dart';
import 'package:contact/src/crypto/session.dart';
import 'package:contact/src/features/pairing/pairing_service.dart';
import 'package:contact/src/net/envelope_receiver.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../pairing/pairing_helpers.dart';
import 'chat_helpers.dart';

void main() {
  late FakeNet net;
  setUp(() => net = FakeNet());
  tearDown(() => net.dispose());

  // I 쪽을 손으로 돌려 hello(n=0)와 글(n=1) 봉투를 만든다.
  Future<({List<int> hello, List<int> text})> manualStart(Device r) async {
    final qr = await r.backend.createQr();
    final me = await IdentityKeys.generate();
    final card = await parseCard(cardOf(qr.text));
    final now = net.clock.now().millisecondsSinceEpoch;
    final hello = HelloPayload(
      id: b64uEncode(randomBytes(16)),
      at: now,
      ttl: card.ttl,
      name: 'Manual',
      token: b64uEncode(randomBytes(32)),
    );
    final s = await startSession(me: me, card: card, hello: hello, nowMs: now);
    final t = await sessionSend(
      session: s.session,
      me: me,
      payload: TextPayload(
        id: b64uEncode(randomBytes(16)),
        at: now,
        ttl: card.ttl,
        ep: 0,
        body: '먼저 온 글',
      ),
      nowMs: now,
    );
    return (hello: s.body, text: t.body);
  }

  test('too_early_kept_when_fetch_had_transient_failure', () async {
    final a = await Device.create(net, 'Alex');
    final m = await manualStart(a);
    // 글이 hello 보다 먼저 서버에 있고, 11분 뒤에야 가져온다(창이 지남).
    net.server.deliver(a.id, m.text, ttlMs: 86400000);
    net.server.deliver(a.id, m.hello, ttlMs: 86400000);
    net.advance(const Duration(minutes: 11));
    // 다른 연결이 쓰기 잠금을 쥐고 있다: 읽기는 되지만 hello 저장(쓰기)은 일시 실패한다.
    final other = await databaseFactoryFfi.openDatabase(
      a.env.dbPath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    await other.execute('BEGIN IMMEDIATE');
    try {
      await a.fetch();
    } finally {
      await other.execute('ROLLBACK');
      await other.close();
    }
    expect(a.inbox(), 2, reason: '일시 실패가 있었으니 창이 지난 글도 ack 하지 않음');
    expect(await a.backend.rooms(), isEmpty);
    // 잠금이 풀린 뒤: hello 로 세션이 생기고 같은 가져오기 안에서 글도 처리된다.
    await a.fetch();
    expect(a.inbox(), 0);
    final room = (await a.backend.rooms()).single;
    expect(await bodies(a, room.id), ['먼저 온 글']);
  });

  test('too_early_dropped_after_window_without_failure', () async {
    final a = await Device.create(net, 'Alex');
    final m = await manualStart(a);
    net.server.deliver(a.id, m.text, ttlMs: 86400000);
    net.advance(const Duration(minutes: 11));
    await a.fetch();
    expect(a.inbox(), 0, reason: '일시 실패가 없으면 창이 지난 것은 버림');
  });

  test('too_early_window_uses_server_now', () async {
    final a = await Device.create(net, 'Alex');
    final m = await manualStart(a);
    net.server.deliver(a.id, m.text, ttlMs: 86400000);
    final ts = net.server.inboxOf(a.id).single.serverTs;
    // 앱 시계·offset 으로 재면 15분이 지난 것처럼 보여도(앱 지금 − (server_ts − offset)) 창은
    // "서버 지금 − server_ts" 로만 판단한다.
    var serverNow = ts + 5 * 60000;
    EnvelopeReceiver receiver() => EnvelopeReceiver(
      storage: a.boot.storage,
      store: a.boot.envelopes,
      offsetMs: () => 15 * 60000,
      serverNowMs: () => serverNow,
      onChange: (_) {},
    );
    await receiver().fetchOnce(a.api, await authOf(a));
    expect(a.inbox(), 1, reason: '서버 기준 5분: 창 안');
    serverNow = ts + 11 * 60000;
    await receiver().fetchOnce(a.api, await authOf(a));
    expect(a.inbox(), 0, reason: '서버 기준 11분: 창 밖');
  });

  test('backend_receiver_uses_server_time', () async {
    // 실제 백엔드도 ServerTime.serverNowMs 를 넘긴다(앞 시험의 연결 확인).
    final a = await Device.create(net, 'Alex');
    expect(a.backend, isA<StoragePairingBackend>());
    final m = await manualStart(a);
    net.server.deliver(a.id, m.text, ttlMs: 86400000);
    net.advance(const Duration(minutes: 9));
    await a.fetch();
    expect(a.inbox(), 1);
  });
}
