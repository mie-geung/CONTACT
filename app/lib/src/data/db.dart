// 기기 안 DB(SQLite) 열기·표 정의·이전(PROTOCOL 13장, S3).
//
// - 위치: `<Application Support>/db/contact.db`. iOS Documents 가 아니므로 "파일" 앱에 보이지
//   않는다. 폴더는 백업 제외(iOS), Android 는 백업을 끔(S0).
// - 설정(pragma): `journal_mode=TRUNCATE`(지운 내용이 WAL 파일에 남지 않게),
//   `secure_delete=ON`(지운 칸을 0으로 덮음), `foreign_keys=ON`. 열린 뒤 세 값을 다시 읽어
//   맞지 않으면 열기 실패로 본다(지우는 약속을 지킬 수 없는 DB 는 쓰지 않는다).
// - † 표시 열은 `db_key` 로, ‡ 표시 열은 만료 칸 열쇠로 암호화된 바이트(field_cipher.dart).
// - 판 이전: 판 번호마다 함수 하나([_migrations]). 지금은 1판뿐.

import 'package:sqflite/sqflite.dart';

/// 지금 DB 판.
const int dbVersion = 1;

/// DB 를 열지 못했다(설정을 확인하지 못함 등). 내용은 담지 않는다.
class DbOpenException implements Exception {
  const DbOpenException(this.kind);

  final String kind;

  @override
  String toString() => 'DbOpenException($kind)';
}

// 1판 표. 열 이름 옆 † = db_key 암호화, ‡ = 만료 칸 열쇠 암호화.
const List<String> _schemaV1 = [
  // 내 정보 1행(id 는 늘 'me'). 신분 비밀 열쇠는 SecretStore 에만 둔다.
  '''
  CREATE TABLE identity(
    id TEXT PRIMARY KEY CHECK (id = 'me'),
    name BLOB,                -- †
    delivery_token BLOB,      -- †
    registered INTEGER NOT NULL DEFAULT 0,
    created INTEGER NOT NULL
  )''',
  '''
  CREATE TABLE contacts(
    id TEXT PRIMARY KEY,
    device_id BLOB NOT NULL UNIQUE,
    sign_pub BLOB NOT NULL,
    dh_pub BLOB NOT NULL,
    delivery_token BLOB,      -- †
    name BLOB NOT NULL,       -- †
    blocked INTEGER NOT NULL DEFAULT 0 CHECK (blocked IN (0, 1)),
    created INTEGER NOT NULL
  )''',
  '''
  CREATE TABLE rooms(
    id TEXT PRIMARY KEY,
    contact_id TEXT NOT NULL UNIQUE REFERENCES contacts(id) ON DELETE CASCADE,
    ttl INTEGER NOT NULL CHECK (ttl IN (3600, 86400, 604800)),
    ep INTEGER NOT NULL DEFAULT 0 CHECK (ep >= 0),
    pending_req TEXT,
    pending_to INTEGER,
    pending_from_me INTEGER,
    pending_expires_at INTEGER,
    created INTEGER NOT NULL
  )''',
  '''
  CREATE TABLE messages(
    id TEXT PRIMARY KEY,
    room_id TEXT NOT NULL REFERENCES rooms(id) ON DELETE CASCADE,
    msg_id TEXT NOT NULL,
    from_me INTEGER NOT NULL CHECK (from_me IN (0, 1)),
    kind TEXT NOT NULL,
    body BLOB,                -- ‡
    photo_key BLOB,           -- ‡
    photo_path TEXT,
    server_ts INTEGER,
    expires_at INTEGER NOT NULL,
    exp_bucket INTEGER NOT NULL,
    status TEXT NOT NULL,
    created INTEGER NOT NULL,
    UNIQUE (room_id, from_me, msg_id)
  )''',
  'CREATE INDEX messages_expires ON messages(expires_at)',
  'CREATE INDEX messages_bucket ON messages(exp_bucket)',
  'CREATE INDEX messages_room ON messages(room_id, expires_at)',
  '''
  CREATE TABLE sessions(
    id TEXT PRIMARY KEY,
    contact_id TEXT NOT NULL REFERENCES contacts(id) ON DELETE CASCADE,
    initiator_device_id BLOB NOT NULL,
    state BLOB NOT NULL,      -- †
    send_candidate INTEGER NOT NULL CHECK (send_candidate IN (0, 1)),
    receive_only_since INTEGER,
    ver INTEGER NOT NULL DEFAULT 1,
    prune_at INTEGER,         -- 가장 오래된 건너뛴 열쇠가 7일이 되는 때(없으면 NULL)
    created INTEGER NOT NULL,
    CHECK ((send_candidate = 1) = (receive_only_since IS NULL))
  )''',
  'CREATE INDEX sessions_prune ON sessions(prune_at)',
  // 보내기 후보에는 시작자마다 세션이 하나뿐(PROTOCOL 7장). DB 가 직접 막는다.
  '''
  CREATE UNIQUE INDEX sessions_one_candidate
    ON sessions(contact_id, initiator_device_id) WHERE send_candidate = 1''',
  '''
  CREATE TABLE opks(
    opk_id TEXT PRIMARY KEY,
    priv BLOB,                -- † (사용됨이 되면 NULL)
    kind TEXT NOT NULL CHECK (kind IN ('qr', 'invite')),
    card_ttl INTEGER NOT NULL CHECK (card_ttl IN (3600, 86400, 604800)),
    valid_until INTEGER NOT NULL,
    used_by_sign_pub BLOB,
    used_ek BLOB,
    session_id TEXT REFERENCES sessions(id) ON DELETE SET NULL,
    created INTEGER NOT NULL,
    CHECK ((used_by_sign_pub IS NULL) = (used_ek IS NULL)),
    CHECK (used_by_sign_pub IS NOT NULL OR priv IS NOT NULL)
  )''',
  '''
  CREATE TABLE outbox(
    id TEXT PRIMARY KEY,
    room_id TEXT NOT NULL REFERENCES rooms(id) ON DELETE CASCADE,
    msg_id TEXT NOT NULL,
    envelope BLOB NOT NULL,   -- ‡
    ttl INTEGER NOT NULL CHECK (ttl IN (3600, 86400, 604800)),
    expires_at INTEGER NOT NULL,
    exp_bucket INTEGER NOT NULL,
    attempts INTEGER NOT NULL DEFAULT 0,
    next_try INTEGER NOT NULL,
    created INTEGER NOT NULL
  )''',
  'CREATE INDEX outbox_expires ON outbox(expires_at)',
  'CREATE INDEX outbox_bucket ON outbox(exp_bucket)',
  '''
  CREATE TABLE processed(
    envelope_id TEXT PRIMARY KEY,
    expires_at INTEGER NOT NULL
  )''',
  'CREATE INDEX processed_expires ON processed(expires_at)',
  'CREATE TABLE file_trash(path TEXT PRIMARY KEY)',
  // 열쇠가 있을 수 있는 만료 칸 번호(값 없음). 보관함 전체를 읽지 않고 칸 열쇠를 찾기 위해
  // (expiry_keys.dart, S3 넓은 검정 2번).
  'CREATE TABLE expiry_key_buckets(bucket INTEGER PRIMARY KEY)',
  'CREATE TABLE settings(key TEXT PRIMARY KEY, value TEXT NOT NULL)',
];

// 판 번호 → 그 판으로 올리는 함수. 새 판을 만들면 여기에 하나 더한다.
final Map<int, Future<void> Function(Transaction)> _migrations = {
  1: (txn) async {
    for (final sql in _schemaV1) {
      await txn.execute(sql);
    }
  },
};

Future<void> _configure(Database db) async {
  // journal_mode 는 결과 행을 돌려주므로 execute 가 아니라 rawQuery 로(Android 에서 execute 는
  // 오류가 날 수 있다).
  await db.rawQuery('PRAGMA journal_mode=TRUNCATE');
  await db.rawQuery('PRAGMA secure_delete=ON');
  await db.execute('PRAGMA foreign_keys=ON');
}

Future<void> _upgrade(Database db, int from, int to) async {
  await db.transaction((txn) async {
    for (var v = from + 1; v <= to; v++) {
      final step = _migrations[v];
      if (step == null) throw const DbOpenException('no_migration');
      await step(txn);
    }
  });
}

/// 설정 세 값을 다시 읽는다(테스트에서도 씀).
Future<({String journalMode, int secureDelete, int foreignKeys})> readPragmas(
  DatabaseExecutor db,
) async {
  final j = await db.rawQuery('PRAGMA journal_mode');
  final s = await db.rawQuery('PRAGMA secure_delete');
  final f = await db.rawQuery('PRAGMA foreign_keys');
  return (
    journalMode: (j.first.values.first as String).toLowerCase(),
    secureDelete: s.first.values.first as int,
    foreignKeys: f.first.values.first as int,
  );
}

/// [path] 의 DB 를 연다(없으면 만든다). [factory] 는 테스트에서 ffi 를 넣는다.
/// 설정이 맞지 않으면 닫고 [DbOpenException].
Future<Database> openContactDb(String path, {DatabaseFactory? factory}) async {
  final f = factory ?? databaseFactory;
  final db = await f.openDatabase(
    path,
    options: OpenDatabaseOptions(
      version: dbVersion,
      onConfigure: _configure,
      onCreate: (db, version) => _upgrade(db, 0, version),
      onUpgrade: _upgrade,
      // 더 새 판의 DB(앱을 옛 판으로 되돌림)는 읽지 않는다.
      onDowngrade: (db, from, to) => throw const DbOpenException('downgrade'),
    ),
  );
  try {
    final p = await readPragmas(db);
    if (p.journalMode != 'truncate' ||
        p.secureDelete != 1 ||
        p.foreignKeys != 1) {
      throw const DbOpenException('pragma');
    }
  } catch (_) {
    await db.close();
    rethrow;
  }
  return db;
}
