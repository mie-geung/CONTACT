// 만료 칸 열쇠(PLAN 2.5, PROTOCOL 13장).

import 'package:contact/src/crypto/crypto_failure.dart';
import 'package:contact/src/data/expiry_keys.dart';
import 'package:contact/src/data/field_cipher.dart';
import 'package:contact/src/data/secret_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'storage_helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('expiry_key_per_hour_bucket', () async {
    expect(expiryBucketOf(0), 0);
    expect(expiryBucketOf(hourMs - 1), 0);
    expect(expiryBucketOf(hourMs), 1);
    expect(expiryBucketEndMs(5), 6 * hourMs);
    expect(expiryKeyName(42), 'exp_42');
    expect(bucketFromKeyName('exp_42'), 42);
    expect(bucketFromKeyName('exp_042'), isNull);
    expect(bucketFromKeyName('exp_-1'), isNull);
    expect(bucketFromKeyName('db_key'), isNull);

    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    final f = await addFriend(r);
    // 같은 시간 칸의 두 메시지는 열쇠 하나, 다음 칸은 다른 열쇠.
    final e1 = base + hourMs;
    final b1 = expiryBucketOf(e1);
    await r.storage.messages.insert(draft(f.roomId, expiresAt: e1));
    await r.storage.messages.insert(draft(f.roomId, expiresAt: e1 + 1000));
    await r.storage.messages.insert(draft(f.roomId, expiresAt: e1 + hourMs));
    final names = env.secrets.names.where((n) => n.startsWith('exp_')).toSet();
    expect(names, {'exp_$b1', 'exp_${b1 + 1}'});
    expect(env.secrets.peek('exp_$b1'), hasLength(32));
    final rows = await r.storage.db.query('messages', columns: ['exp_bucket']);
    expect(rows.map((e) => e['exp_bucket']).toSet(), {b1, b1 + 1});
  });

  test('expiry_key_created_once_under_concurrency', () async {
    final store = MemorySecretStore();
    final reg = MemoryExpiryKeyRegistry();
    final keys = ExpiryKeys(store, reg);
    final got = await Future.wait([
      for (var i = 0; i < 20; i++) keys.keyForWrite(7),
    ]);
    for (final k in got) {
      expect(k, got.first);
    }
    expect(reg.buckets, {7}); // 칸 번호는 목록에 있다
    keys.clearCache();
    expect(await keys.keyForRead(7), got.first);
  });

  test('expiry_key_deleted_after_bucket', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    final f = await addFriend(r);
    final e = base + 20 * 60000; // 같은 시간 칸 안
    final b = expiryBucketOf(e);
    await r.storage.messages.insert(draft(f.roomId, expiresAt: e));
    // 메시지는 지워졌지만 칸이 아직 안 끝남 → 열쇠는 남는다.
    env.advance(e - base);
    await r.engine.sweep();
    expect(env.secrets.peek('exp_$b'), isNotNull);
    // 칸 끝에서 → 지워진다.
    env.advance(expiryBucketEndMs(b) - e);
    final rep = await r.engine.sweep();
    expect(rep.keys, 1);
    expect(env.secrets.peek('exp_$b'), isNull);
  });

  test('expiry_key_kept_while_rows_remain', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    final f = await addFriend(r);
    final e = base + 30 * 60000;
    final b = expiryBucketOf(e);
    final id = await r.storage.messages.insert(draft(f.roomId, expiresAt: e));
    // 칸이 끝났는데(시계를 직접 이동) 그 칸의 행이 아직 남아 있으면 열쇠를 지우지 않는다.
    // sweep 은 행을 먼저 지우므로, 여기서는 행이 지워지지 않는 상황을 흉내 낸다:
    // 열쇠 지우기 단계만 따로 확인.
    final kept = await r.storage.expiryKeys.deleteKey(
      b,
      stillEmpty: (ex) async => (await ex!.query(
        'messages',
        where: 'exp_bucket = ?',
        whereArgs: [b],
      )).isEmpty,
    );
    expect(kept, isFalse);
    expect(env.secrets.peek('exp_$b'), isNotNull);
    expect(await r.storage.messages.get(id), isNotNull);
    // outbox 행도 같은 칸을 붙잡는다.
    await r.storage.outbox.insert(outboxDraft(f.roomId, expiresAt: e + 1000));
    env.advance(expiryBucketEndMs(b) - base - 1); // 칸 끝 1ms 전
    await r.engine.sweep();
    expect(env.secrets.peek('exp_$b'), isNotNull);
  });

  test('expiry_shortened_keeps_bucket', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    final f = await addFriend(r);
    final e = base + 5 * hourMs;
    final b = expiryBucketOf(e);
    final id = await r.storage.messages.insert(
      draft(f.roomId, expiresAt: e, body: 'short'),
    );
    // 서버 응답으로 만료가 두 시간 줄어듦(PROTOCOL 9장 min).
    await r.storage.messages.shortenExpiry(id, e - 2 * hourMs);
    await r.storage.messages.shortenExpiry(id, e + 9 * hourMs); // 늘리지는 않음
    final m = await r.storage.messages.get(id);
    expect(m!.expiresAt, e - 2 * hourMs);
    expect(m.expBucket, b); // 칸 그대로 → 그 칸 열쇠로 계속 읽힘
    expect(String.fromCharCodes(m.body!), 'short');
    // 줄어든 만료에 사라지고, 열쇠는 원래 칸 끝에 지워진다.
    env.advance(e - 2 * hourMs - base);
    await r.engine.sweep();
    expect(await r.storage.messages.get(id), isNull);
    expect(env.secrets.peek('exp_$b'), isNotNull);
    env.advance(expiryBucketEndMs(b) - (e - 2 * hourMs));
    await r.engine.sweep();
    expect(env.secrets.peek('exp_$b'), isNull);
  });

  test('rows_without_key_deleted', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    final f = await addFriend(r);
    final e = base + 3 * hourMs;
    final b = expiryBucketOf(e);
    final photo = r.storage.newMediaName();
    r.storage.mediaFile(photo)!.writeAsBytesSync([1, 2, 3]);
    await r.storage.messages.insert(
      draft(f.roomId, expiresAt: e, photoName: photo, photoKey: [1, 2]),
    );
    await r.storage.outbox.insert(outboxDraft(f.roomId, expiresAt: e));
    await env.shutdown(r);
    await env.secrets.delete('exp_$b'); // 열쇠가 사라짐
    final r2 = await env.boot();
    expect(await r2.storage.db.query('messages'), isEmpty);
    expect(await r2.storage.db.query('outbox'), isEmpty);
    expect(r2.storage.mediaFile(photo)!.existsSync(), isFalse);
  });

  test('bodiless_row_kept_on_restart', () async {
    // S3 최종 검정 F1: 내용 없는 표시 줄(body·photo_key 가 둘 다 NULL)은 칸 열쇠를 쓰지 않으므로
    // "칸 열쇠가 없다"는 까닭으로 지우면 안 된다. 사라지는 것은 만료 시각이 지났을 때뿐이다.
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    final f = await addFriend(r);
    // 칸 b: 내용 있는 행 + 내용 없는 행 + outbox. 칸 c: 내용 없는 행만(열쇠가 만들어지지 않음).
    final e = base + 3 * hourMs;
    final b = expiryBucketOf(e);
    final e2 = base + 6 * hourMs;
    final c = expiryBucketOf(e2);
    expect(c, isNot(b));
    final withBody = await r.storage.messages.insert(
      draft(f.roomId, expiresAt: e),
    );
    final markB = await r.storage.messages.insert(
      draft(f.roomId, expiresAt: e, body: null, kind: 'connected'),
    );
    final markC = await r.storage.messages.insert(
      draft(f.roomId, expiresAt: e2, body: null, kind: 'screenshot'),
    );
    await r.storage.outbox.insert(outboxDraft(f.roomId, expiresAt: e));
    expect(env.secrets.peek('exp_$c'), isNull); // 내용 없는 행은 열쇠를 만들지 않는다
    await env.shutdown(r);

    // 1) 그냥 껐다 켜기: 아무것도 지워지지 않는다(칸 c 에 열쇠가 없어도).
    var r2 = await env.boot();
    var ids = (await r2.storage.messages.listByRoom(
      f.roomId,
    )).map((m) => m.id).toSet();
    expect(ids, {withBody, markB, markC});
    expect(await r2.storage.db.query('outbox'), hasLength(1));
    // 열쇠가 필요한 행이 없는 칸은 목록 표에도 채우지 않는다.
    final listed = await r2.storage.db.query('expiry_key_buckets');
    expect(listed.map((x) => x['bucket']).toSet(), {b});
    await env.shutdown(r2);

    // 2) 칸 b 의 열쇠가 사라진 채 켜기: 그 칸의 암호화한 행(내용 있는 메시지·outbox)만 지우고
    //    내용 없는 표시 줄은 남는다.
    await env.secrets.delete('exp_$b');
    r2 = await env.boot();
    ids = (await r2.storage.messages.listByRoom(
      f.roomId,
    )).map((m) => m.id).toSet();
    expect(ids, {markB, markC});
    expect(await r2.storage.db.query('outbox'), isEmpty);
    expect(await r2.storage.db.query('messages'), hasLength(2));

    // 3) 시간 제한은 그대로: 만료 시각이 지나면 sweep 이 지운다.
    env.advance(e2 - base);
    await r2.engine.sweep();
    expect(await r2.storage.db.query('messages'), isEmpty);
  });

  test('bodiless_only_bucket_orphan_key_removed', () async {
    // 칸에 내용 없는 행만 남았고 열쇠가 있으면, 그 열쇠는 쓸 데가 없으므로 시작 때 지운다
    // (행은 그대로 둔다). 지우는 판단과 "열쇠가 필요한 행" 기준이 같아야 한다.
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    final f = await addFriend(r);
    final e = base + 3 * hourMs;
    final b = expiryBucketOf(e);
    final withBody = await r.storage.messages.insert(
      draft(f.roomId, expiresAt: e),
    );
    final mark = await r.storage.messages.insert(
      draft(f.roomId, expiresAt: e, body: null, kind: 'connected'),
    );
    await r.storage.messages.deleteByIds([withBody]);
    await env.shutdown(r);
    final r2 = await env.boot();
    expect(env.secrets.peek('exp_$b'), isNull);
    expect(await r2.storage.db.query('expiry_key_buckets'), isEmpty);
    final list = await r2.storage.messages.listByRoom(f.roomId);
    expect(list.map((m) => m.id), [mark]);
    expect(list.single.body, isNull);
  });

  test('key_read_error_rows_kept', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    final f = await addFriend(r);
    final e = base + 3 * hourMs;
    final b = expiryBucketOf(e);
    final id = await r.storage.messages.insert(draft(f.roomId, expiresAt: e));
    await env.shutdown(r);
    env.secrets.failReadsOf.add('exp_$b'); // 없음이 아니라 읽기 오류
    final r2 = await env.boot();
    expect(await r2.storage.db.query('messages'), hasLength(1));
    // 읽을 수 없으니 화면에는 안 나오지만 지우지도 않는다.
    expect(await r2.storage.messages.get(id), isNull);
    expect(env.secrets.peek('exp_$b'), isNotNull);
    env.secrets.failReadsOf.clear();
    expect(await r2.storage.messages.get(id), isNotNull);
  });

  test('startup_reconcile_orphan_keys', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    final f = await addFriend(r);
    final e = base + 2 * hourMs;
    final b = expiryBucketOf(e);
    await r.storage.messages.insert(draft(f.roomId, expiresAt: e));
    await env.shutdown(r);
    // 짝 행이 없는 열쇠(지난 칸·미래 칸 모두): 열쇠를 만든 트랜잭션의 행이 지워졌거나 되돌려진
    // 경우처럼, 목록 표에는 번호가 있고 보관함에 열쇠가 있다.
    for (final x in [b + 50, b - 50]) {
      await env.secrets.write('exp_$x', List.filled(32, 1));
    }
    await env.secrets.write('unrelated', [1]);
    final raw = await databaseFactoryFfi.openDatabase(env.dbPath);
    for (final x in [b + 50, b - 50]) {
      await raw.insert('expiry_key_buckets', {'bucket': x});
    }
    // 행·열쇠는 있는데 목록 표에서 빠진 칸(옛 판 등) → 시작 때 채운다.
    await raw.delete('expiry_key_buckets', where: 'bucket = ?', whereArgs: [b]);
    await raw.close();
    final r2 = await env.boot();
    final names = env.secrets.names;
    expect(names, contains('exp_$b'));
    expect(names, isNot(contains('exp_${b + 50}')));
    expect(names, isNot(contains('exp_${b - 50}')));
    expect(names, contains('unrelated'));
    expect(await r2.storage.db.query('messages'), hasLength(1));
    final listed = await r2.storage.db.query('expiry_key_buckets');
    expect(listed.map((e) => e['bucket']).toSet(), {b});
  });

  test('no_key_after_bucket_end', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    final f = await addFriend(r);
    final e = base + 40 * 60000;
    final b = expiryBucketOf(e);
    final id = await r.storage.messages.insert(
      draft(f.roomId, expiresAt: e, body: 'SECRET-MARKER'),
    );
    final row = (await r.storage.db.query(
      'messages',
      where: 'id = ?',
      whereArgs: [id],
    )).first;
    final box = row['body']! as List<int>;
    env.advance(expiryBucketEndMs(b) - base);
    await r.engine.sweep();
    expect(env.secrets.names.where((n) => n == 'exp_$b'), isEmpty);
    // 남은 암호문(복사해 둔 것)을 보관함의 어떤 열쇠로도 열 수 없다.
    for (final n in env.secrets.names) {
      final k = env.secrets.peek(n)!;
      if (k.length != 32) continue;
      await expectLater(
        decryptField(
          key: k,
          table: 'messages',
          column: 'body',
          rowId: id,
          box: box,
        ),
        throwsA(isA<CryptoFailure>()),
      );
    }
  });
}
