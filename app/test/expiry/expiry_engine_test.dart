// 만료 엔진(PLAN 2.5, PROTOCOL 7·9·13장).

import 'dart:async';
import 'dart:io';

import 'package:contact/src/core/clock.dart';
import 'package:contact/src/crypto/primitives.dart';
import 'package:contact/src/data/repos/opk_repo.dart';
import 'package:contact/src/data/repos/room_repo.dart';
import 'package:contact/src/data/repos/settings_repo.dart';
import 'package:contact/src/expiry/expiry_engine.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import '../data/storage_helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('message_hidden_at_exact_expiry', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    final f = await addFriend(r);
    final e = base + 5000;
    final id = await r.storage.messages.insert(draft(f.roomId, expiresAt: e));
    env.advance(5000); // now == expires_at
    expect(await r.storage.messages.listByRoom(f.roomId), isEmpty);
    expect(await r.storage.messages.get(id), isNull);
    expect(isVisible(e, e), isFalse);
    expect(visibleOnly([e], (x) => x, r.clock), isEmpty);
    // 이미 만료된 것은 저장도 하지 않는다.
    await expectLater(
      r.storage.messages.insert(draft(f.roomId, expiresAt: e)),
      throwsA(anything),
    );
  });

  test('message_visible_one_ms_before', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    final f = await addFriend(r);
    final e = base + 5000;
    await r.storage.messages.insert(draft(f.roomId, expiresAt: e, body: 'hi'));
    env.advance(4999);
    final list = await r.storage.messages.listByRoom(f.roomId);
    expect(list, hasLength(1));
    expect(String.fromCharCodes(list.single.body!), 'hi');
    expect(isVisible(e, e - 1), isTrue);
    expect(await r.storage.messages.earliestExpiry(f.roomId), e);
  });

  test('sweep_deletes_message_photo_outbox_processed', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    final s = r.storage;
    final f = await addFriend(r);
    final e = base + 60000;
    final photo = s.newMediaName();
    final file = s.mediaFile(photo)!..writeAsBytesSync([1, 2, 3]);
    await s.messages.insert(
      draft(
        f.roomId,
        expiresAt: e,
        kind: 'photo',
        photoName: photo,
        photoKey: randomBytes(32),
      ),
    );
    final keep = await s.messages.insert(
      draft(f.roomId, expiresAt: e + hourMs),
    );
    await s.outbox.insert(outboxDraft(f.roomId, expiresAt: e));
    await s.processed.add('env-1', e);
    final changes = <void>[];
    final sub = r.engine.changes.listen(changes.add);
    addTearDown(sub.cancel);
    env.advance(60000);
    final rep = await r.engine.sweep();
    expect(rep.messages, 1);
    expect(rep.outbox, 1);
    expect(rep.processed, 1);
    expect(file.existsSync(), isFalse);
    expect(await s.fileTrash.list(), isEmpty);
    expect(await s.processed.contains('env-1'), isFalse);
    expect((await s.messages.listByRoom(f.roomId)).single.id, keep);
    await Future<void>.delayed(Duration.zero);
    expect(changes, hasLength(1));
  });

  test('sweep_deletes_old_opks_and_skipped_keys', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final pair = await connectedPair(env);
    final s = pair.a.storage;
    // 쓰지 않은 opk 하나 더(유효 30분).
    final extra = await x25519NewKeyPair();
    await s.opks.insert(
      opkId: randomBytes(16),
      keyPair: extra,
      kind: OpkKind.invite,
      cardTtl: 3600,
      validUntil: base + 30 * 60000,
    );
    expect(await s.opks.count(), 2);
    // Bob 이 세 통 보내고 Alice 는 셋째만 받음 → 건너뛴 열쇠 2개.
    await pair.bobSends('one');
    await pair.bobSends('two');
    final third = await pair.bobSends('three');
    await pair.aliceReceives(third, envelopeId: 'env-3');
    var stored = (await s.sessions.load(pair.aliceSessionId))!;
    expect(stored.session.ratchet.skipped, hasLength(2));

    // 6일: 아직 남음
    env.advance(6 * dayMsT);
    var rep = await pair.a.engine.sweep();
    expect(rep.prunedSessions, 0);
    expect(await s.opks.count(), 2);
    // 7일 + 31분: 건너뛴 열쇠·opk 기록(valid_until + 7일) 모두 지워짐
    env.advance(dayMsT + 31 * 60000);
    rep = await pair.a.engine.sweep();
    expect(rep.prunedSessions, 1);
    expect(rep.opks, 2);
    expect(await s.opks.count(), 0);
    stored = (await s.sessions.load(pair.aliceSessionId))!;
    expect(stored.session.ratchet.skipped, isEmpty);
    expect(stored.ver, greaterThan(1));
  });

  test('sweep_deletes_receive_only_session_after_7d', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final pair = await connectedPair(env);
    final s = pair.a.storage;
    await s.db.transaction(
      (txn) => s.sessions.markReceiveOnly(txn, pair.aliceSessionId),
    );
    env.advance(7 * dayMsT - 1);
    var rep = await pair.a.engine.sweep();
    expect(rep.sessions, 0);
    expect(await s.sessions.load(pair.aliceSessionId), isNotNull);
    env.advance(1);
    rep = await pair.a.engine.sweep();
    expect(rep.sessions, 1);
    expect(await s.sessions.load(pair.aliceSessionId), isNull);
  });

  test('sweep_clears_expired_pending_request', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    final f = await addFriend(r);
    await r.storage.rooms.setPending(
      f.roomId,
      const PendingRequest(
        req: 'req-1',
        to: 3600,
        fromMe: true,
        expiresAt: base + 1000,
      ),
    );
    expect((await r.storage.rooms.get(f.roomId))!.pending!.req, 'req-1');
    env.advance(1000);
    // 읽을 때 이미 없음(이중 안전), sweep 이 열을 비움.
    expect((await r.storage.rooms.get(f.roomId))!.pending, isNull);
    final rep = await r.engine.sweep();
    expect(rep.pendings, 1);
    final raw = (await r.storage.db.query('rooms')).single;
    expect(raw['pending_req'], isNull);
    expect(raw['pending_expires_at'], isNull);
  });

  test('file_trash_retried', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    final s = r.storage;
    final name = s.newMediaName();
    // 파일 자리에 비어 있지 않은 폴더 → deleteSync 가 실패함(지우기 실패 흉내).
    final dir = s.mediaFile(name)!.path;
    final blocker = Directory(dir)..createSync(recursive: true);
    File('$dir/x').writeAsBytesSync([1]);
    await s.fileTrash.add(name);
    await r.engine.sweep();
    expect(await s.fileTrash.list(), [name]);
    // 막던 것이 사라지면 다음 sweep 에서 지워진다.
    blocker.deleteSync(recursive: true);
    s.mediaFile(name)!.writeAsBytesSync([1, 2]);
    final rep = await r.engine.sweep();
    expect(rep.files, 1);
    expect(await s.fileTrash.list(), isEmpty);
    expect(s.mediaFile(name)!.existsSync(), isFalse);
    // 폴더 밖 경로는 지우지 않는다.
    await s.fileTrash.add('../db/contact.db');
    await r.engine.sweep();
    expect(File(env.dbPath).existsSync(), isTrue);
  });

  test('next_deadline_timer_fires', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    final f = await addFriend(r);
    final e = base + 90000;
    await r.storage.messages.insert(draft(f.roomId, expiresAt: e));
    await r.storage.rooms.setPending(
      f.roomId,
      PendingRequest(req: 'q', to: 3600, fromMe: false, expiresAt: e + 5000),
    );
    expect(await r.engine.nextDeadline(), e);
    await r.engine.scheduleNext();
    expect(r.engine.timer.deadline, e);

    // 실제 타이머가 정한 시각에 한 번 깨는지(fake_async 로 시간 흐름 흉내).
    fakeAsync((fa) {
      final clock = FakeClock(
        DateTime.fromMillisecondsSinceEpoch(base, isUtc: true),
      );
      final t = DeadlineTimer(clock);
      var fired = 0;
      t.arm(base + 90000, () => fired++);
      fa.elapse(const Duration(milliseconds: 89999));
      expect(fired, 0);
      fa.elapse(const Duration(milliseconds: 1));
      expect(fired, 1);
      // 지난 시각이면 바로, 아주 먼 시각이면 최대 한 시간 뒤에 깬다.
      t.arm(base - 1, () => fired++);
      fa.flushTimers();
      expect(fired, 2);
      t.arm(base + 10 * dayMsT, () => fired++);
      fa.elapse(const Duration(milliseconds: DeadlineTimer.maxWaitMs));
      expect(fired, 3);
      t.arm(base + 1000, () => fired++);
      t.cancel();
      fa.elapse(const Duration(seconds: 5));
      expect(fired, 3);
    });

    // 실제로 깨어나면 sweep 하고 다음 것을 건다.
    env.advance(e - base);
    final done = Completer<void>();
    r.engine.timer.arm(e, () async {
      await r.engine.onResume();
      done.complete();
    });
    await done.future.timeout(const Duration(seconds: 5));
    expect(await r.storage.messages.listByRoom(f.roomId), isEmpty);
  });

  test('vacuum_once_a_day', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    expect(await r.engine.maybeVacuum(), isTrue);
    expect(await r.engine.maybeVacuum(), isFalse);
    env.advance(dayMsT - 1);
    expect(await r.engine.maybeVacuum(), isFalse);
    env.advance(1);
    expect(await r.engine.maybeVacuum(), isTrue);
    expect(
      await r.storage.settings.getInt(SettingKeys.lastVacuum),
      base + dayMsT,
    );
  });
}
