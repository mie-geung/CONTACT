// "시간이 지난 것은 저장 장치에서도 읽을 수 없다"(S3 완료 기준).
// DB 파일·저널 파일의 바이트를 직접 읽어 평문 표식을 찾는다.

import 'dart:convert';
import 'dart:io';

import 'package:contact/src/crypto/primitives.dart';
import 'package:contact/src/data/expiry_keys.dart';
import 'package:contact/src/data/repos/identity_repo.dart';
import 'package:contact/src/data/repos/contact_repo.dart';
import 'package:flutter_test/flutter_test.dart';

import 'storage_helpers.dart';

List<int> _allDbBytes(String dbPath) {
  final out = <int>[];
  for (final suffix in ['', '-journal', '-wal', '-shm']) {
    final f = File('$dbPath$suffix');
    if (f.existsSync()) out.addAll(f.readAsBytesSync());
  }
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('no_plaintext_in_db_file_before_expiry', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final pair = await connectedPair(env);
    final s = pair.a.storage;
    await s.identity.save(
      MyProfile(
        name: 'MYNAME-MARKER',
        deliveryToken: utf8.encode('TOKEN-MARKER-0123456789abcdef01'),
        registered: true,
      ),
    );
    final who = await s.contacts.insert(
      ContactDraft(
        deviceId: randomBytes(16),
        signPub: randomBytes(32),
        dhPub: randomBytes(32),
        name: 'FRIEND-NAME-MARKER',
        deliveryToken: utf8.encode('FRIEND-TOKEN-MARKER-0123456789ab'),
      ),
    );
    final room = await s.rooms.insert(who, 3600);
    await s.messages.insert(
      draft(room, expiresAt: base + hourMs, body: 'BODY-MARKER-QWERTY'),
    );
    await s.outbox.insert(
      outboxDraft(room, expiresAt: base + hourMs, envelope: 'OUTBOX-MARKER'),
    );
    // 세션 상태 바이트의 일부(AD 머리 "CONTACT-v1" 와 비밀 루트 열쇠)도 평문으로 없어야 한다.
    final stored = (await s.sessions.load(pair.aliceSessionId))!;
    final rk = stored.session.ratchet.rk.bytes;
    await s.db.close();

    final bytes = _allDbBytes(env.dbPath);
    expect(bytes, isNotEmpty);
    for (final m in [
      'MYNAME-MARKER',
      'TOKEN-MARKER',
      'FRIEND-NAME-MARKER',
      'FRIEND-TOKEN-MARKER',
      'BODY-MARKER-QWERTY',
      'OUTBOX-MARKER',
      'CONTACT-v1',
      'BOB-CONTACT-NAME',
    ]) {
      expect(containsBytes(bytes, utf8.encode(m)), isFalse, reason: m);
    }
    expect(containsBytes(bytes, rk), isFalse, reason: 'root key');
  });

  // S3 넓은 검정 14번: 원래 암호화되어 들어가는 평문 표식만 찾으면 secure_delete 가 꺼져 있어도
  // 통과한다. 그래서 지우기 **전에** DB 에 실제로 들어 있던 바이트(암호문 조각·행 ID·msg_id·사진
  // 이름)를 뽑아 두고, sweep 뒤(VACUUM 없이) 파일 바이트 어디에도 없는지 본다.
  test('no_plaintext_in_db_file_after_sweep', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    final s = r.storage;
    final f = await addFriend(r);
    final keep = await addFriend(r, name: 'Keep');
    final e = base + 20 * 60000;
    final b = expiryBucketOf(e);
    for (var i = 0; i < 30; i++) {
      final photo = s.newMediaName();
      s.mediaFile(photo)!.writeAsBytesSync(utf8.encode('PHOTO-FILE-$i'));
      await s.messages.insert(
        draft(
          f.roomId,
          expiresAt: e,
          body: 'GONE-MARKER-$i-ZXCVBNM ${'x' * 200}',
          photoName: photo,
          photoKey: randomBytes(32),
        ),
      );
    }
    await s.outbox.insert(
      outboxDraft(f.roomId, expiresAt: e, envelope: 'GONE-OUTBOX-MARKER'),
    );
    // 다른 방의 살아 있는 메시지(지워지면 안 되는 것 — 찾기가 제대로 되는지 대조용).
    final aliveId = await s.messages.insert(
      draft(keep.roomId, expiresAt: base + dayMsT, body: 'ALIVE'),
    );

    // 지우기 전에 DB 에 실제로 들어 있는 바이트를 모은다.
    final traces = <String, List<int>>{};
    for (final row in await s.db.query(
      'messages',
      where: 'room_id = ?',
      whereArgs: [f.roomId],
    )) {
      final id = row['id']! as String;
      traces['id $id'] = utf8.encode(id);
      traces['msg_id $id'] = utf8.encode(row['msg_id']! as String);
      traces['photo $id'] = utf8.encode(row['photo_path']! as String);
      for (final col in ['body', 'photo_key']) {
        final box = row[col]! as List<int>;
        // nonce 와 암호문 가운데 조각(각각 이 행에만 있는 무작위 바이트).
        traces['$col nonce $id'] = box.sublist(1, 25);
        traces['$col ct $id'] = box.sublist(box.length - 32, box.length - 16);
      }
    }
    for (final row in await s.db.query('outbox')) {
      final box = row['envelope']! as List<int>;
      traces['outbox id'] = utf8.encode(row['id']! as String);
      traces['outbox msg_id'] = utf8.encode(row['msg_id']! as String);
      traces['outbox nonce'] = box.sublist(1, 25);
    }
    expect(traces.length, 30 * 7 + 3);
    final aliveRow = (await s.db.query(
      'messages',
      where: 'id = ?',
      whereArgs: [aliveId],
    )).single;
    final aliveNonce = (aliveRow['body']! as List<int>).sublist(1, 25);
    final keyBefore = env.secrets.peek('exp_$b')!;

    env.advance(expiryBucketEndMs(b) - base);
    final rep = await r.engine.sweep(); // VACUUM 은 하지 않는다
    expect(rep.messages, 30);
    expect(env.secrets.peek('exp_$b'), isNull);
    await s.db.close();

    final bytes = _allDbBytes(env.dbPath);
    // 대조: 살아 있는 행의 바이트는 찾아진다(찾는 방법이 맞다).
    expect(containsBytes(bytes, aliveNonce), isTrue);
    expect(containsBytes(bytes, utf8.encode(aliveId)), isTrue);
    for (final t in traces.entries) {
      expect(containsBytes(bytes, t.value), isFalse, reason: t.key);
    }
    for (var i = 0; i < 30; i++) {
      expect(containsBytes(bytes, utf8.encode('GONE-MARKER-$i')), isFalse);
    }
    expect(containsBytes(bytes, utf8.encode('GONE-OUTBOX-MARKER')), isFalse);
    expect(containsBytes(bytes, keyBefore), isFalse, reason: '열쇠도 DB 에 없음');
    // 저널이 남아 있지 않다(TRUNCATE → 0바이트).
    final journal = File('${env.dbPath}-journal');
    if (journal.existsSync()) expect(journal.lengthSync(), 0);
    expect(File('${env.dbPath}-wal').existsSync(), isFalse);
    // 사진 파일도 없다.
    expect(Directory(s.mediaDir).listSync(), isEmpty);
    // 보관함 어디에도 그 칸 열쇠 값이 남아 있지 않다.
    for (final n in env.secrets.names) {
      expect(env.secrets.peek(n), isNot(equals(keyBefore)));
    }
  });

  test('no_trace_in_db_file_after_contact_delete', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    final s = r.storage;
    final f = await addFriend(r, name: 'DELETED-FRIEND-NAME');
    for (var i = 0; i < 10; i++) {
      await s.messages.insert(
        draft(f.roomId, expiresAt: base + dayMsT, body: 'CASCADE-$i'),
      );
    }
    final traces = <String, List<int>>{};
    final c = (await s.db.query(
      'contacts',
      where: 'id = ?',
      whereArgs: [f.contactId],
    )).single;
    traces['contact id'] = utf8.encode(f.contactId);
    traces['room id'] = utf8.encode(f.roomId);
    traces['device_id'] = c['device_id']! as List<int>;
    traces['sign_pub'] = c['sign_pub']! as List<int>;
    traces['name nonce'] = (c['name']! as List<int>).sublist(1, 25);
    for (final row in await s.db.query('messages')) {
      final id = row['id']! as String;
      traces['msg $id'] = utf8.encode(id);
      traces['msg nonce $id'] = (row['body']! as List<int>).sublist(1, 25);
    }
    await s.contacts.delete(f.contactId);
    await s.db.close();
    final bytes = _allDbBytes(env.dbPath);
    for (final t in traces.entries) {
      expect(containsBytes(bytes, t.value), isFalse, reason: t.key);
    }
  });
}
