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

  test('no_plaintext_in_db_file_after_sweep', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    final s = r.storage;
    final f = await addFriend(r);
    final e = base + 20 * 60000;
    final b = expiryBucketOf(e);
    // 칸 열쇠를 미리 알아 두면, 지운 뒤 남은 조각이 있는지 "열쇠로" 찾아볼 수도 있다.
    for (var i = 0; i < 30; i++) {
      await s.messages.insert(
        draft(f.roomId, expiresAt: e, body: 'GONE-MARKER-$i-ZXCVBNM'),
      );
    }
    await s.outbox.insert(
      outboxDraft(f.roomId, expiresAt: e, envelope: 'GONE-OUTBOX-MARKER'),
    );
    final keyBefore = env.secrets.peek('exp_$b')!;
    env.advance(expiryBucketEndMs(b) - base);
    await r.engine.sweep();
    await r.engine.maybeVacuum();
    expect(env.secrets.peek('exp_$b'), isNull);
    await s.db.close();

    final bytes = _allDbBytes(env.dbPath);
    for (var i = 0; i < 30; i++) {
      expect(containsBytes(bytes, utf8.encode('GONE-MARKER-$i')), isFalse);
    }
    expect(containsBytes(bytes, utf8.encode('GONE-OUTBOX-MARKER')), isFalse);
    expect(containsBytes(bytes, keyBefore), isFalse, reason: '열쇠도 DB 에 없음');
    // 보관함 어디에도 그 칸 열쇠 값이 남아 있지 않다.
    for (final n in env.secrets.names) {
      expect(env.secrets.peek(n), isNot(equals(keyBefore)));
    }
  });
}
