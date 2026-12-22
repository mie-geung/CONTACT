// 사진 보내기·받기 엔진(S7) 단위 시험: 실제 저장소 두 벌 + 메모리 가짜 서버(blob 포함).
// 보내기(올리기 → 로컬 파일 → outbox), 받기(내려받기·검증·저장·서버 삭제), 실패 처리, 다시 보내기, 만료·지우기 때
// 파일 삭제, 디스크에 평문 없음, 시작 때 고아 파일 정리.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:contact/src/features/photo/photo_prepare.dart';
import 'package:contact/src/features/photo/photo_service.dart';
import 'package:contact/src/features/room/chat_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../chat/chat_helpers.dart';
import '../data/storage_helpers.dart' show containsBytes;
import '../pairing/pairing_helpers.dart';
import 'photo_test_helpers.dart';

void main() {
  late FakeNet net;
  setUp(() => net = FakeNet());
  tearDown(() => net.dispose());

  PreparedPhoto photo([int w = 60, int h = 80]) =>
      preparePhotoSync(testJpeg(w, h, gps: true));

  List<File> mediaFiles(Device d) => [
    for (final e in Directory(d.boot.storage.mediaDir).listSync())
      if (e is File) e,
  ];

  Future<ChatMessage> onlyMessage(Device d, String room) async =>
      (await d.backend.chat.messages(room)).single;

  // b 가 a 에게 사진을 보내고 서버까지 보낸 상태. (pair, 보낸 JPEG)
  Future<(Pair, Uint8List)> sent({int ttl = 86400}) async {
    final p = await pair(net, ttl: ttl);
    final ph = photo();
    final jpeg = Uint8List.fromList(ph.jpeg);
    expect(await p.b.backend.photos.sendPhoto(p.roomB, ph), SendResult.queued);
    await settle(p.b);
    return (p, jpeg);
  }

  test('photo_send_flow (올리기 → 내 말풍선 → photo 봉투)', () async {
    final (p, jpeg) = await sent();
    // 서버에 blob 하나(받는 사람 = a).
    expect(net.server.blobs.length, 1);
    final blob = net.server.blobs.values.single;
    expect(blob.$1, p.a.id);
    // 보낸 쪽: 사진 말풍선, 보냄, 파일 = 올린 blob 과 같은 바이트.
    final m = await onlyMessage(p.b, p.roomB);
    expect(m.kind, 'photo');
    expect(m.fromMe, isTrue);
    expect(m.status, MessageStatus.sent);
    expect(m.photo!.ready, isTrue);
    expect((m.photo!.width, m.photo!.height), (60, 80));
    final files = mediaFiles(p.b);
    expect(files.single.readAsBytesSync(), blob.$2);
    expect(await p.b.backend.photos.open(m.id), jpeg);
    // 대화 목록 미리보기는 종류만.
    final c = (await p.b.backend.chat.chats()).single;
    expect(c.lastKind, 'photo');
    expect(c.preview, isNull);
    // 봉투가 한 통 서버에 있다(a 의 편지함).
    expect(p.a.inbox(), 1);
  });

  test('photo_receive_downloads_then_deletes_blob', () async {
    final (p, jpeg) = await sent();
    await p.a.fetch();
    final m = await onlyMessage(p.a, p.roomA);
    expect(m.kind, 'photo');
    expect(m.fromMe, isFalse);
    expect(m.photo!.ready, isTrue);
    expect(await p.a.backend.photos.open(m.id), jpeg);
    // 서버 blob 은 지워졌고, 받기 요청 다음에 지우기 요청이 있었다.
    expect(net.server.blobs, isEmpty);
    final paths = [
      for (final r in net.server.requests)
        if (r.requestUri.startsWith('/v1/blobs/')) '${r.method} blob',
    ];
    expect(paths, ['GET blob', 'DELETE blob']);
    // 받은 파일은 받은 blob 바이트 그대로(평문 아님).
    final f = mediaFiles(p.a).single.readAsBytesSync();
    expect(f[0], 0x01);
  });

  test('blocked_peer_photo_blob_deleted (S11a 넓은 검정 4번)', () async {
    final p = await pair(net);
    // a 가 b 를 차단한 뒤 b 가 사진 3장을 보낸다.
    expect(await p.a.backend.safety.block(p.roomA), isTrue);
    for (var i = 0; i < 3; i++) {
      expect(
        await p.b.backend.photos.sendPhoto(p.roomB, photo()),
        SendResult.queued,
      );
    }
    await settle(p.b);
    expect(net.server.blobs.length, 3);
    await p.a.fetch();
    await p.a.backend.photos.downloadsIdle();
    expect(p.a.inbox(), 0, reason: '봉투는 ack');
    expect(net.server.blobs, isEmpty, reason: '차단한 상대의 사진 blob 도 서버에서 지움');
    expect(
      [
        for (final r in net.server.requests)
          if (r.requestUri.startsWith('/v1/blobs/')) r.method,
      ],
      everyElement('DELETE'),
      reason: '내려받지 않고 지우기만',
    );
    expect(mediaFiles(p.a), isEmpty);
    expect(await p.a.boot.storage.db.query('messages'), isEmpty);
  });

  test('photo_send_upload_failure_keeps_nothing', () async {
    final p = await pair(net);
    net.server.blobUploadFailures.add((503, 'internal'));
    expect(
      await p.b.backend.photos.sendPhoto(p.roomB, photo()),
      SendResult.unavailable,
    );
    expect(await p.b.backend.chat.messages(p.roomB), isEmpty);
    expect(mediaFiles(p.b), isEmpty);
    expect(await p.b.boot.storage.db.query('outbox'), isEmpty);
    // 받는 사람 토큰이 틀리면(상대가 서버에 없음) 더 보낼 수 없음.
    net.server.blobUploadFailures.add((404, 'unknown_recipient'));
    expect(
      await p.b.backend.photos.sendPhoto(p.roomB, photo()),
      SendResult.recipientGone,
    );
    expect(mediaFiles(p.b), isEmpty);
  });

  test(
    'photo_receive_bad_hash_unavailable (변조된 blob → 받을 수 없음, 서버에서도 지움)',
    () async {
      final (p, _) = await sent();
      net.server.mapBlobDownload = (b) => Uint8List.fromList(b)..[30] ^= 1;
      await p.a.fetch();
      final m = await onlyMessage(p.a, p.roomA);
      expect(m.status, photoUnavailableStatus);
      expect(m.photo!.ready, isFalse);
      expect(mediaFiles(p.a), isEmpty);
      expect(net.server.blobs, isEmpty);
      expect(await p.a.backend.photos.open(m.id), isNull);
      // 다음 가져오기에서 다시 받지 않는다.
      final before = net.server.requests.length;
      await p.a.fetch();
      expect(
        net.server.requests
            .skip(before)
            .where((r) => r.requestUri.startsWith('/v1/blobs/')),
        isEmpty,
      );
    },
  );

  test('blob 이 서버에 없으면(404) 받을 수 없음, 연결 실패는 다음에 다시', () async {
    final (p, jpeg) = await sent();
    net.server.blobGetFailures.add((503, 'internal'));
    await p.a.fetch();
    var m = await onlyMessage(p.a, p.roomA);
    expect(m.status, MessageStatus.received);
    expect(m.photo!.ready, isFalse);
    // 다음 가져오기에서 받는다.
    await p.a.fetch();
    m = await onlyMessage(p.a, p.roomA);
    expect(m.photo!.ready, isTrue);
    expect(await p.a.backend.photos.open(m.id), jpeg);

    // 새 사진: 서버에서 먼저 사라짐 → unavailable.
    await p.b.backend.photos.sendPhoto(p.roomB, photo());
    await settle(p.b);
    net.server.blobs.clear();
    await p.a.fetch();
    final ms = await p.a.backend.chat.messages(p.roomA);
    expect(ms.last.status, photoUnavailableStatus);
  });

  test('photo_retry_reencrypts_same_blob (봉투 400 → failed → 다시 보내기)', () async {
    final p = await pair(net);
    net.server.sendFailures.add((400, 'bad_request'));
    final ph = photo();
    final jpeg = Uint8List.fromList(ph.jpeg);
    expect(await p.b.backend.photos.sendPhoto(p.roomB, ph), SendResult.queued);
    await settle(p.b);
    var m = await onlyMessage(p.b, p.roomB);
    expect(m.status, MessageStatus.failed);
    expect(net.server.blobs.length, 1);
    expect(await p.b.backend.chat.retry(m.id), SendResult.queued);
    await settle(p.b);
    m = await onlyMessage(p.b, p.roomB);
    expect(m.status, MessageStatus.sent);
    expect(net.server.blobs.length, 1, reason: '다시 올리지 않음');
    await p.a.fetch();
    final got = await onlyMessage(p.a, p.roomA);
    expect(await p.a.backend.photos.open(got.id), jpeg);
  });

  test('photo_file_deleted_at_expiry (양쪽 파일·행이 만료 때 사라짐)', () async {
    final (p, _) = await sent(ttl: 3600);
    await p.a.fetch();
    expect(mediaFiles(p.a), hasLength(1));
    expect(mediaFiles(p.b), hasLength(1));
    net.advance(const Duration(hours: 1, seconds: 1));
    await p.a.boot.engine.sweep();
    await p.b.boot.engine.sweep();
    expect(mediaFiles(p.a), isEmpty);
    expect(mediaFiles(p.b), isEmpty);
    expect(await p.a.boot.storage.db.query('messages'), isEmpty);
    expect(await p.b.boot.storage.db.query('messages'), isEmpty);
    expect(await p.a.boot.storage.db.query('file_trash'), isEmpty);
  });

  test('받기 전에 만료되면 내려받지 않고 서버 blob 은 서버 만료로', () async {
    final (p, _) = await sent(ttl: 3600);
    net.advance(const Duration(hours: 1, seconds: 1));
    await p.a.fetch();
    expect(mediaFiles(p.a), isEmpty);
    expect(await p.a.backend.chat.messages(p.roomA), isEmpty);
  });

  test('photo_delete_for_everyone_removes_files', () async {
    final (p, _) = await sent();
    await p.a.fetch();
    final mine = await onlyMessage(p.b, p.roomB);
    expect(
      await p.b.backend.chat.deleteForEveryone(mine.id),
      DeleteResult.everyone,
    );
    expect(mediaFiles(p.b), isEmpty);
    await settle(p.b);
    await p.a.fetch();
    expect(await p.a.backend.chat.messages(p.roomA), isEmpty);
    expect(mediaFiles(p.a), isEmpty);
  });

  test('no_plaintext_jpeg_on_disk (사진 폴더·DB 어디에도 평문 JPEG 없음)', () async {
    final (p, jpeg) = await sent();
    await p.a.fetch();
    for (final d in [p.a, p.b]) {
      final media = mediaFiles(d);
      expect(media, isNotEmpty);
      for (final f in media) {
        final b = f.readAsBytesSync();
        expect(b[0] == 0xFF && b[1] == 0xD8, isFalse);
      }
      // 앱 저장 폴더 전체(DB 포함)에 JPEG 머리·내용 조각이 없다.
      for (final e in d.env.dir.listSync(recursive: true)) {
        if (e is! File) continue;
        final b = e.readAsBytesSync();
        expect(containsBytes(b, jpeg.sublist(0, 20)), isFalse, reason: e.path);
        expect(
          containsBytes(b, jpeg.sublist(jpeg.length - 64)),
          isFalse,
          reason: e.path,
        );
      }
    }
  });

  test(
    'orphan_media_cleaned_at_start (어느 행도 가리키지 않는 사진 파일은 시작 때 지움)',
    () async {
      final (p, _) = await sent();
      final s = p.b.boot.storage;
      final kept = mediaFiles(p.b).single.path;
      final stray = File('${s.mediaDir}/${s.newMediaName()}')
        ..writeAsBytesSync([1, 2, 3]);
      final other = File('${s.mediaDir}/not-a-media-name.txt')
        ..writeAsBytesSync([4]);
      // 앱을 껐다 켠다(Bootstrap 전체 순서).
      await p.b.backend.close();
      await p.b.env.shutdown(p.b.boot);
      final again = await p.b.env.boot();
      expect(File(kept).existsSync(), isTrue);
      expect(stray.existsSync(), isFalse);
      expect(other.existsSync(), isTrue, reason: '모양이 다른 이름은 건드리지 않음');
      expect(await again.storage.fileTrash.removeUnreferencedMedia(), 0);
    },
  );

  // ------------------------------------------------ S7 넓은 검정 고침(문제 3·4·5·10)

  group('받기 검증·일시 실패(S7 고침)', () {
    test(
      'photo_receive_redirect_is_transient (302·HTML 오류 한 번 → 다음에 받음)',
      () async {
        final (p, jpeg) = await sent();
        net.server.blobGetRaw.addAll([
          (302, 'text/html', [0x3C]),
          (403, 'text/html', '<html>proxy</html>'.codeUnits),
        ]);
        await p.a.fetch();
        var m = await onlyMessage(p.a, p.roomA);
        expect(m.status, MessageStatus.received);
        expect(m.photo!.ready, isFalse);
        expect(net.server.blobs, hasLength(1), reason: '서버 blob 을 지우지 않음');
        await p.a.fetch();
        m = await onlyMessage(p.a, p.roomA);
        expect(m.status, MessageStatus.received);
        await p.a.fetch();
        m = await onlyMessage(p.a, p.roomA);
        expect(m.photo!.ready, isTrue);
        expect(await p.a.backend.photos.open(m.id), jpeg);
        expect(net.server.blobs, isEmpty);
      },
    );

    test('종속 포털의 200 HTML(크기 아무거나) → 일시 실패, 다음에 받음', () async {
      final (p, jpeg) = await sent();
      final size = net.server.blobs.values.single.$2.length;
      net.server.blobGetRaw.addAll([
        (200, 'text/html', List.filled(size * 2, 0x20)),
        (200, 'text/html', List.filled(size, 0x20)),
      ]);
      await p.a.fetch();
      await p.a.fetch();
      var m = await onlyMessage(p.a, p.roomA);
      expect(m.status, MessageStatus.received);
      expect(net.server.blobs, hasLength(1));
      await p.a.fetch();
      m = await onlyMessage(p.a, p.roomA);
      expect(await p.a.backend.photos.open(m.id), jpeg);
    });

    test('서버 바이트 응답이 기대 크기보다 크면 받을 수 없음 + 서버에서 지움', () async {
      final (p, _) = await sent();
      net.server.mapBlobDownload = (b) => Uint8List.fromList([...b, 0]);
      await p.a.fetch();
      final m = await onlyMessage(p.a, p.roomA);
      expect(m.status, photoUnavailableStatus);
      expect(net.server.blobs, isEmpty);
      expect(mediaFiles(p.a), isEmpty);
    });

    test('photo_receive_rejects_non_jpeg (준비를 건너뛴 큰 PNG → 받을 수 없음)', () async {
      final p = await pair(net);
      // 작은 파일 안의 아주 큰 그림(풀면 수백 MB). 메타는 작다고 속인다.
      final bomb = img.encodePng(
        img.Image(width: 6000, height: 6000, numChannels: 1),
        level: 9,
      );
      expect(
        await p.b.backend.photos.sendPhoto(
          p.roomB,
          PreparedPhoto(jpeg: bomb, width: 100, height: 100),
        ),
        SendResult.queued,
      );
      await settle(p.b);
      await p.a.fetch();
      final m = await onlyMessage(p.a, p.roomA);
      expect(m.status, photoUnavailableStatus);
      expect(m.photo!.ready, isFalse);
      expect(mediaFiles(p.a), isEmpty);
      expect(net.server.blobs, isEmpty);
      expect(await p.a.backend.photos.open(m.id), isNull);
    });

    test('JPEG 크기가 메타와 다르면 받을 수 없음', () async {
      final p = await pair(net);
      final real = photo(60, 80);
      // 메타만 바꾼다(가로 61 이라 속임).
      expect(
        await p.b.backend.photos.sendPhoto(
          p.roomB,
          PreparedPhoto(jpeg: real.jpeg, width: 61, height: 80),
        ),
        SendResult.queued,
      );
      await settle(p.b);
      await p.a.fetch();
      final m = await onlyMessage(p.a, p.roomA);
      expect(m.status, photoUnavailableStatus);
      expect(mediaFiles(p.a), isEmpty);
    });

    test('photo_download_does_not_block_fetch (느린 내려받기 중에도 새 글을 받음)', () async {
      final (p, jpeg) = await sent();
      final gate = Completer<void>();
      net.server.beforeBlobGet = () => gate.future;
      // 첫 가져오기: 사진 메시지를 받고, 내려받기는 기다리지 않고 끝난다.
      expect(await p.a.backend.fetchOnce(), 1);
      // 내려받기가 막혀 있는 동안 온 글도 바로 받는다.
      expect(await p.b.backend.chat.sendText(p.roomB, 'hi'), SendResult.queued);
      await settle(p.b);
      expect(await p.a.backend.fetchOnce(), 1);
      final ms = await p.a.backend.chat.messages(p.roomA);
      expect(ms.map((m) => m.kind), ['photo', 'text']);
      expect(ms.first.photo!.ready, isFalse);
      // 풀어 주면 사진도 받는다.
      gate.complete();
      net.server.beforeBlobGet = null;
      await p.a.backend.photos.downloadsIdle();
      final got = (await p.a.backend.chat.messages(p.roomA)).first;
      expect(got.photo!.ready, isTrue);
      expect(await p.a.backend.photos.open(got.id), jpeg);
    });

    test('지난번 서버 지우기 실패가 다음 사진 받기를 막지 않음', () async {
      final (p, _) = await sent();
      net.server.blobDeleteFailures.add((500, 'internal'));
      await p.a.fetch();
      expect((await onlyMessage(p.a, p.roomA)).photo!.ready, isTrue);
      expect(net.server.blobs, hasLength(1), reason: '지우기 실패 → 다음 차례에 다시');
      // 둘째 사진. 남은 blob 지우기가 또 실패해도(429) 새 사진은 받는다.
      await p.b.backend.photos.sendPhoto(p.roomB, photo());
      await settle(p.b);
      net.server.blobDeleteFailures.add((429, 'rate_limited'));
      await p.a.fetch();
      final ms = await p.a.backend.chat.messages(p.roomA);
      expect(ms.map((m) => m.photo!.ready), [true, true]);
      // 그다음 차례에 남은 것도 지운다.
      await p.a.fetch();
      expect(net.server.blobs, isEmpty);
    });
  });

  // S7 넓은 검정 8번: 방 시간이 바뀐 뒤 실패한 사진을 다시 보내도 ttl 은 처음(= 서버 blob 을 올린 ttl) 그대로.
  for (final (name, to) in [('줄임', 3600), ('늘림', 604800)]) {
    test('photo_retry_keeps_blob_ttl_after_room_ttl_change ($name)', () async {
      final p = await pair(net);
      net.server.sendFailures.add((400, 'bad_request'));
      final ph = photo();
      final jpeg = Uint8List.fromList(ph.jpeg);
      expect(
        await p.b.backend.photos.sendPhoto(p.roomB, ph),
        SendResult.queued,
      );
      await settle(p.b);
      var m = await onlyMessage(p.b, p.roomB);
      expect(m.status, MessageStatus.failed);
      final blobExp = net.server.blobs.values.single.$3;
      // 방 시간 바꾸기: b 가 요청, a 가 수락, b 가 받음.
      expect(
        await p.b.backend.chat.requestTimer(p.roomB, to),
        TimerResult.queued,
      );
      await settle(p.b);
      await p.a.fetch();
      expect(await p.a.backend.chat.acceptTimer(p.roomA), TimerResult.queued);
      await settle(p.a);
      await p.b.fetch();
      expect((await p.b.backend.chat.chat(p.roomB))!.roomTtl, to);
      net.advance(const Duration(minutes: 5));
      expect(await p.b.backend.chat.retry(m.id), SendResult.queued);
      await settle(p.b);
      m = await onlyMessage(p.b, p.roomB);
      expect(m.status, MessageStatus.sent);
      final env = net.server.inboxOf(p.a.id).last;
      expect((env.expiresAt - env.serverTs) ~/ 1000, 86400, reason: '봉투 ttl');
      await p.a.fetch();
      final got = await onlyMessage(p.a, p.roomA);
      expect(await p.a.backend.photos.open(got.id), jpeg);
      final row = (await p.a.boot.storage.db.query(
        'messages',
        columns: ['ttl', 'expires_at'],
      )).single;
      expect(row['ttl'], 86400);
      // 받는 쪽 만료는 서버 blob 만료에서 다시 보내기까지 걸린 시간(5분 남짓) 이상 벗어나지 않는다.
      expect(
        (row['expires_at'] as int) - blobExp,
        lessThanOrEqualTo(const Duration(minutes: 6).inMilliseconds),
      );
      // 보낸 쪽 만료는 늘지 않는다.
      final mine = (await p.b.boot.storage.db.query(
        'messages',
        columns: ['ttl', 'expires_at'],
      )).single;
      expect(mine['ttl'], 86400);
      expect(mine['expires_at'] as int, lessThanOrEqualTo(blobExp + 1000));
    });
  }

  // S7 넓은 검정 9번: 상대가 받기 전에 지운 사진의 서버 blob 은 받는 쪽이 지운다.
  test('photo_delete_before_download_deletes_blob', () async {
    final (p, _) = await sent();
    // 첫 가져오기에서는 blob 받기가 일시 실패(메시지 행만 생기고 파일 없음).
    net.server.blobGetFailures.add((503, 'internal'));
    await p.a.fetch();
    expect((await onlyMessage(p.a, p.roomA)).photo!.ready, isFalse);
    expect(net.server.blobs, hasLength(1));
    // 보낸 사람이 모두에게서 지움 → a 가 지우기 신호를 받으면 행과 서버 blob 이 모두 사라짐.
    final mine = await onlyMessage(p.b, p.roomB);
    expect(
      await p.b.backend.chat.deleteForEveryone(mine.id),
      DeleteResult.everyone,
    );
    await settle(p.b);
    final before = net.server.requests.length;
    await p.a.fetch();
    expect(await p.a.backend.chat.messages(p.roomA), isEmpty);
    expect(mediaFiles(p.a), isEmpty);
    expect(net.server.blobs, isEmpty, reason: '받는 쪽이 서버 blob 을 지움');
    final blobReqs = [
      for (final r in net.server.requests.skip(before))
        if (r.requestUri.startsWith('/v1/blobs/')) r.method,
    ];
    expect(blobReqs, ['DELETE'], reason: '지운 사진은 내려받지 않음');
  });

  test('이미 받은 사진의 지우기 신호는 서버에 다시 지우기를 보내지 않음', () async {
    final (p, _) = await sent();
    await p.a.fetch();
    expect(net.server.blobs, isEmpty);
    final mine = await onlyMessage(p.b, p.roomB);
    await p.b.backend.chat.deleteForEveryone(mine.id);
    await settle(p.b);
    final before = net.server.requests.length;
    await p.a.fetch();
    expect(await p.a.backend.chat.messages(p.roomA), isEmpty);
    expect(
      net.server.requests
          .skip(before)
          .where((r) => r.requestUri.startsWith('/v1/blobs/')),
      isEmpty,
    );
  });
}
