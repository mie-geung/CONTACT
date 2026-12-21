// 기기 저장의 중심: 열린 DB·열쇠·시계·사진 폴더와 저장소(repo)들을 한데 묶는다(S3).
//
// Bootstrap(bootstrap.dart)이 만들어 준다. 화면·네트워크 코드(S4~)는 이것만 받아 쓴다.

import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../core/clock.dart';
import '../crypto/bytes.dart';
import 'expiry_keys.dart';
import 'field_cipher.dart';
import 'keyed_lock.dart';
import 'repos/contact_repo.dart';
import 'repos/file_trash_repo.dart';
import 'repos/identity_repo.dart';
import 'repos/message_repo.dart';
import 'repos/opk_repo.dart';
import 'repos/outbox_repo.dart';
import 'repos/processed_repo.dart';
import 'repos/room_repo.dart';
import 'repos/session_repo.dart';
import 'repos/settings_repo.dart';
import 'secret_store.dart';

/// 저장 규칙을 어긴 요청(이미 만료된 행 저장 등). [kind] 만 담는다.
class StorageException implements Exception {
  const StorageException(this.kind);

  final String kind;

  @override
  String toString() => 'StorageException($kind)';
}

/// 열린 저장소 묶음.
class Storage {
  Storage({
    required this.db,
    required SecretBytes dbKey,
    required this.secrets,
    required this.clock,
    required this.mediaDir,
    ExpiryKeys? expiryKeys,
  }) : _dbKey = dbKey,
       expiryKeys = expiryKeys ?? ExpiryKeys(secrets) {
    settings = SettingsRepo(this);
    identity = IdentityRepo(this);
    contacts = ContactRepo(this);
    rooms = RoomRepo(this);
    messages = MessageRepo(this);
    sessions = SessionRepo(this);
    opks = OpkRepo(this);
    outbox = OutboxRepo(this);
    processed = ProcessedRepo(this);
    fileTrash = FileTrashRepo(this);
  }

  final Database db;
  final SecretBytes _dbKey;
  final SecretStore secrets;
  final ExpiryKeys expiryKeys;

  /// 앱 시계(실제 앱에서는 [MonotonicClock]).
  final Clock clock;

  /// 사진 파일 폴더(`<Application Support>/media`).
  final String mediaDir;

  /// 상대(device_id b64u)마다 세션 읽기-바꾸기-쓰기를 한 줄로 세운다(PROTOCOL 13장).
  final KeyedLock peerLocks = KeyedLock();

  late final SettingsRepo settings;
  late final IdentityRepo identity;
  late final ContactRepo contacts;
  late final RoomRepo rooms;
  late final MessageRepo messages;
  late final SessionRepo sessions;
  late final OpkRepo opks;
  late final OutboxRepo outbox;
  late final ProcessedRepo processed;
  late final FileTrashRepo fileTrash;

  /// 지금 시각(ms).
  int nowMs() => clock.now().millisecondsSinceEpoch;

  /// `db_key` 로 암호화(오래 가는 값).
  Future<Uint8List> sealLong(
    String table,
    String column,
    String rowId,
    List<int> plaintext,
  ) => encryptField(
    key: _dbKey.bytes,
    table: table,
    column: column,
    rowId: rowId,
    plaintext: plaintext,
  );

  /// `db_key` 로 푼다. 틀리면 `CryptoFailure`.
  Future<Uint8List> openLong(
    String table,
    String column,
    String rowId,
    List<int> box,
  ) => decryptField(
    key: _dbKey.bytes,
    table: table,
    column: column,
    rowId: rowId,
    box: box,
  );

  /// 만료 칸 [bucket] 열쇠로 암호화(없으면 열쇠를 만든다).
  Future<Uint8List> sealExpiring(
    int bucket,
    String table,
    String column,
    String rowId,
    List<int> plaintext,
  ) async {
    final key = await expiryKeys.keyForWrite(bucket);
    try {
      return await encryptField(
        key: key,
        table: table,
        column: column,
        rowId: rowId,
        plaintext: plaintext,
      );
    } finally {
      wipe(key);
    }
  }

  /// 만료 칸 [bucket] 열쇠로 푼다. 열쇠가 없으면 null(읽을 수 없는 행). 보관함 읽기 오류면
  /// `SecretStoreException`, 암호문이 틀리면 `CryptoFailure`.
  Future<Uint8List?> openExpiring(
    int bucket,
    String table,
    String column,
    String rowId,
    List<int> box,
  ) async {
    final key = await expiryKeys.keyForRead(bucket);
    if (key == null) return null;
    try {
      return await decryptField(
        key: key,
        table: table,
        column: column,
        rowId: rowId,
        box: box,
      );
    } finally {
      wipe(key);
    }
  }

  /// 사진 파일의 새 이름(무작위 b64u 22글자). DB 에는 이름만 둔다 — iOS 는 앱을 고칠 때마다
  /// 앱 폴더의 절대 경로가 바뀌기 때문이다.
  String newMediaName() => newRowId();

  /// 사진 파일 이름 → 실제 파일. 이름이 우리가 만든 모양(b64u 22글자)이 아니면 null
  /// (`../` 같은 경로로 폴더 밖 파일을 지우지 않게).
  File? mediaFile(String name) {
    if (!_mediaName.hasMatch(name)) return null;
    return File(p.join(mediaDir, name));
  }

  static final RegExp _mediaName = RegExp(r'^[A-Za-z0-9_-]{22}$');

  /// DB 를 닫고 메모리의 열쇠를 0으로 덮는다(최선 노력).
  Future<void> close() async {
    await db.close();
    expiryKeys.clearCache();
    _dbKey.destroy();
  }
}
