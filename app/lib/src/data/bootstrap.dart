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

/// 이번 시작에서 저장소를 새로 시작했다면 그 까닭.
enum ResetReason {
  /// 새로 시작하지 않음(지난 데이터 그대로).
  none,

  /// 첫 실행(새로 설치·짝 값 다름): SecretStore·DB·사진 모두 지움.
  firstRun,

  /// `db_key` 가 없었다: DB 를 읽을 수 없어 SecretStore(짝 값 빼고)·DB·사진을 지움.
  dbKeyMissing,

  /// DB 파일이 없었다: SecretStore(짝 값 빼고)·사진을 지움(신분 열쇠만 남은 어긋난 상태 막기).
  dbMissing,
}

/// 시작이 끝난 저장소 묶음.
class BootResult {
  const BootResult({
    required this.storage,
    required this.clock,
    required this.engine,
    required this.envelopes,
    required this.highWater,
    required this.resetReason,
  });

  final Storage storage;
  final MonotonicClock clock;
  final ExpiryEngine engine;
  final EnvelopeStore envelopes;
  final HighWaterKeeper highWater;

  /// 이번 시작에서 새로 시작했다면 그 까닭(S4 가 "신분 없음" 화면 등을 고를 때 씀).
  final ResetReason resetReason;

  /// 이번 실행에서 첫 실행 처리로 모두 지웠는지.
  bool get wipedOnFirstRun => resetReason == ResetReason.firstRun;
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

    // 2. db_key. 없거나 DB 파일이 없으면 남은 것을 쓸 수 없다(DB 는 db_key 없이 못 읽고, 신분
    //    열쇠·칸 열쇠는 DB 없이 짝이 맞지 않는다) → SecretStore(짝 값 빼고)와 DB·사진을 지우고
    //    새로 시작한다(S3 넓은 검정 6번). 보관함 읽기 오류면 아무것도 지우지 않는다.
    var reason = wiped ? ResetReason.firstRun : ResetReason.none;
    SecretBytes dbKey;
    try {
      var stored = await secrets.read(dbKeyName);
      if (!wiped && (stored == null || !File(dbPath).existsSync())) {
        reason = stored == null
            ? ResetReason.dbKeyMissing
            : ResetReason.dbMissing;
        if (stored != null) wipe(stored);
        stored = null;
        await resetSecretsKeepingMarker(
          secrets: secrets,
          appSupportDir: appSupportDir,
        );
        await _wipeFiles();
      }
      if (stored == null) {
        final fresh = randomBytes(32);
        await secrets.write(dbKeyName, fresh);
        dbKey = SecretBytes.adopt(fresh);
      } else {
        if (stored.length != 32) {
          wipe(stored);
          throw const BootstrapException('bad_db_key');
        }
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

    // 4~6. 여기서 실패하면 DB 를 닫고 열쇠를 메모리에서 지운 뒤 다시 던진다(다시 시도할 때
    //      같은 파일에 연결이 둘 생기지 않게, S3 넓은 검정 10번).
    Storage? storage;
    ExpiryEngine? engine;
    try {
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

      final s = storage = Storage(
        db: db,
        dbKey: dbKey,
        secrets: secrets,
        clock: clock,
        mediaDir: mediaDir,
      );
      final envelopes = EnvelopeStore(s);
      final e = engine = ExpiryEngine(s, envelopes: envelopes);

      // 5. 칸 열쇠와 DB 맞추기 → 6. 첫 sweep → 다음 만료 타이머.
      await e.reconcileKeys();
      await e.sweep();
      // 어느 메시지도 가리키지 않는 사진 파일(쓰다 꺼짐) 지우기(S7). 실패해도 시작은 계속.
      try {
        await s.fileTrash.removeUnreferencedMedia();
      } catch (_) {}
      await e.scheduleNext();

      final keeper = HighWaterKeeper(clock, s.settings);
      await keeper.save();
      return BootResult(
        storage: s,
        clock: clock,
        engine: e,
        envelopes: envelopes,
        highWater: keeper,
        resetReason: reason,
      );
    } catch (_) {
      await engine?.dispose();
      if (storage != null) {
        await storage.close();
      } else {
        await db.close();
        dbKey.destroy();
      }
      rethrow;
    }
  }
}
