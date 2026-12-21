// 저장소(repo)마다 넣기·읽기·바꾸기·지우기(S3).

import 'dart:convert';

import 'package:contact/src/crypto/primitives.dart';
import 'package:contact/src/data/repos/contact_repo.dart';
import 'package:contact/src/data/repos/identity_repo.dart';
import 'package:contact/src/data/repos/opk_repo.dart';
import 'package:contact/src/data/repos/room_repo.dart';
import 'package:contact/src/data/repos/settings_repo.dart';
import 'package:contact/src/data/bootstrap.dart';
import 'package:contact/src/data/storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'storage_helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('repos_crud_each', () {
    late TestEnv env;
    late BootResult r;
    late Storage s;
    setUp(() async {
      env = await TestEnv.create();
      r = await env.boot();
      s = r.storage;
    });
    tearDown(() => env.dispose());

    test('settings', () async {
      expect(await s.settings.getString('k'), isNull);
      await s.settings.setString('k', 'v');
      expect(await s.settings.getString('k'), 'v');
      await s.settings.setInt('n', 5);
      await s.settings.increment('n');
      await s.settings.increment('m');
      expect(await s.settings.getInt('n'), 6);
      expect(await s.settings.getInt('m'), 1);
      await s.settings.delete('k');
      expect(await s.settings.getString('k'), isNull);
      expect(SettingKeys.clockHighWater, isNotEmpty);
    });

    test('identity', () async {
      expect(await s.identity.load(), isNull);
      expect(await s.identity.loadKeys(), isNull);
      final token = randomBytes(32);
      await s.identity.save(
        MyProfile(name: '민지', deliveryToken: token, registered: false),
      );
      await s.identity.save(
        MyProfile(name: '민지2', deliveryToken: token, registered: true),
      );
      final me = (await s.identity.load())!;
      expect(me.name, '민지2');
      expect(me.deliveryToken, token);
      expect(me.registered, isTrue);
    });

    test('contacts', () async {
      final d = ContactDraft(
        deviceId: randomBytes(16),
        signPub: randomBytes(32),
        dhPub: randomBytes(32),
        name: '지수',
      );
      final id = await s.contacts.insert(d);
      var c = (await s.contacts.get(id))!;
      expect(c.name, '지수');
      expect(c.deliveryToken, isNull);
      expect((await s.contacts.byDeviceId(d.deviceId))!.id, id);
      await s.contacts.setName(id, '지수2');
      final t = randomBytes(32);
      await s.contacts.setDeliveryToken(id, t);
      c = (await s.contacts.get(id))!;
      expect(c.name, '지수2');
      expect(c.deliveryToken, t);
      expect(await s.contacts.list(), hasLength(1));
      // 같은 기기는 두 번 넣을 수 없다.
      await expectLater(s.contacts.insert(d), throwsA(anything));
      // 지우면 방·메시지도 함께(CASCADE), 사진 파일도.
      final room = await s.rooms.insert(id, 86400);
      final photo = s.newMediaName();
      s.mediaFile(photo)!.writeAsBytesSync([1]);
      await s.messages.insert(
        draft(room, expiresAt: base + hourMs, photoName: photo),
      );
      await s.contacts.delete(id);
      expect(await s.contacts.get(id), isNull);
      expect(await s.rooms.get(room), isNull);
      expect(await s.db.query('messages'), isEmpty);
      expect(s.mediaFile(photo)!.existsSync(), isFalse);
    });

    test('rooms', () async {
      final f = await addFriend(r, name: 'x');
      final rs = s;
      final room = (await rs.rooms.get(f.roomId))!;
      expect(room.ttl, 86400);
      expect(room.ep, 0);
      expect(room.pending, isNull);
      expect((await rs.rooms.byContact(f.contactId))!.id, f.roomId);
      await rs.rooms.setPending(
        f.roomId,
        const PendingRequest(
          req: 'r',
          to: 3600,
          fromMe: true,
          expiresAt: base + 1000,
        ),
      );
      expect((await rs.rooms.get(f.roomId))!.pending!.to, 3600);
      await rs.rooms.setTtl(f.roomId, ttl: 3600, ep: 1);
      final after = (await rs.rooms.get(f.roomId))!;
      expect(after.ttl, 3600);
      expect(after.ep, 1);
      expect(after.pending, isNull);
      await expectLater(
        rs.rooms.setTtl(f.roomId, ttl: 60, ep: 2),
        throwsA(isA<StorageException>()),
      );
      await rs.rooms.setPending(
        f.roomId,
        const PendingRequest(
          req: 'r2',
          to: 604800,
          fromMe: false,
          expiresAt: base + 9,
        ),
      );
      await rs.rooms.clearPending(f.roomId);
      expect((await rs.rooms.get(f.roomId))!.pending, isNull);
      expect(await rs.rooms.list(), hasLength(1));
      await rs.rooms.delete(f.roomId);
      expect(await rs.rooms.list(), isEmpty);
    });

    test('messages', () async {
      final f = await addFriend(r);
      final m = s.messages;
      final id = await m.insert(
        draft(f.roomId, expiresAt: base + hourMs, body: 'abc', fromMe: true),
      );
      expect(
        await m.idByMsgId(f.roomId, (await m.get(id))!.msgId, fromMe: true),
        id,
      );
      await m.setStatus(id, 'sent');
      expect((await m.get(id))!.status, 'sent');
      // 같은 방·같은 쪽의 같은 msg_id 는 한 번만.
      final msgId = (await m.get(id))!.msgId;
      await expectLater(
        m.insert(
          draft(f.roomId, expiresAt: base + hourMs, msgId: msgId, fromMe: true),
        ),
        throwsA(anything),
      );
      await m.deleteByIds([id]);
      expect(await m.get(id), isNull);
    });

    test('outbox', () async {
      final f = await addFriend(r);
      final o = s.outbox;
      final id = await o.insert(
        outboxDraft(f.roomId, expiresAt: base + hourMs),
      );
      expect(utf8.decode((await o.envelope(id))!), 'ENVELOPE-BYTES');
      expect((await o.due()).single.id, id);
      await o.markAttempt(id, base + 2000);
      expect(await o.due(), isEmpty);
      expect((await o.all()).single.attempts, 1);
      await o.delete(id);
      expect(await o.envelope(id), isNull);
    });

    test('processed', () async {
      expect(await s.processed.contains('e'), isFalse);
      await s.processed.add('e', base + 10);
      await s.processed.add('e', base + 10);
      expect(await s.processed.contains('e'), isTrue);
      expect(await s.processed.count(), 1);
    });

    test('file_trash', () async {
      await s.fileTrash.add('AAAAAAAAAAAAAAAAAAAAAA');
      await s.fileTrash.add('AAAAAAAAAAAAAAAAAAAAAA');
      expect(await s.fileTrash.list(), ['AAAAAAAAAAAAAAAAAAAAAA']);
      expect(await s.fileTrash.retry(), 1);
      expect(await s.fileTrash.list(), isEmpty);
    });

    test('opks', () async {
      final kp = await x25519NewKeyPair();
      final id = randomBytes(16);
      await s.opks.insert(
        opkId: id,
        keyPair: kp,
        kind: OpkKind.qr,
        cardTtl: 86400,
        validUntil: base + 1800000,
      );
      final found = (await s.opks.find(id))!;
      expect(found.record.keyPair!.publicKey, kp.publicKey);
      expect(found.record.cardTtl, 86400);
      expect(found.record.isUsed, isFalse);
      expect(await s.opks.find(randomBytes(16)), isNull);
      await expectLater(
        s.opks.insert(
          opkId: randomBytes(16),
          keyPair: kp,
          kind: OpkKind.qr,
          cardTtl: 5,
          validUntil: base,
        ),
        throwsA(isA<StorageException>()),
      );
    });

    test('sessions', () async {
      final env2 = await TestEnv.create();
      addTearDown(env2.dispose);
      final pair = await connectedPair(env2);
      final ss = pair.a.storage.sessions;
      final st = (await ss.load(pair.aliceSessionId))!;
      expect(st.sendCandidate, isTrue);
      expect(st.ver, 1);
      expect(st.contactId, pair.contact.id);
      expect(await ss.listForContact(pair.contact.id), hasLength(1));
      expect((await ss.chooseForSend(pair.contact.id))!.id, st.id);
      await ss.delete(st.id);
      expect(await ss.load(st.id), isNull);
      expect(await ss.chooseForSend(pair.contact.id), isNull);
    });
  });

  test('blocked_contact_flag', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final pair = await connectedPair(env);
    final s = pair.a.storage;
    expect(await s.contacts.isBlocked(pair.contact.id), isFalse);
    await s.contacts.setBlocked(pair.contact.id, true);
    expect((await s.contacts.get(pair.contact.id))!.blocked, isTrue);
    expect(await s.contacts.isBlocked(pair.contact.id), isTrue);
    // 차단한 상대의 봉투: 메시지는 저장하지 않고 처리한 봉투 ID 만(세션 상태는 앞으로).
    final before = (await s.messages.listByRoom(pair.roomId)).length;
    final body = await pair.bobSends('blocked text');
    final saved = await pair.aliceReceives(body, envelopeId: 'env-blocked');
    expect(saved.blocked, isTrue);
    expect(saved.messageId, isNull);
    expect(await s.processed.contains('env-blocked'), isTrue);
    expect(await s.messages.listByRoom(pair.roomId), hasLength(before));
    await s.contacts.setBlocked(pair.contact.id, false);
    expect(await s.contacts.isBlocked(pair.contact.id), isFalse);
  });

  test('expiry_too_far_rejected', () async {
    // S3 넓은 검정 8번: 지금 + 7일 + 10분보다 먼 만료는 계산 실수 → 저장하지 않는다.
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    final s = r.storage;
    final f = await addFriend(r);
    final limit = base + maxExpiryAheadMs;
    await s.messages.insert(draft(f.roomId, expiresAt: limit));
    await expectLater(
      s.messages.insert(draft(f.roomId, expiresAt: limit + 1)),
      throwsA(
        isA<StorageException>().having((e) => e.kind, 'kind', 'expiry_too_far'),
      ),
    );
    await expectLater(
      s.outbox.insert(outboxDraft(f.roomId, expiresAt: base + 3650 * dayMsT)),
      throwsA(isA<StorageException>()),
    );
    await expectLater(
      s.rooms.setPending(
        f.roomId,
        PendingRequest(req: 'q', to: 3600, fromMe: true, expiresAt: limit + 1),
      ),
      throwsA(isA<StorageException>()),
    );
    // 처리한 봉투 ID 는 받기를 실패시키지 않도록 한계로 줄여 둔다.
    await s.processed.add('far', base + 3650 * dayMsT);
    final row = await s.db.query('processed');
    expect(row.single['expires_at'], limit);
    // 10년 뒤 만료 칸의 열쇠도 만들어지지 않았다.
    final names = env.secrets.names.where((n) => n.startsWith('exp_'));
    expect(names, hasLength(1));
  });

  test('photo_name_must_be_media_name', () async {
    // S3 넓은 검정 5번: 만료 때 지울 수 있는 모양의 이름만 받는다.
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    final s = r.storage;
    final f = await addFriend(r);
    for (final bad in [
      '../outside.txt',
      '/etc/passwd',
      '${s.mediaDir}/${s.newMediaName()}',
      'short',
      '${s.newMediaName()}x',
    ]) {
      await expectLater(
        s.messages.insert(
          draft(
            f.roomId,
            expiresAt: base + hourMs,
            photoName: bad,
            photoKey: [1],
          ),
        ),
        throwsA(
          isA<StorageException>().having(
            (e) => e.kind,
            'kind',
            'bad_photo_name',
          ),
        ),
        reason: bad,
      );
    }
    expect(await s.db.query('messages'), isEmpty);
    await s.messages.insert(
      draft(
        f.roomId,
        expiresAt: base + hourMs,
        photoName: s.newMediaName(),
        photoKey: [1],
      ),
    );
  });
}
