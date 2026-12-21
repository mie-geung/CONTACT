// 첫 실행·db_key·DB 설정·이전·백업 제외(S3).

import 'dart:io';

import 'package:contact/src/data/bootstrap.dart';
import 'package:contact/src/data/db.dart';
import 'package:contact/src/data/first_run.dart';
import 'package:contact/src/data/repos/identity_repo.dart';
import 'package:contact/src/platform/backup_exclusion.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'storage_helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('first_run_wipes_secret_store', () async {
    // 앱을 지웠다 다시 깔면 앱 폴더는 비지만 iOS Keychain 은 남는다.
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    await env.secrets.write('id_sign', List.filled(32, 1));
    await env.secrets.write('exp_123', List.filled(32, 2));
    await env.secrets.write('db_key', List.filled(32, 3));
    final r = await env.boot();
    expect(r.wipedOnFirstRun, isTrue);
    expect(env.secrets.peek('id_sign'), isNull);
    expect(env.secrets.peek('exp_123'), isNull);
    // 새 db_key 는 옛 값이 아니다.
    expect(env.secrets.peek('db_key'), isNot(equals(List.filled(32, 3))));
    expect(env.secrets.names, containsAll(['first_run_marker', 'db_key']));
    expect(
      File(p.join(env.dir.path, firstRunFileName)).readAsBytesSync(),
      env.secrets.peek('first_run_marker'),
    );
  });

  test('first_run_marker_mismatch_wipes', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    final f = await addFriend(r);
    await r.storage.messages.insert(draft(f.roomId, expiresAt: base + hourMs));
    await env.shutdown(r);
    // 다른 설치의 표시 파일(값이 다름)
    File(
      p.join(env.dir.path, firstRunFileName),
    ).writeAsBytesSync(List.filled(16, 9));
    final r2 = await env.boot();
    expect(r2.wipedOnFirstRun, isTrue);
    expect(await r2.storage.contacts.list(), isEmpty);
    expect(await r2.storage.rooms.list(), isEmpty);
  });

  test('first_run_marker_kept_second_launch', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    await r.storage.identity.save(
      const MyProfile(name: '민지', deliveryToken: null, registered: true),
    );
    final marker = env.secrets.peek('first_run_marker');
    final dbKey = env.secrets.peek('db_key');
    await env.shutdown(r);
    final r2 = await env.boot();
    expect(r2.wipedOnFirstRun, isFalse);
    expect(env.secrets.peek('first_run_marker'), marker);
    expect(env.secrets.peek('db_key'), dbKey);
    expect((await r2.storage.identity.load())!.name, '민지');
  });

  test('db_key_missing_with_existing_db_resets', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    final p2 = await connectedPair(env, booted: r); // 신분 열쇠·칸 열쇠가 보관함에 생김
    expect(p2.alice, isNotNull);
    final media = File(p.join(r.storage.mediaDir, r.storage.newMediaName()))
      ..writeAsBytesSync([1, 2, 3]);
    final marker = env.secrets.peek('first_run_marker');
    await env.shutdown(r);
    await env.secrets.delete('db_key'); // 열쇠만 사라짐(표시는 맞음)
    final r2 = await env.boot();
    expect(r2.wipedOnFirstRun, isFalse);
    expect(r2.resetReason, ResetReason.dbKeyMissing);
    expect(await r2.storage.contacts.list(), isEmpty);
    expect(media.existsSync(), isFalse);
    expect(env.secrets.peek('db_key'), isNotNull);
    // S3 넓은 검정 6번: 신분 열쇠·칸 열쇠도 함께 지워 "신분만 남은" 어긋난 상태가 없다.
    expect(env.secrets.names, {'first_run_marker', 'db_key'});
    expect(env.secrets.peek('first_run_marker'), marker);
    expect(await r2.storage.identity.loadKeys(), isNull);
    // 다음 실행은 그대로(첫 실행으로 보지 않음).
    await env.shutdown(r2);
    final r3 = await env.boot();
    expect(r3.resetReason, ResetReason.none);
  });

  test('db_file_missing_resets_secrets', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    await connectedPair(env, booted: r);
    await env.shutdown(r);
    Directory(p.dirname(env.dbPath)).deleteSync(recursive: true);
    final r2 = await env.boot();
    expect(r2.resetReason, ResetReason.dbMissing);
    expect(env.secrets.names, {'first_run_marker', 'db_key'});
    expect(await r2.storage.identity.loadKeys(), isNull);
  });

  test('bootstrap_failure_after_open_closes_db', () async {
    // S3 넓은 검정 10번: DB 를 연 뒤 단계가 실패하면 DB 를 닫고 다시 던진다.
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    await env.shutdown(r);
    // 칸 목록 표를 없애 맞추기 단계가 실패하게 만든다.
    final raw = await databaseFactoryFfi.openDatabase(env.dbPath);
    await raw.execute('DROP TABLE expiry_key_buckets');
    await raw.close();
    int openHandles() {
      if (!Platform.isLinux) return 0;
      var n = 0;
      for (final e in Directory('/proc/self/fd').listSync()) {
        try {
          if (Link(e.path).targetSync() == env.dbPath) n++;
        } on FileSystemException {
          // 그사이 닫힌 번호
        }
      }
      return n;
    }

    final before = openHandles();
    for (var i = 0; i < 3; i++) {
      await expectLater(env.boot(), throwsA(anything));
    }
    expect(openHandles(), before);
    // 표를 되살리면 다시 시작할 수 있다(같은 파일에 연결이 쌓여 있지 않음).
    final raw2 = await databaseFactoryFfi.openDatabase(env.dbPath);
    await raw2.execute(
      'CREATE TABLE expiry_key_buckets(bucket INTEGER PRIMARY KEY)',
    );
    await raw2.close();
    final r2 = await env.boot();
    expect(r2.resetReason, ResetReason.none);
  });

  test('secret_store_read_error_does_not_wipe', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    await addFriend(r);
    await env.shutdown(r);
    final before = env.secrets.names;

    // 1) 표시 값을 읽지 못함
    env.secrets.failReadsOf.add('first_run_marker');
    await expectLater(env.boot(), throwsA(isA<BootstrapException>()));
    // 2) db_key 를 읽지 못함
    env.secrets.failReadsOf
      ..clear()
      ..add('db_key');
    await expectLater(env.boot(), throwsA(isA<BootstrapException>()));
    expect(env.secrets.names, before);
    expect(File(env.dbPath).existsSync(), isTrue);

    env.secrets.failReadsOf.clear();
    final r2 = await env.boot();
    expect(r2.wipedOnFirstRun, isFalse);
    expect(await r2.storage.contacts.list(), hasLength(1));
  });

  test('db_pragmas_applied', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    final pr = await readPragmas(r.storage.db);
    expect(pr.journalMode, 'truncate');
    expect(pr.secureDelete, 1);
    expect(pr.foreignKeys, 1);
    // DB 는 Application Support/db 아래(Documents 아님).
    expect(env.dbPath, p.join(env.dir.path, 'db', 'contact.db'));
    expect(File(env.dbPath).existsSync(), isTrue);
  });

  test('migration_v1_fresh', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    expect(await r.storage.db.getVersion(), dbVersion);
    final tables = (await r.storage.db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' "
      "AND name NOT LIKE 'sqlite_%' AND name != 'android_metadata'",
    )).map((e) => e['name']).toSet();
    expect(tables, {
      'identity',
      'contacts',
      'rooms',
      'messages',
      'sessions',
      'opks',
      'outbox',
      'processed',
      'file_trash',
      'settings',
      'expiry_key_buckets',
    });
    final msgCols = (await r.storage.db.rawQuery(
      'PRAGMA table_info(messages)',
    )).map((e) => e['name']).toSet();
    expect(msgCols, containsAll(['exp_bucket', 'expires_at', 'body']));
    final sesCols = (await r.storage.db.rawQuery(
      'PRAGMA table_info(sessions)',
    )).map((e) => e['name']).toSet();
    expect(
      sesCols,
      containsAll([
        'id',
        'initiator_device_id',
        'send_candidate',
        'receive_only_since',
        'ver',
        'prune_at',
      ]),
    );
    // 더 새 판의 DB 는 열지 않는다.
    await env.shutdown(r);
    final raw = await databaseFactoryFfi.openDatabase(env.dbPath);
    await raw.setVersion(dbVersion + 1);
    await raw.close();
    await expectLater(env.boot(), throwsA(anything));
  });

  test('backup_exclusion_called_for_db_and_media', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    await env.boot();
    expect(env.backup.calls, [
      p.join(env.dir.path, 'db'),
      p.join(env.dir.path, 'media'),
    ]);
  });

  test('backup_exclusion_channel_ios_only', () async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(MethodChannelBackupExclusion.channel, (
          c,
        ) async {
          calls.add(c);
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannelBackupExclusion.channel, null),
    );
    expect(
      await MethodChannelBackupExclusion(isIOS: false).exclude('/x'),
      isTrue,
    );
    expect(calls, isEmpty);
    expect(
      await MethodChannelBackupExclusion(isIOS: true).exclude('/x/db'),
      isTrue,
    );
    expect(calls.single.method, 'exclude');
    expect(calls.single.arguments, {'path': '/x/db'});
  });

  test('identity_keys_in_secret_store_only', () async {
    final env = await TestEnv.create();
    addTearDown(env.dispose);
    final r = await env.boot();
    final p2 = await connectedPair(env, booted: r);
    final back = await r.storage.identity.loadKeys();
    expect(back!.deviceId, p2.alice.deviceId);
    expect(
      env.secrets.names,
      containsAll([IdentityRepo.signKeyName, IdentityRepo.dhKeyName]),
    );
  });
}
