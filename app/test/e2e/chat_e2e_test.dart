// e2e(S6a): 실제 Go 서버로 두 기기가 글을 주고받는다(화면 없이 서비스로). 실시간 연결(서명한 WebSocket)·
// 가져오기·보내기 상태·모두에게서 지우기·상대 기기 삭제(404 → gone)를 확인한다.
//
// 실행: 서버를 켜 둔 뒤(-web-dir 로 web/ 도 함께)
//   flutter test test/e2e --dart-define=CONTACT_E2E_SERVER=http://127.0.0.1:8080
// 값이 없으면 건너뛴다. 기기 시계는 지금 시각에서 시작하는 FakeClock(서버 시각과 거의 같음).

import 'dart:convert';

import 'package:contact/src/app_state.dart';
import 'package:contact/src/crypto/bytes.dart';
import 'package:contact/src/crypto/delivery_token.dart';
import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/data/bootstrap.dart';
import 'package:contact/src/data/repos/identity_repo.dart';
import 'package:contact/src/features/pairing/pairing_service.dart';
import 'package:contact/src/features/room/chat_service.dart';
import 'package:contact/src/net/api_client.dart';
import 'package:contact/src/net/realtime.dart';
import 'package:contact/src/net/server_time.dart';
import 'package:contact/src/net/signer.dart';
import 'package:flutter_test/flutter_test.dart';

import '../data/storage_helpers.dart';

const String _server = String.fromEnvironment('CONTACT_E2E_SERVER');

class _Device {
  _Device(this.env, this.boot, this.keys, this.api, this.backend, this.time);

  final TestEnv env;
  final BootResult boot;
  final IdentityKeys keys;
  final HttpApiClient api;
  final StoragePairingBackend backend;
  final ServerTime time;
  bool deleted = false;

  ChatService get chat => backend.chat;

  static Future<_Device> create(String name) async {
    final env = await TestEnv.create(
      startMs: DateTime.now().millisecondsSinceEpoch,
    );
    final boot = await env.boot();
    final s = boot.storage;
    final keys = await IdentityKeys.generate();
    await s.identity.saveKeys(keys);
    final token = newDeliveryToken();
    await s.identity.save(
      MyProfile(name: name, deliveryToken: token.copyBytes(), registered: true),
    );
    final time = ServerTime(clock: s.clock, deviceClock: env.device);
    final api = HttpApiClient(origin: _server, time: time);
    await api.register(await DeviceAuth.fromToken(keys, token));
    token.destroy();
    final backend = StoragePairingBackend(
      storage: s,
      profile: RepoProfileStore(s.identity),
      api: api,
      time: time,
      webBase: '$_server/contact',
      startPolling: false,
      // 폴링 예비는 사실상 끈다(켜지는 순간 한 번만) — 실시간 경로만으로 받는지 보려고.
      pollInterval: const Duration(hours: 1),
      realtime: const IoRealtimeConnector(),
      serverOrigin: _server,
      expiryChanges: boot.engine.changes,
    );
    return _Device(env, boot, keys, api, backend, time);
  }

  Future<DeviceAuth> auth() async =>
      DeviceAuth(keys: keys, deliveryHash: List<int>.filled(32, 0));

  Future<void> deleteFromServer() async {
    await api.deleteMe(await auth());
    deleted = true;
  }

  Future<void> dispose() async {
    await backend.close();
    if (!deleted) {
      try {
        await api.deleteMe(await auth());
      } catch (_) {}
    }
    api.close();
    await env.dispose();
  }
}

/// [cond] 가 참이 될 때까지(최대 [limit]) 기다린다.
Future<void> waitFor(
  Future<bool> Function() cond, {
  Duration limit = const Duration(seconds: 5),
  String reason = '',
}) async {
  final end = DateTime.now().add(limit);
  while (!await cond()) {
    if (DateTime.now().isAfter(end)) fail('시간 안에 되지 않음: $reason');
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}

void main() {
  final skip = _server.isEmpty
      ? 'CONTACT_E2E_SERVER 가 없어 실제 서버 e2e 를 건너뜀'
      : null;

  group('실제 서버 대화', skip: skip, () {
    final devices = <_Device>[];

    tearDown(() async {
      for (final d in devices) {
        await d.dispose();
      }
      devices.clear();
    });

    Future<_Device> device(String name) async {
      final d = await _Device.create(name);
      devices.add(d);
      return d;
    }

    // b 가 a 의 QR 로 연결하고 a 가 hello 를 받는다. (a 방, b 방)
    Future<(String, String)> connect(_Device a, _Device b) async {
      final qr = await a.backend.createQr();
      final c = await b.backend.check(qr.text);
      final roomB = await b.backend.connect((c as CardFresh).card);
      await b.backend.sender.flush();
      await a.backend.fetchOnce();
      final roomA = (await a.backend.rooms()).single.id;
      return (roomA, roomB);
    }

    Future<List<String?>> bodies(_Device d, String room) async => [
      for (final m in await d.chat.messages(room)) m.body,
    ];

    Future<void> goLive(_Device d) async {
      d.backend.sync.setReady(true);
      await waitFor(
        () async => d.backend.sync.realtime!.connected,
        reason: '실시간 연결 ready',
      );
    }

    test('realtime_signed_upgrade_accepted', () async {
      final a = await device('Alex');
      // 정상 요청으로 시계 차이를 잰다.
      await a.api.fetchPage(await a.auth());
      final headers = await RequestSigner(a.keys).sign(
        method: 'GET',
        requestUri: realtimePath,
        tsMs: a.time.serverNowMs(),
        body: const <int>[],
      );
      expect(headers.keys, isNot(contains('Origin')));
      final socket = await const IoRealtimeConnector().connect(
        realtimeUrl(_server),
        headers,
      );
      final first = await socket.frames.first.timeout(
        const Duration(seconds: 5),
      );
      final m = jsonDecode(first as String) as Map<String, dynamic>;
      expect(m['t'], 'ready');
      expect(m['now'], isA<int>());
      await socket.close(1000);
      // 서명이 틀리면 업그레이드되지 않는다.
      final bad = Map.of(headers)..[SigHeaders.nonce] = 'A' * 22;
      await expectLater(
        const IoRealtimeConnector().connect(realtimeUrl(_server), bad),
        throwsA(anything),
      );
    });

    test('chat_two_devices_text_roundtrip', () async {
      final a = await device('Alex');
      final b = await device('민지');
      final (roomA, roomB) = await connect(a, b);
      await goLive(a);
      expect(await b.chat.sendText(roomB, '실시간 안녕'), SendResult.queued);
      await b.backend.sender.flush();
      expect((await b.chat.messages(roomB)).single.status, MessageStatus.sent);
      // 폴링 없이 실시간 new 만으로 5초 안에.
      await waitFor(
        () async => (await bodies(a, roomA)).isNotEmpty,
        reason: '실시간으로 받기',
      );
      expect(await bodies(a, roomA), ['실시간 안녕']);
      // 시험 기기 시계는 저절로 흐르지 않으므로 실제처럼 조금 흘린다(받은 글의 순서 = 서버가 받은 때).
      a.env.advance(1000);
      b.env.advance(1000);
      // 답장(a → b, b 는 가져오기로).
      expect(await a.chat.sendText(roomA, '답장'), SendResult.queued);
      await a.backend.sender.flush();
      await b.backend.fetchOnce();
      expect(await bodies(b, roomB), ['실시간 안녕', '답장']);
    });

    // S13: 서버에 실제로 쌓인 봉투 크기로는 연결 시작(type 0x02)과 보통 글(0x01)을 가를 수 없다.
    // 받는 쪽이 ack 하기 전에 서버에서 가져와 body 길이를 잰다.
    test('pairing_envelope_same_size_as_text', () async {
      final a = await device('Alex');
      final b = await device('민지');
      final qr = await a.backend.createQr();
      final c = await b.backend.check(qr.text);
      final roomB = await b.backend.connect((c as CardFresh).card);
      // 답을 받기 전이라 b 의 다음 글도 type 0x02.
      expect(await b.chat.sendText(roomB, 'a'), SendResult.queued);
      await b.backend.sender.flush();
      final toA = await a.api.fetchPage(await a.auth());
      expect([for (final e in toA.envelopes) e.body.length], [585, 585]);
      await a.backend.fetchOnce();
      final roomA = (await a.backend.rooms()).single.id;
      // a 의 답은 type 0x01 — 같은 585.
      expect(await a.chat.sendText(roomA, 'a'), SendResult.queued);
      await a.backend.sender.flush();
      final toB = await b.api.fetchPage(await b.auth());
      expect([for (final e in toB.envelopes) e.body.length], [585]);
      await b.backend.fetchOnce();
      expect(await bodies(b, roomB), ['a', 'a']);
    });

    test('chat_out_of_order_delivery', () async {
      final a = await device('Alex');
      final b = await device('민지');
      final (roomA, roomB) = await connect(a, b);
      final sent = [for (var i = 0; i < 8; i++) '글 $i'];
      for (final t in sent) {
        await b.chat.sendText(roomB, t);
      }
      await b.backend.sender.flush();
      expect(await a.backend.fetchOnce(), sent.length);
      expect(await bodies(a, roomA), sent);
      expect(await a.backend.fetchOnce(), 0, reason: '모두 ack');
    });

    test('chat_offline_then_fetch', () async {
      final a = await device('Alex');
      final b = await device('민지');
      final (roomA, roomB) = await connect(a, b);
      await goLive(a);
      a.backend.setForeground(false);
      expect(a.backend.sync.realtime!.connected, isFalse);
      await b.chat.sendText(roomB, '없는 동안');
      await b.backend.sender.flush();
      await Future<void>.delayed(const Duration(seconds: 2));
      expect(await bodies(a, roomA), isEmpty, reason: '뒤에서는 받지 않음');
      a.backend.setForeground(true);
      await waitFor(
        () async => (await bodies(a, roomA)).isNotEmpty,
        reason: '앞으로 오면 받기',
      );
      expect(await bodies(a, roomA), ['없는 동안']);
    });

    test('chat_delete_for_everyone', () async {
      final a = await device('Alex');
      final b = await device('민지');
      final (roomA, roomB) = await connect(a, b);
      await b.chat.sendText(roomB, '지울 글');
      await b.chat.sendText(roomB, '남길 글');
      await b.backend.sender.flush();
      await a.backend.fetchOnce();
      expect(await bodies(a, roomA), ['지울 글', '남길 글']);
      final target = (await b.chat.messages(roomB)).first;
      expect(await b.chat.deleteForEveryone(target.id), DeleteResult.everyone);
      await b.backend.sender.flush();
      expect(await bodies(b, roomB), ['남길 글']);
      await a.backend.fetchOnce();
      expect(await bodies(a, roomA), ['남길 글']);
    });

    test('chat_recipient_deleted_marks_gone', () async {
      final a = await device('Alex');
      final b = await device('민지');
      final (roomA, _) = await connect(a, b);
      await b.deleteFromServer();
      expect(await a.chat.sendText(roomA, '닿지 않음'), SendResult.queued);
      await a.backend.sender.flush();
      final m = (await a.chat.messages(roomA)).single;
      expect(m.status, MessageStatus.gone);
      final sum = (await a.chat.chats()).single;
      expect(sum.peerGone, isTrue);
      expect(await a.chat.sendText(roomA, '또'), SendResult.recipientGone);
    });

    // 지워졌던 상대가 같은 열쇠·같은 토큰으로 다시 등록하고(PROTOCOL 3.1) 글을 보내면 "더 보낼 수 없음"이 풀린다
    // (S6a 넓은 검정 2번).
    test('peer_gone_cleared_when_peer_writes_again', () async {
      final a = await device('Alex');
      final b = await device('민지');
      final (roomA, roomB) = await connect(a, b);
      await b.deleteFromServer();
      expect(await a.chat.sendText(roomA, '닿지 않음'), SendResult.queued);
      await a.backend.sender.flush();
      expect((await a.chat.chats()).single.peerGone, isTrue);
      // b 가 같은 토큰으로 다시 등록.
      final me = await b.boot.storage.identity.load();
      final token = SecretBytes.adopt(me!.deliveryToken!);
      try {
        await b.api.register(await DeviceAuth.fromToken(b.keys, token));
      } finally {
        token.destroy();
      }
      b.deleted = false;
      expect(await b.chat.sendText(roomB, '돌아왔어'), SendResult.queued);
      await b.backend.sender.flush();
      await a.backend.fetchOnce();
      expect(await bodies(a, roomA), contains('돌아왔어'));
      expect((await a.chat.chats()).single.peerGone, isFalse);
      expect(await a.chat.sendText(roomA, '다시 보냄'), SendResult.queued);
      await a.backend.sender.flush();
      final sent = (await a.chat.messages(
        roomA,
      )).where((m) => m.body == '다시 보냄').single;
      expect(sent.status, MessageStatus.sent);
      await b.backend.fetchOnce();
      expect(await bodies(b, roomB), contains('다시 보냄'));
    });
  });
}
