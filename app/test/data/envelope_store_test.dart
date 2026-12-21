// 보내기·받기 저장과 세션 쓰기 규칙(PROTOCOL 6.3·7·11·13장, S3).

import 'dart:async';
import 'dart:typed_data';

import 'package:contact/src/crypto/b64u.dart';
import 'package:contact/src/crypto/bytes.dart';
import 'package:contact/src/crypto/payload.dart';
import 'package:contact/src/crypto/session.dart';
import 'package:contact/src/data/envelope_store.dart';
import 'package:contact/src/data/keyed_lock.dart';
import 'package:contact/src/data/repos/opk_repo.dart';
import 'package:contact/src/data/repos/session_repo.dart';
import 'package:contact/src/data/repos/settings_repo.dart';
import 'package:contact/src/data/storage.dart';
import 'package:contact/src/crypto/primitives.dart';
import 'package:contact/src/expiry/expiry_engine.dart';
import 'package:flutter_test/flutter_test.dart';

import '../crypto/helpers.dart';
import 'storage_helpers.dart';

/// Alice 가 Bob 에게 [body] 를 보낸다(고르기·암호화·저장을 잠금 안에서).
Future<SentEnvelope> aliceSends(
  Pair pair,
  String body, {
  String? msgId,
  int? expiresAt,
}) {
  final s = pair.a.storage;
  final now = s.nowMs();
  final payload = text(body);
  final id = msgId ?? payload.id;
  return pair.a.envelopes.encryptAndSave(
    contact: pair.contact,
    me: pair.alice,
    payload: payload,
    request: SendRequest(
      roomId: pair.roomId,
      msgId: id,
      ttl: 86400,
      expiresAt: expiresAt ?? now + dayMsT,
      message: draft(
        pair.roomId,
        expiresAt: expiresAt ?? now + dayMsT,
        body: body,
        fromMe: true,
        msgId: id,
      ),
    ),
  );
}

/// Bob 이 봉투를 열어 본다(글 내용).
Future<String> bobOpens(Pair pair, Uint8List body) async {
  final inner = await openEnvelope(body, pair.bob);
  final r = await sessionReceive(
    session: pair.bobSession,
    inner: inner,
    nowMs: pair.a.storage.nowMs(),
  );
  pair.bobSession = r.session;
  return (r.payload as TextPayload).body;
}

Future<Uint8List> rawState(Storage s, String id) async =>
    (await s.db.query(
          'sessions',
          where: 'id = ?',
          whereArgs: [id],
        )).single['state']!
        as Uint8List;

Future<int> rawVer(Storage s, String id) async =>
    (await s.db.query(
          'sessions',
          where: 'id = ?',
          whereArgs: [id],
        )).single['ver']!
        as int;

Future<int> countRows(Storage s, String table) async =>
    (await s.db.rawQuery('SELECT COUNT(*) AS n FROM $table')).first['n']!
        as int;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('send_saves_ratchet_and_outbox_atomically', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final pair = await connectedPair(env);
    final s = pair.a.storage;
    final ok = await aliceSends(pair, 'first');
    expect(await bobOpens(pair, ok.body), 'first');
    final state = await rawState(s, pair.aliceSessionId);
    final ver = await rawVer(s, pair.aliceSessionId);
    final outbox = await countRows(s, 'outbox');
    final msgs = await countRows(s, 'messages');

    // 트랜잭션 중간 실패: 세션 갱신·outbox 넣기 뒤 메시지 넣기에서 msg_id 가 겹쳐 실패.
    final dupMsgId = (await s.messages.get(ok.messageId!))!.msgId;
    await expectLater(
      aliceSends(pair, 'second', msgId: dupMsgId),
      throwsA(anything),
    );
    expect(await rawState(s, pair.aliceSessionId), state);
    expect(await rawVer(s, pair.aliceSessionId), ver);
    expect(await countRows(s, 'outbox'), outbox);
    expect(await countRows(s, 'messages'), msgs);

    // 다음 보내기는 정상(옛 상태에서 이어감).
    final next = await aliceSends(pair, 'third');
    expect(await bobOpens(pair, next.body), 'third');
    expect(await rawVer(s, pair.aliceSessionId), ver + 1);
    expect(await countRows(s, 'outbox'), outbox + 1);
  });

  test('retry_resends_stored_bytes_no_reencrypt', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final pair = await connectedPair(env);
    final s = pair.a.storage;
    final sent = await aliceSends(pair, 'retry me');
    final ver = await rawVer(s, pair.aliceSessionId);
    final state = await rawState(s, pair.aliceSessionId);
    // 네트워크 오류 → 다시 보내기: 저장한 바이트 그대로, 세션은 그대로.
    final again1 = await s.outbox.envelope(sent.outboxId);
    await s.outbox.markAttempt(sent.outboxId, s.nowMs() + 1000);
    final again2 = await s.outbox.envelope(sent.outboxId);
    expect(again1, sent.body);
    expect(again2, sent.body);
    expect(await rawVer(s, pair.aliceSessionId), ver);
    expect(await rawState(s, pair.aliceSessionId), state);
    expect(await bobOpens(pair, again2!), 'retry me');
  });

  test('envelope_bytes_returned_only_after_commit', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final pair = await connectedPair(env);
    final s = pair.a.storage;
    final ver = await rawVer(s, pair.aliceSessionId);
    // 저장 실패를 흉내: 이미 만료된 outbox 행 → 트랜잭션 전체가 되돌려진다.
    // 암호화는 encryptAndSave 안에서 하므로 부르는 쪽이 봉투 바이트를 볼 길(콜백)이 없다.
    Object? error;
    SentEnvelope? got;
    try {
      got = await pair.a.envelopes.encryptAndSave(
        contact: pair.contact,
        me: pair.alice,
        payload: text('never sent'),
        request: SendRequest(
          roomId: pair.roomId,
          msgId: newMsgId(),
          ttl: 86400,
          expiresAt: s.nowMs(), // 이미 만료
        ),
      );
    } catch (e) {
      error = e;
    }
    expect(got, isNull); // 부르는 쪽은 봉투 바이트를 받지 못했다
    expect(error, isA<StorageException>());
    expect(await rawVer(s, pair.aliceSessionId), ver);
    expect(await countRows(s, 'outbox'), 0);
    // 옛 상태로 다시 암호화: 처음 봉투는 나가지 않았으므로 같은 mk 가 두 번 나가지 않는다.
    final ok = await aliceSends(pair, 'sent');
    expect(await bobOpens(pair, ok.body), 'sent');
  });

  test('stale_session_write_rejected', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final pair = await connectedPair(env);
    final s = pair.a.storage;
    final old = (await s.sessions.load(pair.aliceSessionId))!;
    await aliceSends(pair, 'newer'); // 판이 올라감
    final ver = await rawVer(s, pair.aliceSessionId);
    final state = await rawState(s, pair.aliceSessionId);
    final late = await sessionSend(
      session: old.session,
      me: pair.alice,
      payload: text('late'),
      nowMs: s.nowMs(),
    );
    await expectLater(
      pair.a.envelopes.saveSentEnvelope(
        read: old,
        sent: late,
        request: SendRequest(
          roomId: pair.roomId,
          msgId: newMsgId(),
          ttl: 86400,
          expiresAt: s.nowMs() + hourMs,
        ),
      ),
      throwsA(isA<StaleSessionException>()),
    );
    expect(await rawVer(s, pair.aliceSessionId), ver);
    expect(await rawState(s, pair.aliceSessionId), state);
    expect(await countRows(s, 'outbox'), 1);
  });

  test('concurrent_prune_and_send_no_lost_update', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final pair = await connectedPair(env);
    final s = pair.a.storage;
    await pair.bobSends('a');
    await pair.bobSends('b');
    await pair.aliceReceives(await pair.bobSends('c'), envelopeId: 'e3');
    final before = (await s.sessions.load(pair.aliceSessionId))!;
    expect(before.session.ratchet.skipped, hasLength(2));
    final ns = before.session.ratchet.ns;
    env.advance(7 * dayMsT + 1);

    // 정리(sweep)와 보내기를 동시에. 둘 다 같은 상대 잠금을 거치므로 어느 쪽도 다른 쪽의
    // 새 상태를 덮지 않는다.
    final results = await Future.wait([
      pair.a.engine.sweep(),
      aliceSends(pair, 'during prune'),
      aliceSends(pair, 'during prune 2'),
    ]);
    expect(results, hasLength(3));
    final after = (await s.sessions.load(pair.aliceSessionId))!;
    expect(after.session.ratchet.skipped, isEmpty); // 정리 반영
    expect(after.session.ratchet.ns, ns + 2); // 보내기 둘 다 반영
    // 정리가 먼저 돌았으면 따로 한 번 썼고, 보내기가 먼저였으면 보내기 쪽 ratchet 이 이미
    // 지난 열쇠를 뺐으므로 정리는 쓸 것이 없다. 어느 쪽이든 쓴 횟수와 판이 맞아야 한다.
    final pruned = (results[0] as SweepReport).prunedSessions;
    expect(after.ver, before.ver + 2 + pruned);

    // 잠금 자체: 같은 열쇠의 일은 겹치지 않는다.
    final lock = KeyedLock();
    var running = 0;
    var maxRunning = 0;
    await Future.wait([
      for (var i = 0; i < 5; i++)
        lock.run('k', () async {
          running++;
          if (running > maxRunning) maxRunning = running;
          await Future<void>.delayed(const Duration(milliseconds: 2));
          running--;
        }),
    ]);
    expect(maxRunning, 1);
    expect(lock.isBusy('k'), isFalse);
  });

  test('receive_saves_message_session_processed_atomically', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final pair = await connectedPair(env);
    final s = pair.a.storage;
    final body = await pair.bobSends('hi alice');
    final ver = await rawVer(s, pair.aliceSessionId);
    final state = await rawState(s, pair.aliceSessionId);
    final msgs = await countRows(s, 'messages');
    final existing = (await s.messages.listByRoom(pair.roomId)).first.msgId;

    // 메시지 넣기에서 실패(msg_id 겹침) → 세션·처리한 봉투 ID 도 저장되지 않음.
    await expectLater(
      pair.a.envelopes.withPeerLock(pair.contact.lockKey, () async {
        final inner = await openEnvelope(body, pair.alice);
        final opk = await s.opks.find(inner.prekey!.opkId);
        final stored = (await s.sessions.load(opk!.sessionId!))!;
        final r = await receivePrekey(
          me: pair.alice,
          inner: inner,
          opk: opk.record,
          envelopeLocalMs: s.nowMs(),
          nowMs: s.nowMs(),
          existingSession: stored.session,
        );
        return pair.a.envelopes.saveReceivedEnvelope(
          envelopeId: 'env-x',
          envelopeExpiresAt: s.nowMs() + dayMsT,
          read: stored,
          newState: r.session,
          message: (roomId) =>
              draft(roomId, expiresAt: s.nowMs() + dayMsT, msgId: existing),
        );
      }),
      throwsA(anything),
    );
    expect(await rawVer(s, pair.aliceSessionId), ver);
    expect(await rawState(s, pair.aliceSessionId), state);
    expect(await s.processed.contains('env-x'), isFalse);
    expect(await countRows(s, 'messages'), msgs);

    // 정상: 셋 다 저장.
    final saved = await pair.aliceReceives(body, envelopeId: 'env-x');
    expect(saved.messageId, isNotNull);
    expect(await rawVer(s, pair.aliceSessionId), ver + 1);
    expect(await s.processed.contains('env-x'), isTrue);
    expect(await countRows(s, 'messages'), msgs + 1);
  });

  // S6a 넓은 검정 14번: 저장하는 순간 이미 만료된 메시지는 빼고 세션 상태·처리한 ID 는 저장(다시 해도 같으므로
  // ack 할 수 있게). 일시 실패로 보고 매번 다시 풀지 않는다.
  test('receive_already_expired_saves_session_without_message', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final pair = await connectedPair(env);
    final s = pair.a.storage;
    final body = await pair.bobSends('곧 사라짐');
    final ver = await rawVer(s, pair.aliceSessionId);
    final msgs = await countRows(s, 'messages');
    final saved = await pair.a.envelopes.withPeerLock(
      pair.contact.lockKey,
      () async {
        final inner = await openEnvelope(body, pair.alice);
        final opk = await s.opks.find(inner.prekey!.opkId);
        final stored = (await s.sessions.load(opk!.sessionId!))!;
        final r = await receivePrekey(
          me: pair.alice,
          inner: inner,
          opk: opk.record,
          envelopeLocalMs: s.nowMs(),
          nowMs: s.nowMs(),
          existingSession: stored.session,
        );
        return pair.a.envelopes.saveReceivedEnvelope(
          envelopeId: 'env-late',
          envelopeExpiresAt: s.nowMs() + dayMsT,
          read: stored,
          newState: r.session,
          message: (roomId) => draft(roomId, expiresAt: s.nowMs()),
        );
      },
    );
    expect(saved.messageId, isNull);
    expect(await rawVer(s, pair.aliceSessionId), ver + 1);
    expect(await s.processed.contains('env-late'), isTrue);
    expect(await countRows(s, 'messages'), msgs);
  });

  test('prekey_receive_marks_opk_used_and_wipes_priv', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final pair = await connectedPair(env);
    final s = pair.a.storage;
    final row = (await s.db.query('opks')).single;
    expect(row['priv'], isNull);
    expect(row['used_by_sign_pub'], pair.bob.public.signPub);
    expect(row['used_ek'], isNotNull);
    expect(row['session_id'], pair.aliceSessionId);
    final opkId = b64uDecode(row['opk_id']! as String);
    final found = (await s.opks.find(opkId))!;
    expect(found.record.isUsed, isTrue);
    expect(found.record.keyPair, isNull);
    expect(found.sessionId, pair.aliceSessionId);
    // 두 번 "사용됨"으로 만들 수 없다.
    await expectLater(
      s.db.transaction(
        (txn) => s.opks.markUsed(
          txn,
          opkId: opkId,
          usedBySignPub: randomBytes(32),
          usedEk: randomBytes(32),
          sessionId: pair.aliceSessionId,
        ),
      ),
      throwsA(isA<StorageException>()),
    );
    // 같은 시작의 다음 type 0x02 는 저장된 세션으로 열린다.
    final saved = await pair.aliceReceives(
      await pair.bobSends('second prekey'),
      envelopeId: 'env-2',
    );
    expect(saved.sessionId, pair.aliceSessionId);
  });

  test('session_restore_rejects_inconsistent_state', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final pair = await connectedPair(env);
    final s = pair.a.storage;
    final stored = (await s.sessions.load(pair.aliceSessionId))!;
    final bytes = stored.session.toBytes();
    // 시작자 device_id 자리(2 + AD 138 바이트 뒤)를 바꾼다: fromBytes 는 통과, restore 는 거부.
    bytes[2 + 138] ^= 0x01;
    expect(() => Session.fromBytes(bytes), returnsNormally);
    await s.db.update(
      'sessions',
      {
        'state': await s.sealLong(
          'sessions',
          'state',
          pair.aliceSessionId,
          bytes,
        ),
      },
      where: 'id = ?',
      whereArgs: [pair.aliceSessionId],
    );
    expect(await s.sessions.load(pair.aliceSessionId), isNull);
    expect(await s.sessions.chooseForSend(pair.contact.id), isNull);
    // 두 번 읽었지만 같은 세션이므로 한 번만 센다(S3 넓은 검정 7번: 시도 수가 아니라 실패 개수).
    expect(await s.settings.getInt(SettingKeys.sessionRestoreFailures), 1);
    // 지우지는 않는다.
    expect(await countRows(s, 'sessions'), 1);
    // 다른 행의 암호문을 옮겨 붙여도(aad 불일치) 쓰지 않는다.
    await s.db.update(
      'sessions',
      {'state': await s.sealLong('sessions', 'state', 'other-row', bytes)},
      where: 'id = ?',
      whereArgs: [pair.aliceSessionId],
    );
    expect(await s.sessions.load(pair.aliceSessionId), isNull);
    expect(await s.settings.getInt(SettingKeys.sessionRestoreFailures), 1);
    // sweep 을 여러 번 해도 개수가 늘지 않는다.
    for (var i = 0; i < 3; i++) {
      await pair.a.engine.sweep();
    }
    expect(await s.settings.getInt(SettingKeys.sessionRestoreFailures), 1);
  });

  test('reconnect_marks_old_session_receive_only', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final pair = await connectedPair(env);
    final s = pair.a.storage;
    env.advance(1000);

    // (1) 받는 쪽(R): Bob 이 Alice 의 새 카드로 다시 연결.
    final fx = await makeCard(r: pair.alice, ttl: 86400);
    await s.opks.insert(
      opkId: fx.opkId,
      keyPair: fx.opk,
      kind: OpkKind.qr,
      cardTtl: 86400,
      validUntil: s.nowMs() + 30 * 60000,
    );
    final started = await startSession(
      me: pair.bob,
      card: fx.card,
      hello: hello(ttl: 86400),
      nowMs: s.nowMs(),
    );
    final inner = await openEnvelope(started.body, pair.alice);
    final opk = (await s.opks.find(fx.opkId))!;
    final current = (await s.sessions.chooseForSend(pair.contact.id))!;
    final rel = classifyHello(
      senderSignPub: inner.prekey!.senderSignPub,
      senderDhPub: inner.prekey!.senderDhPub,
      friendSignPub: pair.contact.signPub,
      friendDhPub: pair.contact.dhPub,
      currentSession: current.session,
    );
    expect(rel, HelloRelation.reconnect);
    final r = await receivePrekey(
      me: pair.alice,
      inner: inner,
      opk: opk.record,
      envelopeLocalMs: s.nowMs(),
      nowMs: s.nowMs(),
    );
    final saved = await pair.a.envelopes.withPeerLock(
      pair.contact.lockKey,
      () => pair.a.envelopes.saveReceivedEnvelope(
        envelopeId: 'env-re',
        envelopeExpiresAt: s.nowMs() + dayMsT,
        created: NewPrekeySession(
          session: r.session,
          opkId: fx.opkId,
          usedBySignPub: r.usedBySignPub,
          usedEk: r.usedEk,
          contactId: pair.contact.id,
          reconnect: true,
        ),
      ),
    );
    expect(saved.roomId, pair.roomId); // 방은 유지
    final old = (await s.sessions.load(pair.aliceSessionId))!;
    expect(old.sendCandidate, isFalse);
    expect(old.receiveOnlySince, s.nowMs());
    expect(
      (await s.sessions.chooseForSend(pair.contact.id))!.id,
      saved.sessionId,
    );

    // (2) 시작하는 쪽(I): Alice 가 Bob 의 카드로 다시 연결하면 옛 후보가 모두 받기 전용.
    final bobCard = await makeCard(r: pair.bob, ttl: 86400);
    final mine = await startSession(
      me: pair.alice,
      card: bobCard.card,
      hello: hello(ttl: 86400),
      nowMs: s.nowMs(),
    );
    final res = await pair.a.envelopes.saveStartedSession(
      started: mine,
      contactId: pair.contact.id,
      roomTtl: 86400,
      reconnect: true,
      request: (roomId) => SendRequest(
        roomId: roomId,
        msgId: newMsgId(),
        ttl: 86400,
        expiresAt: s.nowMs() + dayMsT,
      ),
    );
    expect(res.roomId, pair.roomId);
    final candidates = await s.sessions.listForContact(
      pair.contact.id,
      candidatesOnly: true,
    );
    expect(candidates.single.id, res.sent.sessionId);
    expect((await s.sessions.load(saved.sessionId))!.sendCandidate, isFalse);
  });

  test('send_candidates_never_two_same_initiator', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final pair = await connectedPair(env);
    final s = pair.a.storage;
    final bobInitiated = (await s.sessions.load(pair.aliceSessionId))!;

    // DB 가 직접 막는다: 같은 상대·같은 시작자의 보내기 후보 둘.
    await expectLater(
      s.db.insert('sessions', {
        'id': 'raw',
        'contact_id': pair.contact.id,
        'initiator_device_id': Uint8List.fromList(
          bobInitiated.session.initiatorDeviceId,
        ),
        'state': Uint8List(1),
        'send_candidate': 1,
        'ver': 1,
        'created': 0,
      }),
      throwsA(anything),
    );

    // 저장소 insert 는 같은 시작자의 옛 후보를 같은 트랜잭션에서 받기 전용으로 돌린다.
    final again = await s.db.transaction(
      (txn) => s.sessions.insert(
        txn,
        contactId: pair.contact.id,
        session: bobInitiated.session,
      ),
    );
    var cands = await s.sessions.listForContact(
      pair.contact.id,
      candidatesOnly: true,
    );
    expect(cands.map((c) => c.id), [again]);

    // 동시 연결: 다른 시작자(Alice)의 세션은 함께 후보로 남고, device_id 가 작은 시작자 것으로 보낸다.
    final bobCard = await makeCard(r: pair.bob, ttl: 86400);
    final mine = await startSession(
      me: pair.alice,
      card: bobCard.card,
      hello: hello(ttl: 86400),
      nowMs: s.nowMs(),
    );
    final res = await pair.a.envelopes.saveStartedSession(
      started: mine,
      contactId: pair.contact.id,
      roomTtl: 86400,
      request: (roomId) => SendRequest(
        roomId: roomId,
        msgId: newMsgId(),
        ttl: 86400,
        expiresAt: s.nowMs() + dayMsT,
      ),
    );
    cands = await s.sessions.listForContact(
      pair.contact.id,
      candidatesOnly: true,
    );
    expect(cands, hasLength(2));
    final ids = cands.map((c) => c.session.initiatorDeviceId).toList();
    expect(bytesEqual(ids[0], ids[1]), isFalse);
    final chosen = (await s.sessions.chooseForSend(pair.contact.id))!;
    final aliceSmaller =
        compareBytes(pair.alice.deviceId, pair.bob.deviceId) < 0;
    expect(chosen.id, aliceSmaller ? res.sent.sessionId : again);
  });

  test('retire_bumps_ver_so_stale_send_rejected', () async {
    // S3 넓은 검정 3번: 재연결로 옛 세션이 받기 전용이 되면 판이 올라, 그 전에 읽어 둔 보내기는
    // 받기 전용 세션에 저장·발송되지 않는다.
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final pair = await connectedPair(env);
    final s = pair.a.storage;
    final old = (await s.sessions.load(pair.aliceSessionId))!;
    final bobCard = await makeCard(r: pair.bob, ttl: 86400);
    final mine = await startSession(
      me: pair.alice,
      card: bobCard.card,
      hello: hello(ttl: 86400),
      nowMs: s.nowMs(),
    );
    await pair.a.envelopes.saveStartedSession(
      started: mine,
      contactId: pair.contact.id,
      roomTtl: 86400,
      reconnect: true,
      request: (roomId) => SendRequest(
        roomId: roomId,
        msgId: newMsgId(),
        ttl: 86400,
        expiresAt: s.nowMs() + dayMsT,
      ),
    );
    expect(await rawVer(s, pair.aliceSessionId), old.ver + 1);
    final outbox = await countRows(s, 'outbox');
    final late = await sessionSend(
      session: old.session,
      me: pair.alice,
      payload: text('late'),
      nowMs: s.nowMs(),
    );
    await expectLater(
      pair.a.envelopes.saveSentEnvelope(
        read: old,
        sent: late,
        request: SendRequest(
          roomId: pair.roomId,
          msgId: newMsgId(),
          ttl: 86400,
          expiresAt: s.nowMs() + hourMs,
        ),
      ),
      throwsA(isA<StaleSessionException>()),
    );
    expect(await countRows(s, 'outbox'), outbox);
  });

  test('save_started_session_takes_peer_lock', () async {
    // S3 넓은 검정 3번: 시작 저장도 같은 상대의 다른 세션 일과 한 줄로 선다.
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final pair = await connectedPair(env);
    final s = pair.a.storage;
    final bobCard = await makeCard(r: pair.bob, ttl: 86400);
    final mine = await startSession(
      me: pair.alice,
      card: bobCard.card,
      hello: hello(ttl: 86400),
      nowMs: s.nowMs(),
    );
    final release = Completer<void>();
    final held = pair.a.envelopes.withPeerLock(
      pair.contact.lockKey,
      () => release.future,
    );
    var done = false;
    final saving = pair.a.envelopes
        .saveStartedSession(
          started: mine,
          contactId: pair.contact.id,
          roomTtl: 86400,
          reconnect: true,
          request: (roomId) => SendRequest(
            roomId: roomId,
            msgId: newMsgId(),
            ttl: 86400,
            expiresAt: s.nowMs() + dayMsT,
          ),
        )
        .then((_) => done = true);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(done, isFalse); // 잠금이 풀리기를 기다린다
    expect(await countRows(s, 'sessions'), 1);
    release.complete();
    await held;
    await saving;
    expect(done, isTrue);
    expect(await countRows(s, 'sessions'), 2);
  });
}
