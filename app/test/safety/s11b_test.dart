// S11b 위젯·단위 시험: 앱 잠금(가짜 AppLockAuth·메모리 저장), 신고(가짜 대화 엔진·링크 열기), 알림 설정 열기(가짜 Push).

import 'dart:async';

import 'package:contact/src/config.dart';
import 'package:contact/src/core/clock.dart';
import 'package:contact/src/data/repos/settings_repo.dart';
import 'package:contact/src/features/pairing/pairing_scope.dart';
import 'package:contact/src/features/room/room_screen.dart';
import 'package:contact/src/features/safety/app_lock.dart';
import 'package:contact/src/features/safety/report_screen.dart';
import 'package:contact/src/features/safety/safety_service.dart';
import 'package:contact/src/features/settings/notifications_screen.dart';
import 'package:contact/src/features/settings/settings_scope.dart';
import 'package:contact/src/features/settings/settings_screen.dart';
import 'package:contact/src/l10n/app_localizations.dart';
import 'package:contact/src/platform/app_lock_auth.dart';
import 'package:contact/src/platform/push.dart';
import 'package:contact/src/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth/local_auth.dart';
import 'package:local_auth_android/local_auth_android.dart';
import 'package:provider/provider.dart';

import '../data/storage_helpers.dart';
import '../features/chat_fakes.dart';
import 'safety_fakes.dart';

Finder _k(String key) => find.byKey(ValueKey(key));

class _H {
  final ChatHarness chat = ChatHarness();
  final FakeSafety safety = FakeSafety();
  final FakeLinks links = FakeLinks();
  final FakeAppLockAuth auth = FakeAppLockAuth();
  final FakePush push = FakePush();
  String? supportEmail = 'help@example.com';
  bool withPush = true;
  AppLifecycleState? life = AppLifecycleState.resumed;
  late final AppLockController lock = AppLockController(
    auth: auth,
    lifecycle: () => life,
  );

  Future<void> show(
    WidgetTester tester,
    Widget home, {
    Locale locale = const Locale('en'),
    bool attach = true,
  }) async {
    addTearDown(lock.dispose);
    if (attach) lock.attach(safety.appLock);
    final settings = SettingsScope(
      safety: safety,
      webBase: 'https://contact.example/contact',
      deleteEverything: () async {},
      links: links,
      version: FakeVersion('1.0.0'),
      appLock: lock,
      supportEmail: supportEmail,
      openNotificationSettings: withPush ? push.openSettings : null,
    );
    await tester.pumpWidget(
      Provider<Clock>.value(
        value: chat.clock,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(),
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => AppLockCover(
            controller: lock,
            child: Provider<PairingScope?>.value(
              value: PairingScope(
                backend: chat.backend,
                plugins: chat.plugins.plugins,
              ),
              child: Provider<SettingsScope?>.value(
                value: settings,
                child: child,
              ),
            ),
          ),
          home: home,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
}

// 생명주기를 바꾼다(가짜 lifecycle 값과 관찰자 알림을 함께).
Future<void> _life(WidgetTester tester, _H h, AppLifecycleState s) async {
  h.life = s;
  h.lock.didChangeAppLifecycleState(s);
  await tester.pumpAndSettle();
}

// 화면보다 긴 줄은 가운데가 화면 밖이라 위쪽 끝을 누른다.
Future<void> _tapTop(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pump();
  await tester.tapAt(tester.getTopLeft(f) + const Offset(20, 20));
}

String _valueOf(WidgetTester tester, String key) =>
    tester.widget<Text>(_k('$key.value')).data!;

void main() {
  late _H h;
  setUp(() => h = _H());

  group('앱 잠금', () {
    testWidgets('app_lock_off_by_default', (tester) async {
      await h.show(tester, const SettingsScreen());
      await tester.ensureVisible(_k('settings.appLock'));
      expect(_valueOf(tester, 'settings.appLock'), 'Off');
      expect(find.text('App lock'), findsOneWidget);
      expect(_k('appLockCover'), findsNothing);
      expect(h.safety.appLock.on, isFalse);
      // 앞뒤로 다녀와도 꺼져 있으면 덮개·인증 없음.
      await _life(tester, h, AppLifecycleState.paused);
      await _life(tester, h, AppLifecycleState.resumed);
      expect(_k('appLockCover'), findsNothing);
      expect(h.auth.calls, 0);
    });

    testWidgets('app_lock_enable_requires_auth', (tester) async {
      await h.show(tester, const SettingsScreen());
      await tester.ensureVisible(_k('settings.appLock'));
      h.auth.answers.add(false);
      await tester.tap(_k('settings.appLock'));
      await tester.pumpAndSettle();
      expect(h.auth.calls, 1);
      expect(_valueOf(tester, 'settings.appLock'), 'Off', reason: '실패면 그대로');
      expect(h.safety.appLock.on, isFalse);
      await tester.tap(_k('settings.appLock'));
      await tester.pumpAndSettle();
      expect(h.auth.calls, 2);
      expect(_valueOf(tester, 'settings.appLock'), 'On');
      expect(h.safety.appLock.on, isTrue);
      expect(_k('appLockCover'), findsNothing, reason: '켜는 순간 잠그지 않음');
      expect(h.auth.lastTexts!.reason, isNotEmpty);
      // 끌 때는 인증 없이.
      await tester.tap(_k('settings.appLock'));
      await tester.pumpAndSettle();
      expect(h.auth.calls, 2);
      expect(_valueOf(tester, 'settings.appLock'), 'Off');
      expect(h.safety.appLock.on, isFalse);
    });

    testWidgets('app_lock_unavailable_shows_line', (tester) async {
      h.auth.available = false;
      await h.show(tester, const SettingsScreen());
      await tester.ensureVisible(_k('settings.appLock'));
      expect(_k('settings.appLock.unavailable'), findsOneWidget);
      expect(
        find.text('Set a screen lock on your phone first.'),
        findsOneWidget,
      );
      await tester.tap(_k('settings.appLock'));
      await tester.pumpAndSettle();
      expect(h.auth.calls, 0);
      expect(h.safety.appLock.on, isFalse);
    });

    testWidgets('app_lock_cold_start_locked', (tester) async {
      h.safety.appLock.on = true;
      h.auth.answers.add(true);
      await h.show(tester, const SettingsScreen());
      // 켜져 있으면 처음 보일 때 인증을 한 번 자동으로 띄우고, 성공하면 걷힌다.
      expect(h.auth.calls, 1);
      expect(_k('appLockCover'), findsNothing);
      expect(h.lock.locked, isFalse);
    });

    testWidgets('app_lock_requires_auth_on_resume', (tester) async {
      h.safety.appLock.on = true;
      await h.show(tester, const SettingsScreen());
      expect(h.auth.calls, 1);
      expect(_k('appLockCover'), findsNothing);
      // 뒤로 갔다(시간과 상관없이) 돌아오면 인증 한 번.
      await _life(tester, h, AppLifecycleState.inactive);
      await _life(tester, h, AppLifecycleState.hidden);
      await _life(tester, h, AppLifecycleState.paused);
      expect(_k('appLockCover'), findsOneWidget);
      expect(h.lock.locked, isTrue);
      await _life(tester, h, AppLifecycleState.hidden);
      await _life(tester, h, AppLifecycleState.inactive);
      expect(h.auth.calls, 1, reason: '아직 앞으로 오지 않음');
      await _life(tester, h, AppLifecycleState.resumed);
      expect(h.auth.calls, 2);
      expect(_k('appLockCover'), findsNothing);
    });

    testWidgets('app_lock_inactive_cover_without_auth', (tester) async {
      h.safety.appLock.on = true;
      await h.show(tester, const SettingsScreen());
      expect(h.auth.calls, 1);
      // 알림 센터·제어 센터: 덮개만, 버튼 없음. 바로 돌아오면 인증 없이 걷힘.
      await _life(tester, h, AppLifecycleState.inactive);
      expect(_k('appLockCover'), findsOneWidget);
      expect(_k('appLockCover.unlock'), findsNothing);
      expect(h.lock.covering, isTrue);
      await _life(tester, h, AppLifecycleState.resumed);
      expect(_k('appLockCover'), findsNothing);
      expect(h.auth.calls, 1);
    });

    testWidgets('app_lock_ignores_lifecycle_during_auth', (tester) async {
      h.safety.appLock.on = true;
      final gate = h.auth.gate = Completer<void>();
      await h.show(tester, const SettingsScreen());
      expect(h.auth.calls, 1);
      expect(h.lock.authenticating, isTrue);
      // 인증 창(Android 기기 암호 화면)이 앱을 paused 로 만들었다 돌아와도 다시 묻지 않는다.
      await _life(tester, h, AppLifecycleState.inactive);
      await _life(tester, h, AppLifecycleState.hidden);
      await _life(tester, h, AppLifecycleState.paused);
      await _life(tester, h, AppLifecycleState.hidden);
      await _life(tester, h, AppLifecycleState.inactive);
      await _life(tester, h, AppLifecycleState.resumed);
      gate.complete();
      await tester.pumpAndSettle();
      expect(h.auth.calls, 1);
      expect(h.lock.locked, isFalse);
      expect(_k('appLockCover'), findsNothing);
    });

    testWidgets('app_lock_failure_keeps_cover', (tester) async {
      h.safety.appLock.on = true;
      h.auth.answers.addAll([false]);
      await h.show(tester, const SettingsScreen());
      expect(h.auth.calls, 1);
      expect(_k('appLockCover'), findsOneWidget);
      expect(_k('appLockCover.unlock'), findsOneWidget);
      expect(find.text('Unlock'), findsOneWidget);
      // 아래 화면은 그리지 않고 누를 수도 없다.
      expect(find.text('Settings'), findsNothing);
      // 다시 돌아와도 자동으로 또 묻지 않는다(버튼으로만).
      await _life(tester, h, AppLifecycleState.inactive);
      await _life(tester, h, AppLifecycleState.resumed);
      expect(h.auth.calls, 1);
      h.auth.answers.add(false);
      await tester.tap(_k('appLockCover.unlock'));
      await tester.pumpAndSettle();
      expect(h.auth.calls, 2);
      expect(_k('appLockCover'), findsOneWidget);
      await tester.tap(_k('appLockCover.unlock'));
      await tester.pumpAndSettle();
      expect(h.auth.calls, 3);
      expect(_k('appLockCover'), findsNothing);
      expect(find.text('Settings'), findsOneWidget);
    });

    testWidgets('app_lock_keeps_screen_state_and_unfocuses', (tester) async {
      h.safety.appLock.on = true;
      final text = TextEditingController();
      addTearDown(text.dispose);
      await h.show(
        tester,
        Scaffold(
          body: TextField(key: const Key('field'), controller: text),
        ),
      );
      await tester.enterText(_k('field'), 'draft');
      expect(FocusManager.instance.primaryFocus?.context?.widget, isNotNull);
      await _life(tester, h, AppLifecycleState.inactive);
      await _life(tester, h, AppLifecycleState.hidden);
      expect(_k('appLockCover'), findsOneWidget);
      final focused = tester.widget<EditableText>(
        find.byType(EditableText, skipOffstage: false),
      );
      expect(focused.focusNode.hasFocus, isFalse, reason: '키보드를 내림');
      await _life(tester, h, AppLifecycleState.resumed);
      expect(_k('appLockCover'), findsNothing);
      expect(text.text, 'draft', reason: '쓰던 글이 남음');
    });

    testWidgets('app_lock_detach_resets (모두 지우기·처음부터 다시)', (tester) async {
      h.safety.appLock.on = true;
      h.auth.defaultAnswer = false;
      await h.show(tester, const SettingsScreen());
      expect(_k('appLockCover'), findsOneWidget);
      // 백엔드가 사라지면(모두 지우기) 덮개도 사라지고, 새 저장소(지워진 DB)는 꺼짐.
      h.lock.attach(null);
      await tester.pumpAndSettle();
      expect(_k('appLockCover'), findsNothing);
      expect(h.lock.enabled, isFalse);
      h.lock.attach(MemoryAppLockStore());
      await tester.pumpAndSettle();
      expect(_k('appLockCover'), findsNothing);
      expect(h.lock.enabled, isFalse);
    });

    testWidgets('app_lock_store_read_error_locks', (tester) async {
      await h.show(tester, const SettingsScreen(), attach: false);
      h.auth.defaultAnswer = false;
      h.lock.attach(_BrokenStore());
      await tester.pumpAndSettle();
      expect(h.lock.locked, isTrue, reason: '읽지 못하면 잠근 것으로');
      expect(_k('appLockCover'), findsOneWidget);
    });

    testWidgets('app_lock_texts_ko', (tester) async {
      h.safety.appLock.on = true;
      h.auth.answers.add(false);
      await h.show(tester, const SettingsScreen(), locale: const Locale('ko'));
      expect(find.text('잠금 풀기'), findsOneWidget);
      expect(h.auth.lastTexts!.androidTitle, 'CONNECT 잠금 풀기');
      expect(h.auth.lastTexts!.androidHint, '본인 확인');
      expect(h.auth.lastTexts!.androidCancel, '취소');
    });
  });

  test('app_lock_store_settings_row', () async {
    final env = await TestEnv.create();
    final r = await env.boot();
    final store = SettingsAppLockStore(r.storage);
    expect(await store.load(), isFalse, reason: '기본 꺼짐');
    await store.save(true);
    expect(await r.storage.settings.getString(SettingKeys.appLock), '1');
    expect(await store.load(), isTrue);
    await store.save(false);
    expect(
      await r.storage.settings.getString(SettingKeys.appLock),
      isNull,
      reason: '끄면 행을 지움',
    );
    await env.shutdown(r);
    await env.dispose();
  });

  group('신고', () {
    void room() {
      final c = h.chat.chat;
      c.addRoom(summary('r', 'Mia'), [
        c.msg('m1', body: 'first'),
        c.msg('m2', body: 'mine', fromMe: true),
        c.msg('m3', body: 'second'),
        c.msg('p1', kind: 'photo', body: ''),
        c.msg('old', body: 'short', ttl: 10),
      ]);
      h.safety.peers['r'] = const PeerInfo(
        roomId: 'r',
        contactId: 'c',
        name: 'Mia',
      );
    }

    testWidgets('report_only_selected_text', (tester) async {
      room();
      await h.show(tester, const RoomScreen(roomId: 'r'));
      await tester.tap(_k('room.contactMenu'));
      await tester.pumpAndSettle();
      expect(_k('contactMenu.report'), findsOneWidget);
      await tester.tap(_k('contactMenu.report'));
      await tester.pumpAndSettle();
      expect(find.byType(ReportScreen), findsOneWidget);
      expect(_k('report.notice'), findsOneWidget);
      // 상대가 보낸 글만(내 글·사진 없음).
      expect(_k('report.msg.m1'), findsOneWidget);
      expect(_k('report.msg.m3'), findsOneWidget);
      expect(_k('report.msg.m2'), findsNothing);
      expect(_k('report.msg.p1'), findsNothing);
      // 아무것도 고르지 않으면 버튼 꺼짐.
      await tester.tap(_k('report.send'));
      await tester.pumpAndSettle();
      expect(h.links.opened, isEmpty);
      await tester.tap(_k('report.msg.m3'));
      await tester.tap(_k('report.msg.old'));
      await tester.pump();
      // 고른 뒤 하나가 사라짐(만료) → 메일에 들어가지 않음.
      h.chat.clock.advance(const Duration(seconds: 11));
      await tester.tap(_k('report.send'));
      await tester.pumpAndSettle();
      expect(h.links.opened, hasLength(1));
      final uri = h.links.opened.single;
      expect(uri.scheme, 'mailto');
      expect(uri.path, 'help@example.com');
      final body = Uri.decodeComponent(uri.query.split('&body=').last);
      expect(body, 'Messages I received in CONNECT:\n\nsecond');
      expect(body, isNot(contains('Mia')), reason: '이름은 넣지 않음');
      expect(body, isNot(contains('first')));
      expect(uri.query, contains('subject=CONNECT%20report'));
      expect(find.byType(ReportScreen), findsNothing, reason: '열면 닫힘');
    });

    testWidgets('report_no_mail_app_line', (tester) async {
      room();
      h.links.ok = false;
      await h.show(
        tester,
        ReportScreen(
          roomId: 'r',
          chat: h.chat.chat,
          supportEmail: 'help@example.com',
          links: h.links,
        ),
      );
      await tester.tap(_k('report.msg.m1'));
      await tester.pump();
      await tester.tap(_k('report.send'));
      await tester.pumpAndSettle();
      // 까닭(앱 없음·넘기기 실패)을 알 수 없으므로 "열지 못했어요"(넓은 검정 1번).
      expect(find.text("Couldn't open an email app."), findsOneWidget);
      expect(find.byType(ReportScreen), findsOneWidget);
    });

    testWidgets('report_hidden_without_email', (tester) async {
      room();
      h.supportEmail = null;
      await h.show(tester, const RoomScreen(roomId: 'r'));
      await tester.tap(_k('room.contactMenu'));
      await tester.pumpAndSettle();
      expect(_k('contactMenu.block'), findsOneWidget);
      expect(_k('contactMenu.report'), findsNothing);
    });

    testWidgets('report_empty_and_ko', (tester) async {
      h.chat.chat.addRoom(summary('r', 'Mia'));
      await h.show(
        tester,
        ReportScreen(
          roomId: 'r',
          chat: h.chat.chat,
          supportEmail: 'help@example.com',
          links: h.links,
        ),
        locale: const Locale('ko'),
      );
      expect(find.text('신고'), findsOneWidget);
      expect(find.text('신고할 수 있는 받은 메시지가 없어요.'), findsOneWidget);
      expect(find.text('메일 쓰기'), findsOneWidget);
    });

    test('report_mail_uri_encodes', () {
      final u = reportMailUri(
        to: 'a@b.co',
        subject: 'x y',
        intro: 'i',
        texts: ['a&b=c', '한글 +'],
      );
      expect(u.toString(), startsWith('mailto:a@b.co?subject=x%20y&body='));
      final body = Uri.decodeComponent(u.query.split('&body=').last);
      // 글 사이에는 구분 줄(넓은 검정 12번 ②).
      expect(body, 'i\n\na&b=c\n\n---\n\n한글 +');
    });

    test('support_email_config', () {
      AppConfig cfg(String e) => parseAppConfig(
        server: 'https://contact.example',
        webBase: '',
        supportEmail: e,
        release: true,
      ).config!;
      expect(cfg('').supportEmail, isNull);
      expect(cfg('  help@example.com ').supportEmail, 'help@example.com');
      expect(cfg('not-an-email').supportEmail, isNull);
      expect(cfg('a@b').supportEmail, isNull);
      expect(cfg('a@b.co?cc=x@y.z').supportEmail, isNull);
      expect(cfg('a b@c.de').supportEmail, isNull);
      expect(cfg('first.last+tag@mail.example.org').supportEmail, isNotNull);
    });
  });

  // S11b 넓은 검정(docs/verification/reports/S11b-wide.md)에서 찾은 문제의 시험.
  group('넓은 검정 고침', () {
    // 문제 5: 실패한 뒤 진짜로 뒤로 갔다 오면 다시 한 번 자동으로 묻는다.
    testWidgets('app_lock_auto_prompt_again_after_background', (tester) async {
      h.safety.appLock.on = true;
      h.auth.answers.add(false);
      await h.show(tester, const SettingsScreen());
      expect(h.auth.calls, 1);
      expect(_k('appLockCover.unlock'), findsOneWidget);
      for (final st in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        await _life(tester, h, st);
      }
      expect(h.auth.calls, 2);
      expect(_k('appLockCover'), findsNothing);
    });

    // 문제 3 ①: 앱 잠금을 켠 뒤 휴대폰 화면 잠금을 끔 → 덮개에 한 줄, 화면 잠금을 다시 켜고 돌아오면 풀림.
    testWidgets('app_lock_no_device_lock_hint_and_way_out', (tester) async {
      h.safety.appLock.on = true;
      h.auth.available = false;
      h.auth.defaultAnswer = false;
      await h.show(tester, const SettingsScreen());
      expect(h.lock.locked, isTrue);
      expect(_k('appLockCover.unlock'), findsOneWidget);
      expect(_k('appLockCover.unavailable'), findsOneWidget);
      expect(
        find.text('Set a screen lock on your phone first.'),
        findsOneWidget,
      );
      // 휴대폰 설정에서 화면 잠금을 켜고 돌아옴 → 자동 인증 → 풀림.
      await _life(tester, h, AppLifecycleState.paused);
      h.auth.available = true;
      h.auth.defaultAnswer = true;
      await _life(tester, h, AppLifecycleState.resumed);
      expect(h.lock.locked, isFalse);
      expect(_k('appLockCover'), findsNothing);
    });

    // 문제 3: 화면 잠금이 있는데 취소만 했으면 한 줄을 보이지 않는다.
    testWidgets('app_lock_cancel_no_hint', (tester) async {
      h.safety.appLock.on = true;
      h.auth.answers.add(false);
      await h.show(tester, const SettingsScreen());
      expect(_k('appLockCover.unlock'), findsOneWidget);
      expect(_k('appLockCover.unavailable'), findsNothing);
    });

    // 문제 3 ②: 저장소를 읽지 못함 + 화면 잠금 없음 → 잠긴 채지만 왜인지·어떻게 풀지 한 줄.
    testWidgets('app_lock_read_error_without_device_lock_hint', (tester) async {
      await h.show(tester, const SettingsScreen(), attach: false);
      h.auth.available = false;
      h.auth.defaultAnswer = false;
      h.lock.attach(_BrokenStore());
      await tester.pumpAndSettle();
      expect(h.lock.locked, isTrue);
      expect(_k('appLockCover.unavailable'), findsOneWidget);
    });

    // 문제 4: 인증이 성공하는 순간 앱이 뒤로 감 → 풀지 않고, 늦게(잠시 뒤) 돌아오면 다시 묻는다.
    testWidgets('app_lock_success_while_backgrounded_stays_locked', (
      tester,
    ) async {
      h.safety.appLock.on = true;
      final gate = h.auth.gate = Completer<void>();
      await h.show(tester, const SettingsScreen());
      expect(h.lock.authenticating, isTrue);
      await _life(tester, h, AppLifecycleState.inactive);
      await _life(tester, h, AppLifecycleState.hidden);
      await _life(tester, h, AppLifecycleState.paused);
      h.auth.gate = null;
      gate.complete();
      await tester.pump();
      expect(h.lock.locked, isTrue, reason: '뒤에 있는 동안 풀지 않음');
      expect(_k('appLockCover'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await _life(tester, h, AppLifecycleState.hidden);
      await _life(tester, h, AppLifecycleState.inactive);
      expect(h.lock.locked, isTrue);
      await _life(tester, h, AppLifecycleState.resumed);
      expect(h.auth.calls, 2, reason: '늦게 돌아오면 다시 묻는다');
      expect(h.lock.locked, isFalse);
    });

    // 문제 4: Android 기기 암호 화면처럼 성공 결과가 앞으로 오기 직전에 오면, 곧 오는 resumed 에서 푼다(다시 묻지 않음).
    testWidgets('app_lock_success_then_quick_resume_unlocks', (tester) async {
      h.safety.appLock.on = true;
      final gate = h.auth.gate = Completer<void>();
      await h.show(tester, const SettingsScreen());
      await _life(tester, h, AppLifecycleState.inactive);
      await _life(tester, h, AppLifecycleState.hidden);
      await _life(tester, h, AppLifecycleState.paused);
      h.auth.gate = null;
      gate.complete();
      await tester.pump();
      expect(h.lock.locked, isTrue);
      expect(_k('appLockCover.unlock'), findsNothing, reason: '기다리는 동안 버튼 없음');
      await _life(tester, h, AppLifecycleState.hidden);
      await _life(tester, h, AppLifecycleState.inactive);
      await _life(tester, h, AppLifecycleState.resumed);
      expect(h.lock.locked, isFalse);
      expect(h.auth.calls, 1);
      expect(_k('appLockCover'), findsNothing);
    });

    // 문제 7: 잠긴 동안 Android 뒤로 버튼·뒤로 몸짓은 덮개가 받아 아래 화면이 닫히지 않는다.
    testWidgets('app_lock_back_button_does_not_pop_under_cover', (
      tester,
    ) async {
      await h.show(tester, const Scaffold(body: Text('root')));
      final nav = tester.state<NavigatorState>(
        find.byType(Navigator, skipOffstage: false).first,
      );
      unawaited(
        nav.push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('second')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      h.safety.appLock.on = true;
      h.auth.defaultAnswer = false;
      h.lock.attach(null);
      h.lock.attach(h.safety.appLock);
      await tester.pumpAndSettle();
      expect(h.lock.locked, isTrue);
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();
      expect(nav.canPop(), isTrue, reason: '아래 화면이 그대로');
      expect(
        h.lock.handleStartBackGesture(
          PredictiveBackEvent.fromMap(const <String?, Object?>{
            'touchOffset': <double>[0, 0],
            'progress': 0.0,
            'swipeEdge': 0,
          }),
        ),
        isTrue,
      );
      // 풀면 뒤로 버튼이 다시 아래 화면으로 간다.
      h.auth.defaultAnswer = true;
      await tester.tap(_k('appLockCover.unlock'));
      await tester.pumpAndSettle();
      expect(await h.lock.didPopRoute(), isFalse);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(nav.canPop(), isFalse);
    });

    // 문제 2: Android 인증 창 부제(signInHint)도 arb 글로 넘긴다(영어 기본값 "Verify identity" 가 아니게).
    test('app_lock_android_messages_localized', () async {
      final spy = _SpyLocalAuth();
      final ok = await LocalAuthAppLock(auth: spy).authenticate(
        const AppLockTexts(
          reason: 'r',
          androidTitle: 't',
          androidHint: 'h',
          androidCancel: 'c',
        ),
      );
      expect(ok, isTrue);
      expect(spy.reason, 'r');
      final android = spy.messages!.whereType<AndroidAuthMessages>().single;
      expect(android.signInTitle, 't');
      expect(android.signInHint, 'h');
      expect(android.cancelButton, 'c');
      expect(android.args['biometricHint'], 'h');
    });

    // 문제 1: 메일 한 통에 너무 길면 메일 앱을 부르지 않고 작은 한 줄, 버튼 꺼짐.
    testWidgets('report_too_long_notice', (tester) async {
      // 가장 긴 글 두 줄이 한 화면에 다 들어오게 크게.
      tester.view.physicalSize = const Size(3000, 12000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final c = h.chat.chat;
      final long = '가' * 4000;
      c.addRoom(summary('r', 'Mia'), [
        c.msg('a', body: long),
        c.msg('b', body: long),
      ]);
      await h.show(
        tester,
        ReportScreen(
          roomId: 'r',
          chat: c,
          supportEmail: 'help@example.com',
          links: h.links,
        ),
      );
      // 가장 긴 한국어 글 하나는 늘 들어간다.
      await _tapTop(tester, _k('report.msg.a'));
      await tester.pump();
      expect(_k('report.tooLong'), findsNothing);
      await _tapTop(tester, _k('report.msg.b'));
      await tester.pump();
      expect(_k('report.tooLong'), findsOneWidget);
      expect(
        find.text('Too long for one email. Pick fewer messages.'),
        findsOneWidget,
      );
      await tester.tap(_k('report.send'));
      await tester.pumpAndSettle();
      expect(h.links.opened, isEmpty, reason: '메일 앱을 부르지 않음');
      expect(find.text("Couldn't open an email app."), findsNothing);
      // 하나를 빼면 다시 보낼 수 있다.
      await _tapTop(tester, _k('report.msg.b'));
      await tester.pump();
      expect(_k('report.tooLong'), findsNothing);
      await tester.tap(_k('report.send'));
      await tester.pumpAndSettle();
      expect(h.links.opened, hasLength(1));
      expect(
        h.links.opened.single.toString().length,
        lessThanOrEqualTo(reportMailMaxChars),
      );
    });

    test('report_mail_limit_bounds', () {
      final one = reportMailUri(
        to: 'help@example.com',
        subject: 'CONNECT 신고',
        intro: 'CONNECT에서 받은 메시지:',
        texts: ['가' * 4000],
      );
      expect(one.toString().length, lessThan(reportMailMaxChars));
      // Android 앱 사이 넘기기(글자당 2바이트)가 0.5MB 보다 넉넉히 작다.
      expect(reportMailMaxChars * 2, lessThan(256 * 1024));
    });

    // 문제 6: 신고 화면의 글은 대화 엔진 알림이 없어도 제 시간에 사라진다.
    testWidgets('report_drops_expired_on_time', (tester) async {
      final c = h.chat.chat;
      c.addRoom(summary('r', 'Mia'), [
        c.msg('old', body: 'short-lived', ttl: 10),
        c.msg('m', body: 'stays'),
      ]);
      await h.show(
        tester,
        ReportScreen(
          roomId: 'r',
          chat: c,
          supportEmail: 'help@example.com',
          links: h.links,
        ),
      );
      await tester.tap(_k('report.msg.old'));
      await tester.pump();
      expect(find.text('short-lived'), findsOneWidget);
      h.chat.clock.advance(const Duration(seconds: 10));
      await tester.pump(const Duration(seconds: 10));
      await tester.pump();
      expect(find.text('short-lived'), findsNothing);
      expect(find.text('stays'), findsOneWidget);
      // 고른 것도 빠져서 버튼이 꺼진다.
      await tester.tap(_k('report.send'));
      await tester.pumpAndSettle();
      expect(h.links.opened, isEmpty);
    });
  });

  group('알림 설정 열기', () {
    testWidgets('open_settings_calls_channel', (tester) async {
      await h.show(tester, const NotificationsScreen());
      expect(find.text('Open Settings'), findsOneWidget);
      await tester.tap(_k('notifications.openSettings'));
      await tester.pumpAndSettle();
      expect(h.push.settingsOpens, 1);
      expect(find.text("Couldn't open Settings."), findsNothing);
    });

    testWidgets('open_settings_failure_line', (tester) async {
      h.push.settingsOpenResult = false;
      await h.show(tester, const NotificationsScreen());
      await tester.tap(_k('notifications.openSettings'));
      await tester.pumpAndSettle();
      expect(find.text("Couldn't open Settings."), findsOneWidget);
    });

    testWidgets('open_settings_hidden_without_push', (tester) async {
      h.withPush = false;
      await h.show(tester, const NotificationsScreen());
      expect(_k('notifications.openSettings'), findsNothing);
    });
  });
}

class _BrokenStore implements AppLockStore {
  @override
  Future<bool> load() async => throw StateError('읽기 실패');

  @override
  Future<void> save(bool on) async => throw StateError('쓰기 실패');
}

/// 실제 local_auth 대신 넘긴 글을 받아 두는 것.
class _SpyLocalAuth extends LocalAuthentication {
  String? reason;
  Iterable<AuthMessages>? messages;

  @override
  Future<bool> authenticate({
    required String localizedReason,
    Iterable<AuthMessages> authMessages = const <AuthMessages>[],
    bool biometricOnly = false,
    bool sensitiveTransaction = true,
    bool persistAcrossBackgrounding = false,
  }) async {
    reason = localizedReason;
    messages = authMessages;
    return true;
  }
}
