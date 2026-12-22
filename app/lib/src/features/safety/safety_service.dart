// 안전·설정 기능의 엔진(S11a): 이름 바꾸기(`profile` 보내기), 차단·차단 해제, 안전 번호, 새 대화 기본 시간.
//
// 화면은 [SafetyService] 인터페이스만 본다(화면 시험은 메모리 가짜). 실제 구현 [StorageSafetyService] 는
// 기기 DB(S3)와 보내기 저장([EnvelopeStore.encryptAndSave], S6a)을 쓴다.
//
// 지키는 것(docs/stages/S11.md, PROTOCOL 7·8·11장)
// - 이름 바꾸기: 내 정보를 먼저 저장하고, 방마다 `profile{name}` 을 outbox 에 넣는다(방 ttl·ep). **차단한 상대와
//   서버에서 사라진 상대(`peer_gone`)에게는 보내지 않는다**(제안). 한 방이 실패해도 다른 방은 계속한다.
// - 차단: 한 트랜잭션에서 `contacts.blocked = 1` + 그 방의 outbox 모두 삭제 + `sending` 메시지를 `failed` 로.
//   상대에게는 아무것도 보내지 않는다(차단을 알리지 않음). 방은 대화 목록에서 숨는다.
// - 차단 해제: `blocked = 0` 만. 차단 중 버린 메시지는 돌아오지 않는다.
// - 이름·토큰·열쇠는 로그에 찍지 않고, 쓰고 나면 0으로 덮는다(최선 노력).

import 'dart:async';

import '../../app_state.dart';
import '../../crypto/b64u.dart';
import '../../crypto/bytes.dart';
import '../../crypto/identity.dart';
import '../../crypto/payload.dart';
import '../../crypto/primitives.dart';
import '../../crypto/safety_number.dart' as sn;
import '../../data/envelope_store.dart';
import '../../data/repos/contact_repo.dart';
import '../../data/repos/identity_repo.dart';
import '../../data/storage.dart';
import '../settings/default_timer_screen.dart';
import 'app_lock.dart';

/// 이름 바꾸기 결과.
enum NameChangeResult {
  /// 저장했고 친구들에게 보낼 준비를 했다.
  saved,

  /// 이름 규칙에 맞지 않거나 지금 이름과 같다(아무것도 하지 않음).
  invalid,

  /// 기기 안 저장 실패(이름은 그대로).
  failed,
}

/// 방 머리 이름을 눌렀을 때 보이는 상대 정보.
class PeerInfo {
  const PeerInfo({
    required this.roomId,
    required this.contactId,
    required this.name,
  });

  final String roomId;
  final String contactId;
  final String name;
}

/// 차단한 사람 한 줄.
class BlockedPerson {
  const BlockedPerson({required this.contactId, required this.name});

  final String contactId;
  final String name;
}

/// 화면이 쓰는 안전·설정 기능.
abstract interface class SafetyService {
  /// 이름·차단 목록이 바뀜(설정 화면 다시 읽기).
  Stream<void> get changes;

  /// 내 이름.
  Future<String> myName();

  /// 이름 바꾸기. [raw] 는 입력 그대로(여기서 정리한다).
  Future<NameChangeResult> changeName(String raw);

  /// 새 대화 기본 시간 저장소(S8 화면이 씀).
  DefaultTimerStore get defaultTimer;

  /// 앱 잠금 켜짐 저장소(S11b).
  AppLockStore get appLock;

  /// 차단한 사람(만든 순서).
  Future<List<BlockedPerson>> blocked();

  /// [roomId] 의 상대를 차단. 성공하면 true.
  Future<bool> block(String roomId);

  /// 차단 해제. 성공하면 true.
  Future<bool> unblock(String contactId);

  /// 방의 상대 정보. 없거나 차단했으면 null.
  Future<PeerInfo?> peer(String roomId);

  /// 방 상대와 나의 안전 번호(5자리 12묶음). 없으면 null.
  Future<List<String>?> safetyNumber(String roomId);
}

/// 실제 구현.
class StorageSafetyService implements SafetyService {
  StorageSafetyService({
    required Storage storage,
    required EnvelopeStore store,
    required ProfileStore profile,
    required Future<void> Function() flush,
    required void Function(String roomId) onRoomChanged,
  }) : _s = storage,
       _store = store,
       _profile = profile,
       _flush = flush,
       _onRoomChanged = onRoomChanged,
       defaultTimer = SettingsDefaultTimerStore(storage),
       appLock = SettingsAppLockStore(storage);

  final Storage _s;
  final EnvelopeStore _store;
  final ProfileStore _profile;
  final Future<void> Function() _flush;
  final void Function(String roomId) _onRoomChanged;

  @override
  final DefaultTimerStore defaultTimer;

  @override
  final AppLockStore appLock;

  final StreamController<void> _changes = StreamController<void>.broadcast();

  void _emit() {
    if (!_changes.isClosed) _changes.add(null);
  }

  @override
  Stream<void> get changes => _changes.stream;

  static void _wipeToken(Contact c) {
    final t = c.deliveryToken;
    if (t != null) wipe(t);
  }

  @override
  Future<String> myName() async {
    final me = await _profile.load();
    final t = me?.deliveryToken;
    if (t != null) wipe(t);
    return me?.name ?? '';
  }

  // 이름 바꾸기는 한 번에 하나(두 번 눌러 두 번 보내지 않게).
  Future<NameChangeResult>? _changing;

  @override
  Future<NameChangeResult> changeName(String raw) {
    final running = _changing;
    if (running != null) return running;
    final f = _changeName(raw);
    _changing = f;
    return f.whenComplete(() => _changing = null);
  }

  Future<NameChangeResult> _changeName(String raw) async {
    final name = canonicalizeName(raw);
    if (!isValidName(name)) return NameChangeResult.invalid;
    try {
      final me = await _profile.load();
      final token = me?.deliveryToken;
      if (me == null || token == null) return NameChangeResult.failed;
      try {
        if (me.name == name) return NameChangeResult.invalid;
        // ① 내 정보(같은 배달 토큰·등록 상태 그대로). 새로 만드는 카드·hello 부터 새 이름.
        await _profile.save(
          MyProfile(
            name: name,
            deliveryToken: token,
            registered: me.registered,
          ),
        );
      } finally {
        wipe(token);
      }
    } catch (_) {
      return NameChangeResult.failed;
    }
    _emit();
    // ② 방마다 profile. 실패한 방은 건너뛴다(그 친구는 옛 이름 — 한계, S11.md).
    var queued = false;
    try {
      for (final r in await _s.rooms.list()) {
        if (r.peerGone) continue;
        try {
          final c = await _s.contacts.get(r.contactId);
          if (c == null) continue;
          _wipeToken(c);
          if (c.blocked) continue;
          final now = _s.nowMs();
          final payload = ProfilePayload(
            id: b64uEncode(randomBytes(16)),
            at: now,
            ttl: r.ttl,
            ep: r.ep,
            name: name,
          );
          final keys = await _profile.loadKeys();
          if (keys == null) continue;
          try {
            await _store.encryptAndSave(
              contact: c,
              me: keys,
              payload: payload,
              request: SendRequest(
                roomId: r.id,
                msgId: payload.id,
                ttl: r.ttl,
                expiresAt: now + r.ttl * 1000,
              ),
            );
            queued = true;
          } finally {
            keys.destroy();
          }
        } catch (_) {
          // 세션 없음·저장 오류 등(내용은 남기지 않음).
        }
      }
    } catch (_) {}
    // ③ 커밋 뒤 보내기(실패해도 보내기 담당이 다시 보냄).
    if (queued) unawaited(_flush().catchError((Object _) {}));
    return NameChangeResult.saved;
  }

  @override
  Future<List<BlockedPerson>> blocked() async {
    final out = <BlockedPerson>[];
    for (final c in await _s.contacts.list()) {
      _wipeToken(c);
      if (c.blocked) out.add(BlockedPerson(contactId: c.id, name: c.name));
    }
    return out;
  }

  @override
  Future<bool> block(String roomId) async {
    try {
      final room = await _s.rooms.get(roomId);
      if (room == null) return false;
      await _s.db.transaction((txn) async {
        await _s.contacts.setBlocked(room.contactId, true, ex: txn);
        // 아직 나가지 않은 것도 보내지 않는다(제안). 보내는 중이던 내 글은 "보내지 못함"으로.
        await _s.outbox.deleteByRoom(roomId, ex: txn);
        await _s.messages.setRoomSendingTo(roomId, 'failed', ex: txn);
      });
    } catch (_) {
      return false;
    }
    _emit();
    _onRoomChanged(roomId);
    return true;
  }

  @override
  Future<bool> unblock(String contactId) async {
    try {
      await _s.contacts.setBlocked(contactId, false);
      final room = await _s.rooms.byContact(contactId);
      _emit();
      if (room != null) _onRoomChanged(room.id);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<Contact?> _contactOf(String roomId) async {
    final room = await _s.rooms.get(roomId);
    if (room == null) return null;
    final c = await _s.contacts.get(room.contactId);
    if (c == null) return null;
    _wipeToken(c);
    return c.blocked ? null : c;
  }

  @override
  Future<PeerInfo?> peer(String roomId) async {
    final c = await _contactOf(roomId);
    if (c == null) return null;
    return PeerInfo(roomId: roomId, contactId: c.id, name: c.name);
  }

  @override
  Future<List<String>?> safetyNumber(String roomId) async {
    final c = await _contactOf(roomId);
    if (c == null) return null;
    final keys = await _profile.loadKeys();
    if (keys == null) return null;
    try {
      final peer = await PublicIdentity.of(c.signPub, c.dhPub);
      return sn.safetyNumberGroups(await sn.safetyNumber(keys.public, peer));
    } finally {
      keys.destroy();
    }
  }

  /// 끝내기.
  Future<void> dispose() async {
    final running = _changing;
    if (running != null) {
      try {
        await running;
      } catch (_) {}
    }
    await _changes.close();
  }
}
