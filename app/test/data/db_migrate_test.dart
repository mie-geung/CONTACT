// DB 판 이전(S6a): 1판 DB 를 2판 앱으로 열면 새 열·색인이 생기고 있는 값이 규칙대로 채워진다.
// 2판 DB 를 1판 앱으로 열면 읽지 않는다(downgrade).

import 'dart:io';
import 'dart:typed_data';

import 'package:contact/src/data/db.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory dir;
  late String path;

  setUp(() async {
    sqfliteFfiInit();
    dir = await Directory.systemTemp.createTemp('contact_migrate_');
    path = p.join(dir.path, 'contact.db');
  });
  tearDown(() async {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  Uint8List b(int n) => Uint8List(n);

  test('db_migrate_v1_to_v2', () async {
    final v1 = await openContactDbAtVersion(
      path,
      1,
      factory: databaseFactoryFfi,
    );
    expect(await v1.getVersion(), 1);
    await v1.insert('contacts', {
      'id': 'c1',
      'device_id': b(16),
      'sign_pub': b(32),
      'dh_pub': b(32),
      'name': b(40),
      'created': 1,
    });
    await v1.insert('rooms', {
      'id': 'r1',
      'contact_id': 'c1',
      'ttl': 3600,
      'created': 1,
    });
    // 메시지 둘(같은 created, id 순서는 반대로 넣음).
    for (final (id, created) in [('m2', 500), ('m1', 500), ('m0', 400)]) {
      await v1.insert('messages', {
        'id': id,
        'room_id': 'r1',
        'msg_id': 'x$id',
        'from_me': 1,
        'kind': 'text',
        'body': b(50),
        'expires_at': 9000000000000,
        'exp_bucket': 2500000,
        'status': 'sending',
        'created': created,
      });
    }
    // outbox 셋: 같은 ms 둘(행 ID 순서로), 더 이른 것 하나.
    for (final (id, created) in [('ob', 100), ('oa', 100), ('o0', 50)]) {
      await v1.insert('outbox', {
        'id': id,
        'room_id': 'r1',
        'msg_id': 'm$id',
        'envelope': b(10),
        'ttl': 3600,
        'expires_at': 9000000000000,
        'exp_bucket': 2500000,
        'next_try': 0,
        'created': created,
      });
    }
    await v1.close();

    final v2 = await openContactDb(path, factory: databaseFactoryFfi);
    expect(await v2.getVersion(), dbVersion);
    expect(dbVersion, 2);
    final outbox = await v2.query('outbox', orderBy: 'seq');
    expect(outbox.map((r) => r['id']).toList(), ['o0', 'oa', 'ob']);
    expect(outbox.map((r) => r['seq']).toList(), [1, 2, 3]);
    final msgs = await v2.query('messages', orderBy: 'seq');
    expect(msgs.map((r) => r['id']).toList(), ['m0', 'm1', 'm2']);
    for (final m in msgs) {
      expect(m['ttl'], 3600, reason: '방의 ttl 로 채움');
      expect(m['sort_at'], m['created']);
    }
    final room = (await v2.query('rooms')).single;
    expect(room['peer_gone'], 0);
    final idx = await v2.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'index'",
    );
    expect(
      idx.map((r) => r['name']),
      containsAll(['outbox_seq', 'messages_room_sort', 'messages_seq']),
    );
    // 새 열의 규칙: peer_gone 은 0·1 만, ttl 은 세 값만.
    await expectLater(
      v2.update('rooms', {'peer_gone': 2}),
      throwsA(isA<DatabaseException>()),
    );
    await expectLater(
      v2.update('messages', {'ttl': 5}),
      throwsA(isA<DatabaseException>()),
    );
    await v2.close();

    // 2판 DB 를 1판 앱으로: 읽지 않음.
    await expectLater(
      openContactDbAtVersion(path, 1, factory: databaseFactoryFfi),
      throwsA(
        isA<DbOpenException>().having((e) => e.kind, 'kind', 'downgrade'),
      ),
    );
  });

  // S6a 넓은 검정 9번: 한 가져오기에서 같은 ms 에 저장된 받은 글은 서버가 받은 순서(server_ts)로 번호를 매긴다.
  // 보낸 행의 send_started 는 created, 받은 행은 NULL. 행이 많아도 번호는 1..n 빠짐없이.
  test('db_migrate_received_same_ms_ordered_by_server_ts', () async {
    final v1 = await openContactDbAtVersion(
      path,
      1,
      factory: databaseFactoryFfi,
    );
    await v1.insert('contacts', {
      'id': 'c1',
      'device_id': b(16),
      'sign_pub': b(32),
      'dh_pub': b(32),
      'name': b(40),
      'created': 1,
    });
    await v1.insert('rooms', {
      'id': 'r1',
      'contact_id': 'c1',
      'ttl': 86400,
      'created': 1,
    });
    // 받은 셋: 같은 created, 행 id 순서와 server_ts 순서가 반대.
    for (final (id, ts) in [('ra', 30), ('rb', 20), ('rc', 10)]) {
      await v1.insert('messages', {
        'id': id,
        'room_id': 'r1',
        'msg_id': 'x$id',
        'from_me': 0,
        'kind': 'text',
        'body': b(50),
        'server_ts': ts,
        'expires_at': 9000000000000,
        'exp_bucket': 2500000,
        'status': 'received',
        'created': 700,
      });
    }
    await v1.insert('messages', {
      'id': 's1',
      'room_id': 'r1',
      'msg_id': 'xs1',
      'from_me': 1,
      'kind': 'text',
      'body': b(50),
      'expires_at': 9000000000000,
      'exp_bucket': 2500000,
      'status': 'sent',
      'created': 800,
    });
    final batch = v1.batch();
    for (var i = 0; i < 3000; i++) {
      batch.insert('messages', {
        'id': 'z${i.toString().padLeft(5, '0')}',
        'room_id': 'r1',
        'msg_id': 'xz$i',
        'from_me': 1,
        'kind': 'text',
        'expires_at': 9000000000000,
        'exp_bucket': 2500000,
        'status': 'sent',
        'created': 900 + i,
      });
    }
    await batch.commit(noResult: true);
    await v1.close();

    final v2 = await openContactDb(path, factory: databaseFactoryFfi);
    final msgs = await v2.query('messages', orderBy: 'seq');
    expect(msgs.take(4).map((r) => r['id']).toList(), ['rc', 'rb', 'ra', 's1']);
    expect(msgs.map((r) => r['seq']).toList(), [
      for (var i = 1; i <= msgs.length; i++) i,
    ]);
    expect(msgs.take(3).map((r) => r['send_started']), everyElement(isNull));
    expect(msgs[3]['send_started'], 800);
    final temp = await v2.rawQuery(
      "SELECT name FROM sqlite_temp_master WHERE name = '_mig_order'",
    );
    expect(temp, isEmpty, reason: '임시 표는 지움');
    await v2.close();
  });

  test('db_fresh_v2_has_columns', () async {
    final db = await openContactDb(path, factory: databaseFactoryFfi);
    final cols = {
      for (final t in ['outbox', 'messages', 'rooms'])
        t: [
          for (final r in await db.rawQuery('PRAGMA table_info($t)'))
            r['name'] as String,
        ],
    };
    expect(cols['outbox'], contains('seq'));
    expect(
      cols['messages'],
      containsAll(['ttl', 'sort_at', 'seq', 'send_started']),
    );
    expect(cols['rooms'], contains('peer_gone'));
    await db.close();
  });
}
