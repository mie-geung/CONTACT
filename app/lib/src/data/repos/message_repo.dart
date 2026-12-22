// messages 표: 방의 말풍선·사진·표시 줄. 내용(body)과 사진 열쇠(photo_key)는 그 행의 만료 칸
// 열쇠로 암호화한다(PROTOCOL 13장).
//
// - 모든 목록 조회는 `expires_at > now` 를 SQL 과 Dart 양쪽에서 건다(이중 안전).
//   경계: `expires_at == now` 면 숨김(PROTOCOL 9장 `<=` 거름).
// - 이미 만료된 행은 저장하지 않는다(만료 칸 열쇠가 지워진 칸에 새 열쇠를 만들지 않게).
// - 보낸 메시지의 만료가 서버 응답으로 줄어도 다시 암호화하지 않고 exp_bucket 은 그대로 둔다
//   (만료는 줄기만 하므로 열쇠가 행보다 먼저 지워지지 않는다).
// - 2판(S6a): `ttl`(그 메시지의 사라지는 시간, 링·흐림)은 새 행에 꼭 넣는다. `sort_at`(내 시계 ms)은 화면
//   순서·시각에 쓴다: 보낸 것 = 보낸 때, 받은 것 = min(server_ts − offset, 처리한 때). 보낸 기기 시계(`at`)는
//   쓰지 않는다(보낸 쪽이 시계를 바꾸면 순서가 엉터리가 되므로). 방 안 정렬은 `sort_at, created, seq, id` —
//   `seq` 는 넣은 순서 번호(같은 ms 에 들어온 둘의 순서를 지킴, outbox 와 같은 방식으로 INSERT 안에서 정함).
// - 상태(`status`, S6a): 보낸 것 sending → sent | failed | gone, 받은 것 received.
// - `send_started`(S6a 넓은 검정 4번): 내가 보낸 것을 마지막으로 보내기 시작한 때(내 시계 ms). 처음 넣을 때와
//   다시 보내기를 누를 때마다 지금으로. 화면의 "30초 넘게 보내는 중이면 실패 한 줄"은 이것으로 잰다(created 로
//   재면 오래된 글을 다시 보내는 즉시 실패 한 줄이 다시 보인다). 받은 것은 NULL.

import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import '../../crypto/crypto_failure.dart';
import '../expiry_keys.dart';
import '../field_cipher.dart';
import '../secret_store.dart';
import '../storage.dart';

/// 새 메시지 행.
class MessageDraft {
  const MessageDraft({
    required this.roomId,
    required this.msgId,
    required this.fromMe,
    required this.kind,
    required this.expiresAt,
    required this.status,
    required this.ttl,
    this.body,
    this.photoKey,
    this.photoName,
    this.serverTs,
    this.sortAt,
  });

  final String roomId;

  /// payload 의 메시지 ID(b64u16). 같은 방·같은 보낸 쪽에서 겹치면 저장이 실패한다(중복 막기).
  final String msgId;
  final bool fromMe;

  /// 종류(text, photo, connected, screenshot, timer 등 — 뜻은 S6 이 정함).
  final String kind;
  final int expiresAt;

  /// 상태(sending, sent, failed, received 등 — 뜻은 S6 이 정함).
  final String status;

  /// 내용 바이트(만료 칸 열쇠로 암호화해 저장).
  final List<int>? body;

  /// 사진 열쇠(만료 칸 열쇠로 암호화해 저장).
  final List<int>? photoKey;

  /// 사진 파일 이름(`Storage.newMediaName`).
  final String? photoName;
  final int? serverTs;

  /// 이 메시지의 사라지는 시간(초, 3600·86400·604800 중 하나 — 아니면 저장 거부).
  final int ttl;

  /// 화면 순서·시각(내 시계 ms). 없으면 넣는 때(created).
  final int? sortAt;
}

/// 읽은 메시지 행(내용을 푼 것).
class Message {
  const Message({
    required this.id,
    required this.roomId,
    required this.msgId,
    required this.fromMe,
    required this.kind,
    required this.body,
    required this.photoKey,
    required this.photoName,
    required this.serverTs,
    required this.expiresAt,
    required this.expBucket,
    required this.status,
    required this.created,
    required this.ttl,
    required this.sortAt,
    this.sendStarted,
  });

  final String id;
  final String roomId;
  final String msgId;
  final bool fromMe;
  final String kind;
  final Uint8List? body;
  final Uint8List? photoKey;
  final String? photoName;
  final int? serverTs;
  final int expiresAt;
  final int expBucket;
  final String status;
  final int created;

  /// 사라지는 시간(초). 1판에서 옮긴 행 중 방이 없던 것은 null 일 수 있다.
  final int? ttl;

  /// 화면 순서·시각(내 시계 ms).
  final int sortAt;

  /// 내가 보낸 것을 마지막으로 보내기 시작한 때(내 시계 ms). 받은 것은 null.
  final int? sendStarted;

  @override
  String toString() => 'Message($id, $kind, …)';
}

/// 만료 칸 열쇠가 있어야 읽을 수 있는 메시지 행(암호화한 열이 하나라도 있는 행)을 고르는 SQL 조건.
/// body·photo_key 가 둘 다 NULL 인 행(예: "연결됐어요"·스크린샷 같은 내용 없는 표시 줄)은
/// 칸 열쇠를 만들지도 쓰지도 않으므로, 열쇠가 없다는 까닭으로 지우면 안 된다(S3 최종 검정 F1).
const messageNeedsKeySql = '(body IS NOT NULL OR photo_key IS NOT NULL)';

/// [where] 에 맞는 메시지의 사진 파일 이름을 file_trash 로 옮긴다(행 삭제와 같은 트랜잭션에서).
Future<void> moveMessagePhotosToTrash(
  DatabaseExecutor txn,
  String where,
  List<Object?> args,
) async {
  await txn.rawInsert(
    'INSERT OR IGNORE INTO file_trash(path) '
    'SELECT photo_path FROM messages WHERE photo_path IS NOT NULL AND ($where)',
    args,
  );
}

/// 메시지 ttl 로 쓸 수 있는 값(초, PROTOCOL 14장).
const List<int> allowedMessageTtls = [3600, 86400, 604800];

class MessageRepo {
  MessageRepo(this._s);

  final Storage _s;

  /// 메시지를 넣고 행 ID 를 돌려준다. 이미 만료된 것은 [StorageException]('already_expired'),
  /// 만료가 너무 먼 것은 ('expiry_too_far'), 사진 이름이 [Storage.newMediaName] 모양이 아니면
  /// ('bad_photo_name') — 그런 이름은 만료 때 파일을 지울 수 없어 흔적이 남기 때문이다.
  Future<String> insert(MessageDraft d, {DatabaseExecutor? ex}) async {
    _s.checkExpiresAt(d.expiresAt);
    final photo = d.photoName;
    if (photo != null && !Storage.isMediaName(photo)) {
      throw const StorageException('bad_photo_name');
    }
    if (!allowedMessageTtls.contains(d.ttl)) {
      throw const StorageException('bad_ttl');
    }
    final id = newRowId();
    final bucket = expiryBucketOf(d.expiresAt);
    final now = _s.nowMs();
    final sealedBody = d.body == null
        ? null
        : await _s.sealExpiring(
            bucket,
            'messages',
            'body',
            id,
            d.body!,
            ex: ex,
          );
    final sealedKey = d.photoKey == null
        ? null
        : await _s.sealExpiring(
            bucket,
            'messages',
            'photo_key',
            id,
            d.photoKey!,
            ex: ex,
          );
    // seq(넣은 순서)는 같은 문장 안에서 정한다(읽고 따로 쓰지 않음).
    await (ex ?? _s.db).rawInsert(
      'INSERT INTO messages(id, room_id, msg_id, from_me, kind, body, photo_key, '
      'photo_path, server_ts, expires_at, exp_bucket, status, created, ttl, '
      'sort_at, send_started, seq) '
      'VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, '
      '(SELECT COALESCE(MAX(seq), 0) + 1 FROM messages))',
      [
        id,
        d.roomId,
        d.msgId,
        d.fromMe ? 1 : 0,
        d.kind,
        sealedBody,
        sealedKey,
        d.photoName,
        d.serverTs,
        d.expiresAt,
        bucket,
        d.status,
        now,
        d.ttl,
        d.sortAt ?? now,
        if (d.fromMe) now else null,
      ],
    );
    return id;
  }

  // 행을 푼다. 열쇠가 없거나(곧 지워질 행) 읽기 오류·암호문 오류면 null(보여 주지 않음).
  Future<Message?> _row(Map<String, Object?> r) async {
    final id = r['id'] as String;
    final bucket = r['exp_bucket'] as int;
    Uint8List? body;
    Uint8List? photoKey;
    try {
      final b = r['body'] as Uint8List?;
      if (b != null) {
        body = await _s.openExpiring(bucket, 'messages', 'body', id, b);
        if (body == null) return null;
      }
      final k = r['photo_key'] as Uint8List?;
      if (k != null) {
        photoKey = await _s.openExpiring(
          bucket,
          'messages',
          'photo_key',
          id,
          k,
        );
        if (photoKey == null) return null;
      }
    } on SecretStoreException {
      return null;
    } on CryptoFailure {
      return null;
    }
    return Message(
      id: id,
      roomId: r['room_id'] as String,
      msgId: r['msg_id'] as String,
      fromMe: r['from_me'] == 1,
      kind: r['kind'] as String,
      body: body,
      photoKey: photoKey,
      photoName: r['photo_path'] as String?,
      serverTs: r['server_ts'] as int?,
      expiresAt: r['expires_at'] as int,
      expBucket: bucket,
      status: r['status'] as String,
      created: r['created'] as int,
      ttl: r['ttl'] as int?,
      sortAt: r['sort_at'] as int,
      sendStarted: r['send_started'] as int?,
    );
  }

  /// 방의 살아 있는 메시지(화면 순서: `sort_at, created, seq, id`). `expires_at > now` 를 SQL·Dart 양쪽에서 건다.
  Future<List<Message>> listByRoom(String roomId) async {
    final now = _s.nowMs();
    final rows = await _s.db.query(
      'messages',
      where: 'room_id = ? AND expires_at > ?',
      whereArgs: [roomId, now],
      orderBy: 'sort_at, created, seq, id',
    );
    final out = <Message>[];
    for (final r in rows) {
      final m = await _row(r);
      if (m != null && m.expiresAt > now) out.add(m);
    }
    return out;
  }

  /// 메시지 하나(살아 있을 때만).
  Future<Message?> get(String id) async {
    final now = _s.nowMs();
    final rows = await _s.db.query(
      'messages',
      where: 'id = ? AND expires_at > ?',
      whereArgs: [id, now],
    );
    if (rows.isEmpty) return null;
    final m = await _row(rows.first);
    return (m != null && m.expiresAt > now) ? m : null;
  }

  /// 방에서 화면 순서로 마지막인 살아 있는 메시지(대화 목록 미리보기). 없으면 null.
  /// 내용을 풀지 못한 행(곧 지워질 행)은 건너뛰고 그 앞의 것을 본다.
  Future<Message?> lastAlive(String roomId) async {
    final now = _s.nowMs();
    final rows = await _s.db.query(
      'messages',
      where: 'room_id = ? AND expires_at > ?',
      whereArgs: [roomId, now],
      orderBy: 'sort_at DESC, created DESC, seq DESC, id DESC',
      limit: 20,
    );
    for (final r in rows) {
      final m = await _row(r);
      if (m != null && m.expiresAt > now) return m;
    }
    return null;
  }

  /// 방에서 가장 먼저 사라질 살아 있는 메시지의 만료 시각과 그 메시지의 ttl(링). 없으면 null.
  Future<({int expiresAt, int? ttl})?> earliestAlive(String roomId) async {
    final now = _s.nowMs();
    final rows = await _s.db.query(
      'messages',
      columns: ['expires_at', 'ttl'],
      where: 'room_id = ? AND expires_at > ?',
      whereArgs: [roomId, now],
      orderBy: 'expires_at, id',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final e = rows.first['expires_at'] as int;
    if (e <= now) return null;
    return (expiresAt: e, ttl: rows.first['ttl'] as int?);
  }

  /// 내가 보낸 메시지([msgId])의 행 하나(상태와 만료만 — 내용은 풀지 않음). 없으면 null.
  Future<({String id, String status, int expiresAt})?> sentByMsgId(
    String roomId,
    String msgId, {
    DatabaseExecutor? ex,
  }) async {
    final rows = await (ex ?? _s.db).query(
      'messages',
      columns: ['id', 'status', 'expires_at'],
      where: 'room_id = ? AND msg_id = ? AND from_me = 1',
      whereArgs: [roomId, msgId],
    );
    if (rows.isEmpty) return null;
    final r = rows.first;
    return (
      id: r['id'] as String,
      status: r['status'] as String,
      expiresAt: r['expires_at'] as int,
    );
  }

  /// 방에서 아직 `sending` 인 내 메시지를 모두 [status] 로(상대가 서버에서 사라짐 → gone). 바꾼 수.
  Future<int> setRoomSendingTo(
    String roomId,
    String status, {
    DatabaseExecutor? ex,
  }) => (ex ?? _s.db).update(
    'messages',
    {'status': status},
    where: "room_id = ? AND from_me = 1 AND status = 'sending'",
    whereArgs: [roomId],
  );

  /// 방에서 가장 먼저 사라질 메시지의 만료 시각(방 링, PROTOCOL 9장). 없으면 null.
  Future<int?> earliestExpiry(String roomId) async {
    final r = await _s.db.rawQuery(
      'SELECT MIN(expires_at) AS e FROM messages '
      'WHERE room_id = ? AND expires_at > ?',
      [roomId, _s.nowMs()],
    );
    return r.first['e'] as int?;
  }

  /// 만료를 [expiresAt] 로 **줄인다**(더 늦은 값이면 그대로). 다시 암호화하지 않고 칸 번호도
  /// 그대로 둔다(PROTOCOL 9·13장).
  Future<void> shortenExpiry(
    String id,
    int expiresAt, {
    DatabaseExecutor? ex,
  }) async {
    await (ex ?? _s.db).rawUpdate(
      'UPDATE messages SET expires_at = MIN(expires_at, ?) WHERE id = ?',
      [expiresAt, id],
    );
  }

  /// 실패한 메시지를 새로 암호화해 다시 보낼 때(`failed` → `sending`). 내 쪽 만료는 늘리지 않는다:
  /// 만료 = min(지금 만료, [resendExpiresAt]). 만료가 실제로 줄면 ttl 도 새 값([ttl])으로 바꾼다(링 비율).
  /// `send_started` 는 지금으로. 상태가 `failed`·`sending` 일 때만 바꾼다(그사이 `sent` 가 됐으면 그대로 두고
  /// false — 부르는 쪽이 트랜잭션을 되돌린다, S6a 넓은 검정 3번). 바꿨으면 true.
  Future<bool> markResending(
    String id, {
    required int resendExpiresAt,
    required int ttl,
    DatabaseExecutor? ex,
  }) async {
    if (!allowedMessageTtls.contains(ttl)) {
      throw const StorageException('bad_ttl');
    }
    final n = await (ex ?? _s.db).rawUpdate(
      "UPDATE messages SET status = 'sending', send_started = ?, "
      'ttl = CASE WHEN ? < expires_at THEN ? ELSE ttl END, '
      'expires_at = MIN(expires_at, ?) '
      "WHERE id = ? AND from_me = 1 AND status IN ('failed', 'sending')",
      [_s.nowMs(), resendExpiresAt, ttl, resendExpiresAt, id],
    );
    return n > 0;
  }

  /// `sending` 인 내 메시지를 같은 바이트로 다시 보내기 시작할 때: `send_started` 만 지금으로.
  Future<void> touchSendStarted(String id, {DatabaseExecutor? ex}) async {
    await (ex ?? _s.db).rawUpdate(
      "UPDATE messages SET send_started = ? WHERE id = ? AND from_me = 1 AND status = 'sending'",
      [_s.nowMs(), id],
    );
  }

  Future<void> setStatus(
    String id,
    String status, {
    DatabaseExecutor? ex,
  }) async {
    await (ex ?? _s.db).update(
      'messages',
      {'status': status},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// 메시지를 지운다(상대의 `delete` 등). 사진 파일은 같은 트랜잭션에서 file_trash 로 옮기고
  /// 커밋 뒤에 지운다. [ex] 를 주면 그 트랜잭션 안에서만 하고 파일 지우기는 부르는 쪽이
  /// 커밋 뒤에 `fileTrash.retry()` 로 한다.
  Future<void> deleteByIds(List<String> ids, {DatabaseExecutor? ex}) async {
    if (ids.isEmpty) return;
    Future<void> work(DatabaseExecutor t) async {
      for (final id in ids) {
        await moveMessagePhotosToTrash(t, 'id = ?', [id]);
        await t.delete('messages', where: 'id = ?', whereArgs: [id]);
      }
    }

    if (ex != null) {
      await work(ex);
      return;
    }
    await _s.db.transaction(work);
    await _s.fileTrash.retry();
  }

  /// 방의 msg_id 로 행 ID 를 찾는다(상대의 `delete`, 중복 확인). [kinds] 를 주면 그 종류만.
  Future<String?> idByMsgId(
    String roomId,
    String msgId, {
    required bool fromMe,
    List<String>? kinds,
    DatabaseExecutor? ex,
  }) async {
    final k = kinds;
    final rows = await (ex ?? _s.db).query(
      'messages',
      columns: ['id'],
      where:
          'room_id = ? AND msg_id = ? AND from_me = ?'
          '${k == null ? '' : ' AND kind IN (${List.filled(k.length, '?').join(', ')})'}',
      whereArgs: [roomId, msgId, fromMe ? 1 : 0, ...?k],
    );
    return rows.isEmpty ? null : rows.first['id'] as String;
  }
}
