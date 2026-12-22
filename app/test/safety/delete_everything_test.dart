// "모두 지우기"(S11a, AppController.deleteEverything) 시험.
// - 실제 저장소(sqflite_common_ffi)로: DB·사진 폴더·비밀 보관함이 모두 새것이 되고 이름 화면(첫 실행)으로.
// - 가짜 부팅으로: 서버 지우기가 실패해도 기기 안은 지움, 받기·보내기를 먼저 멈춤, 두 번 눌러도 한 번.

import 'dart:io';
import 'dart:typed_data';

import 'package:contact/src/app_state.dart';
import 'package:contact/src/crypto/bytes.dart';
import 'package:contact/src/data/bootstrap.dart';
import 'package:contact/src/data/start_over.dart';
import 'package:contact/src/net/api_client.dart';
import 'package:contact/src/net/fake_api_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../data/storage_helpers.dart';
import '../onboarding/fakes.dart';
import '../pairing/screen_fakes.dart';

void main() {
  testWidgets('delete_everything_wipes_db_files_secrets', (tester) async {
    final env = (await tester.runAsync(TestEnv.create))!;
    final api = FakeApiClient();
    BootResult? last;
    final controller = AppController(
      config: okConfig,
      boot: () async {
        final r = last = await env.bootstrap().run();
        return StorageSession(r, deviceClock: env.device);
      },
      api: (_, _) => api,
      wipe: () =>
          wipeAllAppData(secrets: env.secrets, appSupportDir: env.dir.path),
    );
    await tester.runAsync(() async {
      await controller.start();
      expect(controller.phase, isA<NeedsName>());
      await controller.register('Alex');
      expect(controller.phase, isA<Ready>());
      final r = last!;
      final f = await addFriend(r, name: 'Mina');
      final now = r.storage.nowMs();
      await r.storage.messages.insert(draft(f.roomId, expiresAt: now + 60000));
      File(
        p.join(env.dir.path, 'media', 'AAAAAAAAAAAAAAAAAAAAAA'),
      ).writeAsBytesSync([1, 2, 3]);
    });
    final oldDbKey = Uint8List.fromList(env.secrets.peek(dbKeyName)!);
    final oldNames = env.secrets.names;
    expect(oldNames.length, greaterThan(2), reason: '신분 열쇠·db_key·첫 실행 짝 값');

    await tester.runAsync(controller.deleteEverything);
    expect(api.deleteCalls, 1, reason: '서버 기기 지우기');
    expect(controller.phase, isA<NeedsName>());
    expect((controller.phase as NeedsName).prefill, isNull);
    await tester.runAsync(() async {
      final r = last!;
      expect(r.resetReason, isNot(ResetReason.none), reason: '새로 시작');
      expect(await r.storage.contacts.list(), isEmpty);
      expect(await r.storage.db.query('messages'), isEmpty);
      expect(await r.storage.identity.load(), isNull);
      expect(await r.storage.identity.loadKeys(), isNull);
    });
    expect(
      File(
        p.join(env.dir.path, 'media', 'AAAAAAAAAAAAAAAAAAAAAA'),
      ).existsSync(),
      isFalse,
    );
    expect(bytesEqual(env.secrets.peek(dbKeyName)!, oldDbKey), isFalse);
    // 남은 보관함 항목은 새 시작의 db_key·첫 실행 짝 값뿐(옛 신분 열쇠 없음).
    expect(env.secrets.names.length, lessThan(oldNames.length));

    await tester.runAsync(() async {
      await controller.shutdown();
      await env.dispose();
    });
  });

  group('가짜 부팅', () {
    // 등록이 끝난 세션(대화 목록) → 지운 뒤에는 새 세션(첫 실행).
    AppController make({
      required FakeApiClient api,
      required List<String> events,
      required List<FakeSession> sessions,
      FakeBackend? backend,
      List<Object>? wipeFailures,
    }) => AppController(
      config: okConfig,
      boot: () async {
        events.add('boot');
        return sessions.removeAt(0);
      },
      api: (_, _) => api,
      backend: backend == null ? null : (_, _, _, _) => backend,
      wipe: () async {
        events.add('wipe');
        if (wipeFailures != null && wipeFailures.isNotEmpty) {
          throw wipeFailures.removeAt(0);
        }
      },
    );

    Future<FakeSession> registered() async {
      final s = FakeSession();
      final c = AppController(
        config: okConfig,
        boot: () async => s,
        api: (_, _) => FakeApiClient(),
        wipe: () async {},
      );
      await c.start();
      await c.register('Alex');
      await c.shutdown();
      return FakeSession(profile: s.profile);
    }

    testWidgets('delete_everything_server_failure_still_wipes_local', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final events = <String>[];
        final api = FakeApiClient()
          ..deleteFailures.add(const ApiException(ApiErrorKind.network));
        final first = await registered();
        final backend = _ClosingBackend(events);
        final c = make(
          api: api,
          events: events,
          sessions: [
            first,
            FakeSession(resetReason: ResetReason.firstRun),
          ],
          backend: backend,
        );
        await c.start();
        expect(c.phase, isA<Ready>());
        await c.deleteEverything();
        expect(api.deleteCalls, 1);
        expect(events, ['boot', 'backend.close', 'wipe', 'boot']);
        expect(first.closes, 1, reason: 'DB 를 닫은 뒤 지움');
        expect(c.phase, isA<NeedsName>());
        expect(c.backend, isNull);
        await c.shutdown();
      });
    });

    testWidgets('delete_everything_stops_backend_before_server', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final events = <String>[];
        final api = _OrderApi(events);
        final first = await registered();
        final c = AppController(
          config: okConfig,
          boot: () async => first,
          api: (_, _) => api,
          backend: (_, _, _, _) => _ClosingBackend(events),
          wipe: () async => events.add('wipe'),
        );
        await c.start();
        await c.deleteEverything();
        expect(events.sublist(0, 3), [
          'backend.close',
          'deleteMe',
          'wipe',
        ], reason: '멈춘 뒤 서버 지우기(지운 기기를 다시 등록하지 않게)');
        await c.shutdown();
      });
    });

    testWidgets('delete_everything_once', (tester) async {
      await tester.runAsync(() async {
        final events = <String>[];
        final api = FakeApiClient();
        final first = await registered();
        final c = make(
          api: api,
          events: events,
          sessions: [
            first,
            FakeSession(resetReason: ResetReason.firstRun),
          ],
        );
        await c.start();
        await Future.wait([c.deleteEverything(), c.deleteEverything()]);
        expect(api.deleteCalls, 1);
        expect(events.where((e) => e == 'wipe'), hasLength(1));
        // 준비 상태가 아니면 아무것도 안 함.
        await c.deleteEverything();
        expect(api.deleteCalls, 1);
        await c.shutdown();
      });
    });

    testWidgets('delete_everything_wipe_failure_shows_boot_failure', (
      tester,
    ) async {
      await tester.runAsync(() async {
        final events = <String>[];
        final first = await registered();
        final c = make(
          api: FakeApiClient(),
          events: events,
          sessions: [first],
          wipeFailures: [StateError('disk')],
        );
        await c.start();
        await c.deleteEverything();
        expect(c.phase, isA<BootFailed>());
        expect(c.wiping, isFalse);
        await c.shutdown();
      });
    });
  });
}

/// 닫힐 때 기록을 남기는 가짜 백엔드.
class _ClosingBackend extends FakeBackend {
  _ClosingBackend(this.events);
  final List<String> events;

  @override
  Future<void> close() async {
    events.add('backend.close');
    await super.close();
  }
}

/// 기기 지우기 순서를 기록하는 서버 가짜.
class _OrderApi extends FakeApiClient {
  _OrderApi(this.events);
  final List<String> events;

  @override
  Future<void> deleteMe(DeviceAuth auth) async {
    events.add('deleteMe');
    await super.deleteMe(auth);
  }
}
