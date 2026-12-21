// 대화 엔진(S6a) 시험 도우미: 두 기기를 연결해 두고(S5 흐름), 서버 요청을 엿보거나 바꾸는 클라이언트.

import 'dart:convert';
import 'dart:typed_data';

import 'package:contact/src/crypto/bytes.dart';
import 'package:contact/src/features/pairing/pairing_service.dart';
import 'package:contact/src/features/room/chat_service.dart';
import 'package:contact/src/net/api_client.dart';
import 'package:flutter_test/flutter_test.dart';

import '../pairing/pairing_helpers.dart';

/// 연결된 두 기기. b 가 a 의 QR 을 찍어 연결했고 a 가 hello 를 받았다.
class Pair {
  Pair(this.a, this.b, this.roomA, this.roomB);
  final Device a;
  final Device b;
  final String roomA;
  final String roomB;

  ChatService get chatA => a.backend.chat;
  ChatService get chatB => b.backend.chat;
}

Future<Pair> pair(FakeNet net, {int ttl = 86400}) async {
  final a = await Device.create(net, 'Alex', ttl: ttl);
  final b = await Device.create(net, '민지');
  final qr = await a.backend.createQr();
  final c = await b.backend.check(qr.text);
  expect(c, isA<CardFresh>());
  final roomB = await b.backend.connect((c as CardFresh).card);
  await b.backend.sender.flush();
  await a.fetch();
  final roomA = (await a.backend.rooms()).single.id;
  return Pair(a, b, roomA, roomB);
}

/// 보낸 뒤 보내기 담당이 끝날 때까지.
Future<void> settle(Device d) => d.backend.sender.flush();

/// 방의 메시지 글(화면 순서).
Future<List<String?>> bodies(Device d, String roomId) async => [
  for (final m in await d.backend.chat.messages(roomId)) m.body,
];

/// 기기의 서명 인증(가져오기를 직접 돌릴 때).
Future<DeviceAuth> authOf(Device d) async {
  final me = await d.boot.storage.identity.load();
  final token = SecretBytes.adopt(me!.deliveryToken!);
  try {
    return await DeviceAuth.fromToken(d.keys, token);
  } finally {
    token.destroy();
  }
}

/// 기기 클라이언트를 감싸 몇몇 요청만 바꾸는 클라이언트.
class ProbeApi implements ApiClient {
  ProbeApi(this.inner);
  final HttpApiClient inner;

  /// ack 직전에 부름(던지면 ack 실패).
  Future<void> Function(List<String> ids)? beforeAck;

  /// 보내기 결과의 server_ts 를 바꿈.
  int Function(int serverTs)? mapServerTs;

  /// 다음 보내기 요청들이 차례로 던질 오류(서버에 닿지 않음). 비면 정상.
  final List<ApiException> sendThrows = [];

  /// 보내기 요청 수.
  int sendCalls = 0;

  @override
  Future<RegisterResult> register(DeviceAuth auth) => inner.register(auth);

  @override
  Future<void> deleteMe(DeviceAuth auth) => inner.deleteMe(auth);

  @override
  Future<EnvelopePage> fetchPage(
    DeviceAuth auth, {
    int after = 0,
    int limit = maxFetchLimit,
  }) => inner.fetchPage(auth, after: after, limit: limit);

  @override
  Future<int> ack(DeviceAuth auth, List<String> ids) async {
    final f = beforeAck;
    if (f != null) await f(ids);
    return inner.ack(auth, ids);
  }

  @override
  Future<int> createInvite(DeviceAuth auth, String id) =>
      inner.createInvite(auth, id);

  @override
  Future<void> claimInvite(String id) => inner.claimInvite(id);

  @override
  Future<void> setPush(DeviceAuth auth, String kind, String token) =>
      inner.setPush(auth, kind, token);

  @override
  Future<void> clearPush(DeviceAuth auth) => inner.clearPush(auth);

  @override
  int registrationCount(String deviceId) => inner.registrationCount(deviceId);

  @override
  Future<SentEnvelopeInfo> sendEnvelope({
    required List<int> token,
    required String to,
    required int ttl,
    required List<int> body,
  }) async {
    sendCalls++;
    if (sendThrows.isNotEmpty) throw sendThrows.removeAt(0);
    final r = await inner.sendEnvelope(
      token: token,
      to: to,
      ttl: ttl,
      body: body,
    );
    final m = mapServerTs;
    if (m == null) return r;
    return SentEnvelopeInfo(
      id: r.id,
      serverTs: m(r.serverTs),
      expiresAt: r.expiresAt,
    );
  }

  @override
  Future<UploadedBlob> uploadBlob({
    required List<int> token,
    required String to,
    required int ttl,
    required List<int> blob,
  }) => inner.uploadBlob(token: token, to: to, ttl: ttl, blob: blob);

  @override
  Future<Uint8List> getBlob(
    DeviceAuth auth,
    String id, {
    required int maxBytes,
  }) => inner.getBlob(auth, id, maxBytes: maxBytes);

  @override
  Future<void> deleteBlob(DeviceAuth auth, String id) =>
      inner.deleteBlob(auth, id);

  @override
  void close() {}
}

/// 글 바이트(시험 비교용).
List<int> utf(String s) => utf8.encode(s);
