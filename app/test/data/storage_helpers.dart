// 저장(S3) 테스트가 함께 쓰는 도우미.
//
// 모두 sqflite_common_ffi(PC 의 SQLite) + MemorySecretStore + FakeClock 으로 돈다.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:contact/src/core/clock.dart';
import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/crypto/session.dart';
import 'package:contact/src/data/bootstrap.dart';
import 'package:contact/src/data/envelope_store.dart';
import 'package:contact/src/data/repos/contact_repo.dart';
import 'package:contact/src/data/repos/message_repo.dart';
import 'package:contact/src/data/repos/opk_repo.dart';
import 'package:contact/src/data/repos/outbox_repo.dart';
import 'package:contact/src/data/repos/session_repo.dart';
import 'package:contact/src/data/secret_store.dart';
import 'package:contact/src/platform/backup_exclusion.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../crypto/helpers.dart';

/// 1시간(ms).
const int hourMs = 3600000;

/// 하루(ms).
const int dayMsT = 24 * hourMs;

/// 테스트 기준 시각: 어떤 시(時)의 시작 + 10분(칸 경계를 알기 쉽게).
const int base = (t0 ~/ hourMs) * hourMs + 10 * 60000;

/// 불린 경로만 적는 가짜 백업 제외.
class FakeBackupExclusion implements BackupExclusion {
  final List<String> calls = [];

  @override
  Future<bool> exclude(String path) async {
    calls.add(path);
    return true;
  }
}

/// 한 기기의 저장 환경(임시 폴더·비밀 보관함·시계).
class TestEnv {
  TestEnv._(this.dir, this.secrets, this.device, this.backup);

  final Directory dir;
  final MemorySecretStore secrets;
  final FakeClock device;
  final FakeBackupExclusion backup;
  final List<BootResult> _booted = [];

  static Future<TestEnv> create({int startMs = base}) async {
    sqfliteFfiInit();
    final dir = await Directory.systemTemp.createTemp('contact_s3_');
    return TestEnv._(
      dir,
      MemorySecretStore(),
      FakeClock(DateTime.fromMillisecondsSinceEpoch(startMs, isUtc: true)),
      FakeBackupExclusion(),
    );
  }

  Bootstrap bootstrap() => Bootstrap(
    secrets: secrets,
    appSupportDir: dir.path,
    deviceClock: device,
    dbFactory: databaseFactoryFfi,
    backup: backup,
  );

  /// 앱을 켠다(Bootstrap 전체 순서).
  Future<BootResult> boot() async {
    final r = await bootstrap().run();
    _booted.add(r);
    return r;
  }

  /// 앱을 끈다(DB 닫기).
  Future<void> shutdown(BootResult r) async {
    await r.engine.dispose();
    await r.storage.close();
    _booted.remove(r);
  }

  /// 기기 시계를 [ms] 만큼 앞으로.
  void advance(int ms) => device.advance(Duration(milliseconds: ms));

  String get dbPath => bootstrap().dbPath;

  Future<void> dispose() async {
    for (final r in List.of(_booted)) {
      await shutdown(r);
    }
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  }
}

/// 바이트 안에 [needle] 이 있는지.
bool containsBytes(List<int> hay, List<int> needle) {
  outer:
  for (var i = 0; i + needle.length <= hay.length; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (hay[i + j] != needle[j]) continue outer;
    }
    return true;
  }
  return false;
}

/// 메시지 초안.
MessageDraft draft(
  String roomId, {
  required int expiresAt,
  // null 을 주면 내용 없는 표시 줄(body·photo_key 없음 — 칸 열쇠를 쓰지 않음).
  String? body = 'hello',
  bool fromMe = false,
  String kind = 'text',
  String? photoName,
  List<int>? photoKey,
  String? msgId,
  int ttl = 86400,
  int? sortAt,
}) => MessageDraft(
  roomId: roomId,
  msgId: msgId ?? newMsgId(),
  fromMe: fromMe,
  kind: kind,
  expiresAt: expiresAt,
  status: fromMe ? 'sending' : 'received',
  body: body == null ? null : utf8.encode(body),
  photoName: photoName,
  photoKey: photoKey,
  ttl: ttl,
  sortAt: sortAt,
);

/// 친구 하나와 방 하나를 바로 만든다(세션 없이).
Future<({String contactId, String roomId})> addFriend(
  BootResult r, {
  String name = 'Friend',
  int ttl = 86400,
}) async {
  final who = await IdentityKeys.generate();
  final cid = await r.storage.contacts.insert(
    ContactDraft(
      deviceId: who.deviceId,
      signPub: who.public.signPub,
      dhPub: who.public.dhPub,
      name: name,
    ),
  );
  final rid = await r.storage.rooms.insert(cid, ttl);
  return (contactId: cid, roomId: rid);
}

/// Alice(R, 저장소 있음)와 Bob(I, 메모리만)이 연결된 상태.
class Pair {
  Pair({
    required this.a,
    required this.alice,
    required this.bob,
    required this.bobSession,
    required this.contact,
    required this.roomId,
    required this.aliceSessionId,
  });

  final BootResult a;
  final IdentityKeys alice;
  final IdentityKeys bob;
  Session bobSession;
  final Contact contact;
  final String roomId;
  final String aliceSessionId;

  /// Bob 이 [body] 글을 봉인해 돌려준다(Bob 세션은 앞으로 감).
  Future<Uint8List> bobSends(String body, {int? nowMs}) async {
    final r = await sessionSend(
      session: bobSession,
      me: bob,
      payload: text(body),
      nowMs: nowMs ?? a.storage.nowMs(),
    );
    bobSession = r.session;
    return r.body;
  }

  /// Alice 가 봉투를 받아 저장한다(PROTOCOL 7장 흐름 그대로, 잠금 안에서).
  Future<ReceivedSave> aliceReceives(
    Uint8List body, {
    required String envelopeId,
  }) async {
    final s = a.storage;
    return a.envelopes.withPeerLock(contact.lockKey, () async {
      final now = s.nowMs();
      final inner = await openEnvelope(body, alice);
      final StoredSession stored;
      final Session next;
      if (inner.prekey != null) {
        final opk = await s.opks.find(inner.prekey!.opkId);
        stored = (await s.sessions.load(opk!.sessionId!))!;
        final r = await receivePrekey(
          me: alice,
          inner: inner,
          opk: opk.record,
          envelopeLocalMs: now,
          nowMs: now,
          existingSession: stored.session,
        );
        next = r.session;
      } else {
        stored = (await s.sessions.chooseForSend(contact.id))!;
        next = (await sessionReceive(
          session: stored.session,
          inner: inner,
          nowMs: now,
        )).session;
      }
      return a.envelopes.saveReceivedEnvelope(
        envelopeId: envelopeId,
        envelopeExpiresAt: now + dayMsT,
        read: stored,
        newState: next,
        message: (roomId) => draft(roomId, expiresAt: now + dayMsT),
      );
    });
  }
}

/// [env] 를 켜고 Bob 의 hello 를 받아 연결한다.
Future<Pair> connectedPair(TestEnv env, {BootResult? booted}) async {
  final a = booted ?? await env.boot();
  final s = a.storage;
  final alice = await IdentityKeys.generate();
  await s.identity.saveKeys(alice);
  final bob = await IdentityKeys.generate();
  final now = s.nowMs();
  final fx = await makeCard(r: alice, ttl: 86400);
  await s.opks.insert(
    opkId: fx.opkId,
    keyPair: fx.opk,
    kind: OpkKind.qr,
    cardTtl: 86400,
    validUntil: now + 30 * 60000,
  );
  final started = await startSession(
    me: bob,
    card: fx.card,
    hello: hello(ttl: 86400, name: 'Bob'),
    nowMs: now,
  );
  final inner = await openEnvelope(started.body, alice);
  final opk = await s.opks.find(inner.prekey!.opkId);
  final r = await receivePrekey(
    me: alice,
    inner: inner,
    opk: opk!.record,
    envelopeLocalMs: now,
    nowMs: now,
  );
  final saved = await a.envelopes.withPeerLock(
    peerLockKey(bob.deviceId),
    () => a.envelopes.saveReceivedEnvelope(
      envelopeId: 'env-hello',
      envelopeExpiresAt: now + dayMsT,
      created: NewPrekeySession(
        session: r.session,
        opkId: fx.opkId,
        usedBySignPub: r.usedBySignPub,
        usedEk: r.usedEk,
        newContact: ContactDraft(
          deviceId: bob.deviceId,
          signPub: bob.public.signPub,
          dhPub: bob.public.dhPub,
          name: 'BOB-CONTACT-NAME',
        ),
        roomTtl: 86400,
      ),
      message: (roomId) =>
          draft(roomId, expiresAt: now + dayMsT, kind: 'connected'),
    ),
  );
  return Pair(
    a: a,
    alice: alice,
    bob: bob,
    bobSession: started.session,
    contact: (await s.contacts.get(saved.contactId))!,
    roomId: saved.roomId!,
    aliceSessionId: saved.sessionId,
  );
}

/// outbox 초안(봉투 바이트는 표식이 든 가짜).
OutboxDraft outboxDraft(
  String roomId, {
  required int expiresAt,
  String envelope = 'ENVELOPE-BYTES',
  int ttl = 86400,
}) => OutboxDraft(
  roomId: roomId,
  msgId: newMsgId(),
  envelope: Uint8List.fromList(utf8.encode(envelope)),
  ttl: ttl,
  expiresAt: expiresAt,
);
