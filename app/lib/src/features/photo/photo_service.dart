// 사진 보내기·받기·열기(S7, PROTOCOL 8·11·13장).
//
// 화면은 [PhotoService] 인터페이스만 본다(위젯 시험은 가짜). 실제 구현 [StoragePhotoService] 는 저장소·암호·서버를 엮는다.
//
// 보내기(11장 보내기 5): 방·상대 확인 → 새 사진 열쇠 32 → blob 봉하기 → `POST /v1/blobs`(배달 토큰, ttl = 그때의 방
//   시간) → **성공한 뒤에만** 같은 blob 바이트를 새 이름의 사진 파일로 쓰기 → payload 암호화·메시지 행(sending)·outbox 를
//   한 트랜잭션(`encryptAndSave`) → 커밋 뒤 보내기. 트랜잭션이 실패하면 사진 파일을 지운다. 올리기 실패는 아무것도
//   남기지 않는다(서버에 올라간 blob 은 서버 만료로 사라지고 받는 사람만 읽을 수 있는 암호문).
// 받기(11장 받기 5): 받기 쪽(EnvelopeReceiver)이 메시지 행을 먼저 저장한다(파일 이름만 정해 두고 파일은 아직 없음).
//   가져오기가 끝나면 [StoragePhotoService.requestDownloads] 로 내려받기를 **부탁만** 한다(기다리지 않음 — 느린 사진이
//   새 글 받기를 막지 않게). 내려받기는 자기 차례에 열쇠를 따로 불러 쓰고 지우며, 파일이 없는 받은 사진마다 blob 을
//   받아 크기·해시·복호화·JPEG 머리(가로·세로가 메타와 같음)를 확인하고 **받은 blob 바이트 그대로** 파일로 쓴 뒤 서버에서
//   지운다. 404·검증 실패·기대보다 큰 바이트 응답은 `unavailable`(다시 받지 않음). 그 밖의 실패(연결·429·5xx·리디렉트·
//   종속 포털의 HTML 같은 엉뚱한 응답)는 다음 가져오기 때 다시.
// 열기: 파일을 메모리에서 복호화해 JPEG 바이트를 돌려준다(디스크에 평문을 쓰지 않음). 머리가 메타와 다르면 null.
// 사진·열쇠·ID 는 로그에 찍지 않는다. 쓰고 난 열쇠·평문 바이트는 0으로 덮는다(최선 노력).

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../../app_state.dart';
import '../../crypto/b64u.dart';
import '../../crypto/bytes.dart';
import '../../crypto/crypto_failure.dart';
import '../../crypto/payload.dart';
import '../../crypto/primitives.dart';
import '../../data/envelope_store.dart';
import '../../data/repos/contact_repo.dart';
import '../../data/repos/message_repo.dart';
import '../../data/storage.dart';
import '../../net/api_client.dart';
import '../../net/envelope_receiver.dart' show RoomChange;
import '../room/chat_service.dart' show SendResult, MessageStatus;
import 'jpeg_header.dart';
import 'photo_blob.dart';
import 'photo_meta.dart';
import 'photo_prepare.dart';

/// 받은 사진을 받을 수 없음(서버에서 이미 사라짐·검증 실패) — 만료까지 회색 상자(S7, 제안).
const String photoUnavailableStatus = 'unavailable';

/// 메시지 종류 이름.
const String photoKind = 'photo';

/// 화면이 쓰는 사진 API.
abstract interface class PhotoService {
  /// 준비한 사진을 [roomId] 방으로 보낸다(올리기가 끝날 때까지 기다림).
  /// [SendResult.queued] 면 방에 내 말풍선이 생겼고 보내는 중.
  Future<SendResult> sendPhoto(String roomId, PreparedPhoto photo);

  /// 메시지 [messageId] 의 사진을 메모리에서 풀어 JPEG 바이트로. 없거나(받기 전·만료·받을 수 없음) 풀지 못하면 null.
  /// 다 쓰면 부르는 쪽이 0으로 덮는다.
  Future<Uint8List?> open(String messageId);
}

/// 내려받기 한 차례에 쓸 서명 정보와, 다 쓴 뒤 열쇠를 지우는 함수.
typedef DownloadAuth = (DeviceAuth auth, void Function() destroy);

/// 실제 구현.
class StoragePhotoService implements PhotoService {
  StoragePhotoService({
    required Storage storage,
    required EnvelopeStore store,
    required ProfileStore profile,
    required ApiClient api,
    required Future<void> Function() flush,
    required void Function(RoomChange) onChange,
    required Future<DownloadAuth> Function() loadAuth,
  }) : _s = storage,
       _store = store,
       _profile = profile,
       _api = api,
       _flush = flush,
       _onChange = onChange,
       _loadAuth = loadAuth;

  final Storage _s;
  final EnvelopeStore _store;
  final ProfileStore _profile;
  final ApiClient _api;
  final Future<void> Function() _flush;
  final void Function(RoomChange) _onChange;
  final Future<DownloadAuth> Function() _loadAuth;
  bool _closed = false;

  // 받아서 저장했지만 서버에서 지우지 못한 blob ID(다음 차례에 다시, 앱이 꺼지면 서버 만료에 맡김).
  final Set<String> _undeleted = {};

  // 내려받기는 한 번에 하나. 도는 동안 온 요청은 끝난 뒤 한 번 더.
  Future<void>? _downloading;
  bool _again = false;

  // ------------------------------------------------------------ 보내기

  @override
  Future<SendResult> sendPhoto(String roomId, PreparedPhoto photo) async {
    final room = await _s.rooms.get(roomId);
    if (room == null) return SendResult.unavailable;
    if (room.peerGone) return SendResult.recipientGone;
    final contact = await _s.contacts.get(room.contactId);
    final token = contact?.deliveryToken;
    if (contact == null || token == null || token.length != 32) {
      if (token != null) wipe(token);
      return SendResult.unavailable;
    }
    final key = randomBytes(32);
    File? file;
    try {
      final SealedPhoto sealed;
      try {
        sealed = await sealPhoto(key, photo.jpeg);
      } on CryptoFailure {
        return SendResult.unavailable;
      }
      // 1. 올리기(성공해야 무엇이든 저장한다).
      final UploadedBlob up;
      try {
        up = await _api.uploadBlob(
          token: token,
          to: b64uEncode(contact.deviceId),
          ttl: room.ttl,
          blob: sealed.blob,
        );
      } on ApiException catch (e) {
        return e.kind == ApiErrorKind.unknownRecipient
            ? SendResult.recipientGone
            : SendResult.unavailable;
      } on ArgumentError {
        return SendResult.unavailable;
      }
      final meta = PhotoMeta(
        blob: up.id,
        sha256: b64uEncode(sealed.sha256),
        size: sealed.blob.length,
        width: photo.width,
        height: photo.height,
      );
      // 2. 내 기기에도 같은 blob 바이트로(내 말풍선).
      final name = _s.newMediaName();
      file = _s.mediaFile(name);
      if (file == null) return SendResult.unavailable;
      try {
        await file.writeAsBytes(sealed.blob, flush: true);
      } on FileSystemException {
        await _deleteQuietly(file);
        return SendResult.unavailable;
      }
      // 3. payload·메시지·outbox 한 트랜잭션.
      final now = _s.nowMs();
      final payload = meta.payload(
        id: b64uEncode(randomBytes(16)),
        at: now,
        ttl: room.ttl,
        ep: room.ep,
        key: key,
      );
      final expiresAt = now + room.ttl * 1000;
      final ok = await _encryptAndSave(
        contact,
        payload,
        SendRequest(
          roomId: roomId,
          msgId: payload.id,
          ttl: room.ttl,
          expiresAt: expiresAt,
          message: MessageDraft(
            roomId: roomId,
            msgId: payload.id,
            fromMe: true,
            kind: photoKind,
            expiresAt: expiresAt,
            status: MessageStatus.sending,
            body: meta.encode(),
            photoKey: key,
            photoName: name,
            ttl: room.ttl,
            sortAt: now,
          ),
        ),
      );
      if (!ok) {
        await _deleteQuietly(file);
        return SendResult.unavailable;
      }
      file = null; // 이제 메시지 행이 파일을 가리킨다(만료·지우기가 지움).
      _onChange(RoomChange(roomId: roomId));
      unawaited(_flush().catchError((Object _) {}));
      return SendResult.queued;
    } finally {
      wipe(key);
      wipe(token);
    }
  }

  // 세션을 골라 암호화·저장(한 트랜잭션). 성공하면 true.
  Future<bool> _encryptAndSave(
    Contact contact,
    Payload payload,
    SendRequest request,
  ) async {
    try {
      payload.encode();
    } on CryptoFailure {
      return false;
    }
    final keys = await _profile.loadKeys();
    if (keys == null) return false;
    try {
      await _store.encryptAndSave(
        contact: contact,
        me: keys,
        payload: payload,
        request: request,
      );
      return true;
    } catch (_) {
      return false;
    } finally {
      keys.destroy();
    }
  }

  // ------------------------------------------------------------ 열기

  @override
  Future<Uint8List?> open(String messageId) async {
    final Message? m;
    try {
      m = await _s.messages.get(messageId);
    } catch (_) {
      return null;
    }
    if (m == null) return null;
    final key = m.photoKey;
    try {
      final name = m.photoName;
      if (m.kind != photoKind ||
          key == null ||
          name == null ||
          m.status == photoUnavailableStatus) {
        return null;
      }
      final f = _s.mediaFile(name);
      if (f == null) return null;
      final Uint8List box;
      try {
        box = await f.readAsBytes();
      } on FileSystemException {
        return null;
      }
      final Uint8List plain;
      try {
        plain = await openPhotoFile(box, key);
      } on CryptoFailure {
        return null;
      }
      // 받을 때 확인했지만, 화면이 풀기 전에 한 번 더(메타와 다른 그림은 풀지 않음).
      final meta = PhotoMeta.decode(m.body);
      if (meta == null || !isJpegOfSize(plain, meta.width, meta.height)) {
        wipe(plain);
        return null;
      }
      return plain;
    } finally {
      if (key != null) wipe(key);
      final b = m.body;
      if (b != null) wipe(b);
    }
  }

  // ------------------------------------------------------------ 받기

  /// 받은 사진 중 파일이 아직 없는 것을 내려받도록 부탁한다(가져오기가 끝난 뒤 부름, **기다리지 않음**).
  /// 도는 중이면 끝난 뒤 한 번 더. 실패는 조용히(다음 가져오기 때 다시).
  void requestDownloads() {
    if (_closed) return;
    if (_downloading != null) {
      _again = true;
      return;
    }
    _downloading = _downloadLoop().whenComplete(() => _downloading = null);
  }

  /// 받기 전에 상대가 지운 사진의 서버 blob 들을 지우도록 부탁한다(S7 넓은 검정 9번, 기다리지 않음).
  /// 내려받기 차례의 "지난번에 지우지 못한 blob" 목록에 넣어, 같은 차례에서 서명 열쇠로 지운다. 앱이 그 전에 꺼지면
  /// 서버 만료(올린 때 + ttl)로 사라진다(받는 사람만 받을 수 있는 암호문).
  void dropBlobs(List<String> blobIds) {
    if (_closed || blobIds.isEmpty) return;
    _undeleted.addAll(blobIds);
    requestDownloads();
  }

  /// 지금 도는 내려받기가 끝날 때까지(시험·닫기용). 돌고 있지 않으면 바로.
  Future<void> downloadsIdle() => _downloading ?? Future<void>.value();

  /// 더 내려받지 않고, 도는 것이 끝나기를 기다린다.
  Future<void> close() async {
    _closed = true;
    await downloadsIdle();
  }

  Future<void> _downloadLoop() async {
    do {
      _again = false;
      try {
        await _downloadOnce();
      } catch (_) {
        // 열쇠를 못 불러옴·저장소 오류 등. 다음 가져오기 때 다시.
      }
    } while (_again && !_closed);
  }

  Future<void> _downloadOnce() async {
    final (auth, destroy) = await _loadAuth();
    try {
      await _downloadWith(auth);
    } finally {
      destroy();
    }
  }

  Future<void> _downloadWith(DeviceAuth auth) async {
    // 지난번에 지우지 못한 서버 blob 부터. 지우기 실패는 받기를 막지 않는다(연결이 안 될 때만 이번 차례를 멈춤).
    for (final id in List.of(_undeleted)) {
      try {
        await _api.deleteBlob(auth, id);
        _undeleted.remove(id);
      } on ApiException catch (e) {
        if (e.kind == ApiErrorKind.network) return;
      } catch (_) {
        return;
      }
    }
    final rows = await _s.db.query(
      'messages',
      columns: ['id'],
      where:
          "kind = ? AND from_me = 0 AND status = 'received' AND expires_at > ?",
      whereArgs: [photoKind, _s.nowMs()],
      orderBy: 'sort_at, seq',
    );
    for (final r in rows) {
      if (_closed) return;
      final goOn = await _downloadOne(auth, r['id'] as String);
      if (!goOn) return;
    }
  }

  // 사진 하나. 계속해도 되면 true(연결 실패 등이면 false — 이번 차례는 멈춤).
  Future<bool> _downloadOne(DeviceAuth auth, String id) async {
    final m = await _s.messages.get(id);
    if (m == null) return true;
    final key = m.photoKey;
    final body = m.body;
    try {
      final meta = PhotoMeta.decode(body);
      final name = m.photoName;
      final file = name == null ? null : _s.mediaFile(name);
      if (meta == null || key == null || key.length != 32 || file == null) {
        await _markUnavailable(m);
        return true;
      }
      if (await file.exists()) return true; // 이미 받음.
      final Uint8List blob;
      try {
        blob = await _api.getBlob(auth, meta.blob, maxBytes: meta.size);
      } on ApiException catch (e) {
        if (e.kind == ApiErrorKind.notFound) {
          await _markUnavailable(m);
          return true;
        }
        // 서버의 바이트 응답이 기대 크기보다 큼 = 다른 바이트. 다시 받아도 같다.
        if (e.kind == ApiErrorKind.tooLarge) {
          await _markUnavailable(m);
          await _deleteBlob(auth, meta.blob);
          return true;
        }
        // 그 밖(연결 실패·429·5xx·리디렉트·종속 포털·프록시의 엉뚱한 응답)은 일시 실패: 다음 가져오기 때 다시.
        return false;
      }
      try {
        final plain = await openReceivedPhoto(
          blob: blob,
          size: meta.size,
          sha256Expected: b64uDecode(meta.sha256, length: 32),
          key: key,
        );
        // 정말 메타 크기(최대 4,000)의 JPEG 인지(다른 형식·큰 그림을 숨겨 보내 화면이 풀다 꺼지지 않게).
        final ok = isJpegOfSize(plain, meta.width, meta.height);
        wipe(plain);
        if (!ok) throw const CryptoFailure('photo_format');
      } on CryptoFailure {
        await _markUnavailable(m);
        await _deleteBlob(auth, meta.blob);
        return true;
      }
      // 같은 폴더의 임시 이름에 다 쓴 뒤 이름을 바꾼다(반쯤 쓴 파일을 화면이 열지 않게). 임시 파일이 남으면(앱이
      // 꺼짐) 어느 행도 가리키지 않으므로 다음 시작 때 지워진다.
      final tmp = _s.mediaFile(_s.newMediaName());
      if (tmp == null) return true;
      try {
        await tmp.writeAsBytes(blob, flush: true);
        await tmp.rename(file.path);
      } on FileSystemException {
        await _deleteQuietly(tmp);
        return true; // 다음 가져오기 때 다시.
      }
      // 쓰는 사이에 행이 지워졌으면(만료·상대의 delete) 파일도 지운다. 지우기 쪽이 먼저 파일을 지웠거나, 여기서
      // 행이 없음을 보거나 둘 중 하나가 반드시 일어난다.
      final alive = await _s.db.query(
        'messages',
        columns: ['id'],
        where: 'id = ? AND expires_at > ?',
        whereArgs: [id, _s.nowMs()],
      );
      if (alive.isEmpty) {
        await _deleteQuietly(file);
      }
      await _deleteBlob(auth, meta.blob);
      _onChange(RoomChange(roomId: m.roomId));
      return true;
    } finally {
      if (key != null) wipe(key);
      if (body != null) wipe(body);
    }
  }

  Future<void> _markUnavailable(Message m) async {
    await _s.messages.setStatus(m.id, photoUnavailableStatus);
    _onChange(RoomChange(roomId: m.roomId));
  }

  Future<void> _deleteBlob(DeviceAuth auth, String id) async {
    try {
      await _api.deleteBlob(auth, id);
    } catch (_) {
      _undeleted.add(id);
    }
  }

  static Future<void> _deleteQuietly(File? f) async {
    if (f == null) return;
    try {
      if (await f.exists()) await f.delete();
    } on FileSystemException {
      // 다음 시작 때 고아 파일 정리가 지운다.
    }
  }
}
