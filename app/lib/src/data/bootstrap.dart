// 앱 저장 시작 순서를 한 곳에서(S3).
//
// 첫 실행 확인 → db_key → DB 열기·이전 → 최고 시각 읽기(MonotonicClock 준비)
// → 만료 칸 열쇠와 DB 맞추기 → 첫 sweep → 다음 만료 타이머.
//
// 위치: `<Application Support>/` 아래
// - `first_run`        첫 실행 표시 파일
// - `db/contact.db`    DB (iOS Documents 가 아니므로 "파일" 앱에 안 보임)
// - `media/`           사진 파일(이름은 무작위)
// db·media 폴더는 iOS 백업 제외(Android 는 백업이 꺼져 있음).

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../core/clock.dart';
import '../crypto/bytes.dart';
import '../crypto/primitives.dart';
import '../expiry/expiry_engine.dart';
import '../platform/backup_exclusion.dart';
import 'db.dart';
import 'envelope_store.dart';
import 'first_run.dart';
import 'high_water.dart';
import 'repos/settings_repo.dart';
import 'secret_store.dart';
import 'storage.dart';

export 'first_run.dart' show BootstrapException;

/// SecretStore 이름.
const String dbKeyName = 'db_key';

/// 시작이 끝난 저장소 묶음.
class BootResult {
  const BootResult({
    required this.storage,
    required this.clock,
    required this.engine,
    required this.envelopes,
    required this.highWater,
    required this.wipedOnFirstRun,
  });

  final Storage storage;
  final MonotonicClock clock;
  final ExpiryEngine engine;
  final EnvelopeStore envelopes;
  final HighWaterKeeper highWater;

  /// 이번 실행에서 첫 실행 처리로 모두 지웠는지.
  final bool wipedOnFirstRun;
}

class Bootstrap {
  Bootstrap({
    required this.secrets,
    required this.appSupportDir,
    Clock? deviceClock,
    DatabaseFactory? dbFactory,
    BackupExclusion? backup,
  }) : deviceClock = deviceClock ?? const SystemClock(),
       dbFactory = dbFactory ?? databaseFactory,
       backup = backup ?? MethodChannelBackupExclusion();

  final SecretStore secrets;
  final String appSupportDir;
  final Clock deviceClock;
  final DatabaseFactory dbFactory;
  final BackupExclusion backup;

  /// 실제 앱의 저장 폴더.
  static Future<String> defaultAppSupportDir() async =>
      (await getApplicationSupportDirectory()).path;

  String get dbDir => p.join(appSupportDir, 'db');
  String get dbPath => p.join(dbDir, 'contact.db');
  String get mediaDir => p.join(appSupportDir, 'media');

  // DB 폴더(저널 파일 포함)와 사진 폴더를 지운다.
  Future<void> _wipeFiles() async {
    for (final d in [dbDir, mediaDir]) {
      final dir = Directory(d);
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    }
  }

  /// 시작 순서를 돌린다. SecretStore 읽기 오류 등은 [BootstrapException](아무것도 지우지 않음).
  Future<BootResult> run() async {
    // 1. 첫 실행.
    final wiped = await ensureFirstRun(
      secrets: secrets,
      appSupportDir: appSupportDir,
      wipeFiles: _wipeFiles,
    );

    // 2. db_key. 없는데 DB 가 있으면 그 DB 는 읽을 수 없으므로 지운다.
    SecretBytes dbKey;
    try {
      final stored = await secrets.read(dbKeyName);
      if (stored == null) {
        if (File(dbPath).existsSync() || Directory(mediaDir).existsSync()) {
          await _wipeFiles();
        }
        final fresh = randomBytes(32);
        await secrets.write(dbKeyName, fresh);
        dbKey = SecretBytes.adopt(fresh);
      } else {
        if (stored.length != 32) throw const BootstrapException('bad_db_key');
        dbKey = SecretBytes.adopt(stored);
      }
    } on SecretStoreException {
      throw const BootstrapException('secret_store');
    }

    // 3. DB 열기·이전. 폴더를 만들고 백업 제외 표시(실패해도 시작은 계속).
    Directory(dbDir).createSync(recursive: true);
    Directory(mediaDir).createSync(recursive: true);
    await backup.exclude(dbDir);
    await backup.exclude(mediaDir);
    final Database db;
    try {
      db = await openContactDb(dbPath, factory: dbFactory);
    } catch (_) {
      dbKey.destroy();
      rethrow;
    }

    // 4. 최고 시각을 읽어 MonotonicClock 준비.
    final hwRows = await db.query(
      'settings',
      columns: ['value'],
      where: 'key = ?',
      whereArgs: [SettingKeys.clockHighWater],
    );
    final hw = hwRows.isEmpty
        ? 0
        : int.tryParse(hwRows.first['value'] as String) ?? 0;
    final clock = MonotonicClock(deviceClock, highWaterMs: hw);

    final storage = Storage(
      db: db,
      dbKey: dbKey,
      secrets: secrets,
      clock: clock,
      mediaDir: mediaDir,
    );
    final envelopes = EnvelopeStore(storage);
    final engine = ExpiryEngine(storage, envelopes: envelopes);

    // 5. 칸 열쇠와 DB 맞추기 → 6. 첫 sweep → 다음 만료 타이머.
    await engine.reconcileKeys();
    await engine.sweep();
    await engine.scheduleNext();

    final keeper = HighWaterKeeper(clock, storage.settings);
    await keeper.save();
    return BootResult(
      storage: storage,
      clock: clock,
      engine: engine,
      envelopes: envelopes,
      highWater: keeper,
      wipedOnFirstRun: wiped,
    );
  }
}
