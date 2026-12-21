// rooms 표: 친구마다 방 하나. 방 시간(ttl)·판(ep)·시간 바꾸기 요청(pending, PROTOCOL 10장).
// `pending_from_me`: 0 = 받은 요청, 1 = 내 요청, 2 = 숨은 내 요청(취소했지만 원래 만료까지 남김, S8).
//
// 요청 줄도 메시지처럼 ttl 뒤 사라진다: pending_expires_at 이 지나면 읽을 때 없는 것으로 보고
// (SQL·Dart 양쪽), sweep 이 열을 비운다.

import 'package:sqflite/sqflite.dart';

import '../field_cipher.dart';
import '../storage.dart';
import 'message_repo.dart';

/// 시간 바꾸기 요청(10장).
class PendingRequest {
  const PendingRequest({
    required this.req,
    required this.to,
    required this.fromMe,
    required this.expiresAt,
    this.hidden = false,
  });

  final String req;
  final int to;
  final bool fromMe;
  final int expiresAt;

  /// 숨은 내 요청(내가 취소했지만 원래 만료까지 남겨 둔 것, S8). DB 에는 `pending_from_me = 2`.
  /// 화면·새 요청 막기에 쓰지 않고, 취소가 닿기 전에 상대가 보낸 수락을 받아들이는 데만 쓴다.
  final bool hidden;
}

/// 방.
class Room {
  const Room({
    required this.id,
    required this.contactId,
    required this.ttl,
    required this.ep,
    required this.pending,
    this.hiddenPending,
    this.peerGone = false,
    this.created = 0,
  });

  final String id;
  final String contactId;
  final int ttl;
  final int ep;

  /// 지금 살아 있는 보이는 요청(만료된 것·숨은 것은 null).
  final PendingRequest? pending;

  /// 살아 있는 숨은 내 요청(S8, [PendingRequest.hidden]). [pending] 과 함께 있지 않다(칸이 하나).
  final PendingRequest? hiddenPending;

  /// 상대 기기가 서버에서 사라짐(보내기가 404 `unknown_recipient`, S6a). 더 보낼 수 없음.
  final bool peerGone;

  /// 방을 만든 때(내 시계 ms, 사라진 대화의 목록 순서).
  final int created;
}

/// 방 시간으로 쓸 수 있는 값(초, PROTOCOL 14장).
const List<int> allowedTtls = [3600, 86400, 604800];

class RoomRepo {
  RoomRepo(this._s);

  final Storage _s;

  Future<String> insert(
    String contactId,
    int ttl, {
    DatabaseExecutor? ex,
  }) async {
    if (!allowedTtls.contains(ttl)) throw const StorageException('bad_ttl');
    final id = newRowId();
    await (ex ?? _s.db).insert('rooms', {
      'id': id,
      'contact_id': contactId,
      'ttl': ttl,
      'ep': 0,
      'created': _s.nowMs(),
    });
    return id;
  }

  Room _row(Map<String, Object?> r, int now) {
    final pExp = r['pending_expires_at'] as int?;
    final alive = r['pending_req'] != null && pExp != null && pExp > now;
    final fromMe = r['pending_from_me'] as int?;
    final p = alive
        ? PendingRequest(
            req: r['pending_req'] as String,
            to: r['pending_to'] as int,
            fromMe: fromMe == 1 || fromMe == 2,
            expiresAt: pExp,
            hidden: fromMe == 2,
          )
        : null;
    return Room(
      id: r['id'] as String,
      contactId: r['contact_id'] as String,
      ttl: r['ttl'] as int,
      ep: r['ep'] as int,
      pending: p != null && !p.hidden ? p : null,
      hiddenPending: p != null && p.hidden ? p : null,
      peerGone: r['peer_gone'] == 1,
      created: r['created'] as int,
    );
  }

  Future<Room?> get(String id, {DatabaseExecutor? ex}) async {
    final rows = await (ex ?? _s.db).query(
      'rooms',
      where: 'id = ?',
      whereArgs: [id],
    );
    return rows.isEmpty ? null : _row(rows.first, _s.nowMs());
  }

  Future<Room?> byContact(String contactId, {DatabaseExecutor? ex}) async {
    final rows = await (ex ?? _s.db).query(
      'rooms',
      where: 'contact_id = ?',
      whereArgs: [contactId],
    );
    return rows.isEmpty ? null : _row(rows.first, _s.nowMs());
  }

  Future<List<Room>> list() async {
    final now = _s.nowMs();
    final rows = await _s.db.query('rooms', orderBy: 'created');
    return [for (final r in rows) _row(r, now)];
  }

  /// 방 시간을 바꾼다(수락 보내기·받기, 10장). 요청도 함께 지운다.
  Future<void> setTtl(
    String id, {
    required int ttl,
    required int ep,
    DatabaseExecutor? ex,
  }) async {
    if (!allowedTtls.contains(ttl) || ep < 0) {
      throw const StorageException('bad_ttl');
    }
    await (ex ?? _s.db).update(
      'rooms',
      {'ttl': ttl, 'ep': ep, ..._noPending},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// 요청을 둔다. 이미 만료된 요청('already_expired')·만료가 너무 먼 요청('expiry_too_far')은
  /// 넣지 않는다.
  Future<void> setPending(
    String id,
    PendingRequest p, {
    DatabaseExecutor? ex,
  }) async {
    _s.checkExpiresAt(p.expiresAt);
    if (!allowedTtls.contains(p.to)) throw const StorageException('bad_ttl');
    if (p.hidden && !p.fromMe) throw const StorageException('bad_pending');
    await (ex ?? _s.db).update(
      'rooms',
      {
        'pending_req': p.req,
        'pending_to': p.to,
        'pending_from_me': p.hidden ? 2 : (p.fromMe ? 1 : 0),
        'pending_expires_at': p.expiresAt,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// 내 요청(보이는 것·숨은 것, 요청 ID [req])이 아직 살아 있으면 만료를 [expiresAt] 으로 **늘린다**(줄이지 않음).
  /// 요청 봉투가 서버에 늦게 올라갔을 때 받는 쪽 요청 줄과 만료를 맞추려고 보내기 담당이 부른다(S8 넓은 검정 1번).
  /// 바꿨으면 true.
  Future<bool> extendMyPending(
    String id,
    String req,
    int expiresAt, {
    DatabaseExecutor? ex,
  }) async {
    final n = await (ex ?? _s.db).update(
      'rooms',
      {'pending_expires_at': expiresAt},
      where:
          'id = ? AND pending_req = ? AND pending_from_me IN (1, 2) '
          'AND pending_expires_at > ? AND pending_expires_at < ?',
      whereArgs: [id, req, _s.nowMs(), expiresAt],
    );
    return n > 0;
  }

  Future<void> clearPending(String id, {DatabaseExecutor? ex}) async {
    await (ex ?? _s.db).update(
      'rooms',
      _noPending,
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// 상대가 서버에서 사라졌는지 표시를 켜고 끈다(보내기 404 → 켬, 그 상대의 새 hello·그 상대 세션에서 온 봉투 → 끔).
  Future<void> setPeerGone(String id, bool gone, {DatabaseExecutor? ex}) async {
    await (ex ?? _s.db).update(
      'rooms',
      {'peer_gone': gone ? 1 : 0},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// "더 보낼 수 없음"을 푼다(상대가 보낸 봉투를 받음 — 상대가 살아 돌아왔다는 표시). 실제로 풀었으면 true.
  Future<bool> clearPeerGone(String id, {DatabaseExecutor? ex}) async {
    final n = await (ex ?? _s.db).update(
      'rooms',
      {'peer_gone': 0},
      where: 'id = ? AND peer_gone = 1',
      whereArgs: [id],
    );
    return n > 0;
  }

  static const Map<String, Object?> _noPending = {
    'pending_req': null,
    'pending_to': null,
    'pending_from_me': null,
    'pending_expires_at': null,
  };

  /// 방을 지운다. 메시지·outbox 는 함께 지워지고(CASCADE), 사진 파일은 같은 트랜잭션에서
  /// file_trash 로 옮긴 뒤 커밋 뒤에 지운다.
  Future<void> delete(String id) async {
    await _s.db.transaction((txn) async {
      await moveMessagePhotosToTrash(txn, 'room_id = ?', [id]);
      await txn.delete('rooms', where: 'id = ?', whereArgs: [id]);
    });
    await _s.fileTrash.retry();
  }
}
