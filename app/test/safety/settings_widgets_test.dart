// 설정·안전 화면(S11a) 위젯 시험: 가짜 SafetyService·링크 열기·앱 판 + S6b 가짜 대화 엔진.

import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/crypto/safety_number.dart';
import 'package:contact/src/data/renamed.dart';
import 'package:contact/src/features/chats/chats_screen.dart';
import 'package:contact/src/features/pairing/pairing_scope.dart';
import 'package:contact/src/features/room/chat_service.dart';
import 'package:contact/src/features/room/room_screen.dart';
import 'package:contact/src/features/safety/blocked_list_screen.dart';
import 'package:contact/src/features/safety/safety_number_screen.dart';
import 'package:contact/src/features/safety/safety_service.dart';
import 'package:contact/src/features/settings/how_to_screen.dart';
import 'package:contact/src/features/settings/name_edit_screen.dart';
import 'package:contact/src/features/settings/notifications_screen.dart';
import 'package:contact/src/features/settings/settings_scope.dart';
import 'package:contact/src/features/settings/settings_screen.dart';
import 'package:contact/src/l10n/app_localizations.dart';
import 'package:contact/src/core/clock.dart';
import 'package:contact/src/ui/theme.dart';
import 'package:contact/src/ui/widgets/back_button_plain.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import '../features/chat_fakes.dart';
import 'safety_fakes.dart';

Finder _k(String key) => find.byKey(ValueKey(key));

class _H {
  final ChatHarness chat = ChatHarness();
  final FakeSafety safety = FakeSafety();
  final FakeLinks links = FakeLinks();
  String? version = '1.0.0';
  int deletes = 0;
  bool withSettings = true;

  Future<void> show(
    WidgetTester tester,
    Widget home, {
    Locale locale = const Locale('en'),
  }) async {
    final settings = SettingsScope(
      safety: safety,
      webBase: 'https://contact.example/contact',
      deleteEverything: () async => deletes++,
      links: links,
      version: FakeVersion(version),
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
          builder: (context, child) => Provider<PairingScope?>.value(
            value: PairingScope(
              backend: chat.backend,
              plugins: chat.plugins.plugins,
            ),
            child: Provider<SettingsScope?>.value(
              value: withSettings ? settings : null,
              child: child,
            ),
          ),
          home: home,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
}

String _valueOf(WidgetTester tester, String key) =>
    tester.widget<Text>(_k('$key.value')).data!;

void main() {
  late _H h;
  setUp(() => h = _H());

  testWidgets('settings_rows_match_design_en_ko', (tester) async {
    h.safety.blockedPeople.add(
      const BlockedPerson(contactId: 'c1', name: 'Sam'),
    );
    await h.show(tester, const SettingsScreen());
    expect(find.text('Settings'), findsOneWidget);
    for (final t in [
      'You',
      'Name',
      'Default timer',
      'Safety',
      'Blocked',
      'Notifications',
      'Help',
      'How to use CONNECT',
      'Privacy Policy',
      'Delete everything',
    ]) {
      expect(find.text(t), findsOneWidget, reason: t);
    }
    expect(_valueOf(tester, 'settings.name'), 'Alex');
    expect(_valueOf(tester, 'settings.defaultTimer'), '24 hours');
    expect(_valueOf(tester, 'settings.blocked'), '1');
    expect(_valueOf(tester, 'settings.notifications'), 'Hide content');
    // 순서: 디자인 그대로(나 → 안전 → 도움), (제안) 모두 지우기는 맨 아래.
    double y(String t) => tester.getTopLeft(find.text(t)).dy;
    expect(y('Name') < y('Default timer'), isTrue);
    expect(y('Default timer') < y('Blocked'), isTrue);
    expect(y('Blocked') < y('Notifications'), isTrue);
    expect(y('Notifications') < y('How to use CONNECT'), isTrue);
    expect(y('How to use CONNECT') < y('Privacy Policy'), isTrue);
    expect(y('Privacy Policy') < y('Delete everything'), isTrue);
    await tester.scrollUntilVisible(_k('settings.footer'), 200);
    expect(find.text('CONNECT 1.0.0 · geung'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    h = _H()..version = null;
    h.safety.name = '지윤';
    await h.show(tester, const SettingsScreen(), locale: const Locale('ko'));
    for (final t in [
      '설정',
      '나',
      '내 이름',
      '새 대화 기본 시간',
      '안전',
      '차단한 사람',
      '알림',
      '도움',
      'CONNECT 사용법',
      '개인정보 처리방침',
      '모두 지우기',
    ]) {
      expect(find.text(t), findsOneWidget, reason: t);
    }
    expect(_valueOf(tester, 'settings.name'), '지윤');
    expect(_valueOf(tester, 'settings.defaultTimer'), '24시간');
    expect(_valueOf(tester, 'settings.blocked'), '0명');
    expect(_valueOf(tester, 'settings.notifications'), '내용 숨김');
    await tester.scrollUntilVisible(_k('settings.footer'), 200);
    expect(find.text('CONNECT · geung'), findsOneWidget, reason: '판을 못 읽음');
  });

  testWidgets('settings_gear_opens_settings', (tester) async {
    await h.show(tester, const ChatsScreen());
    expect(_k('chats.settings'), findsOneWidget);
    await tester.tap(_k('chats.settings'));
    await tester.pumpAndSettle();
    expect(_k('settings.title'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    h = _H()..withSettings = false;
    await h.show(tester, const ChatsScreen());
    expect(_k('chats.settings'), findsNothing, reason: '설정 기능이 없으면 숨김');
  });

  testWidgets('settings_rows_open_screens', (tester) async {
    await h.show(tester, const SettingsScreen());
    await tester.tap(_k('settings.defaultTimer'));
    await tester.pumpAndSettle();
    await tester.tap(_k('defaultTimer.option.3600'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButtonPlain).last);
    await tester.pumpAndSettle();
    expect(
      _valueOf(tester, 'settings.defaultTimer'),
      '1 hour',
      reason: '돌아오면 다시 읽음',
    );

    await tester.tap(_k('settings.notifications'));
    await tester.pumpAndSettle();
    expect(find.byType(NotificationsScreen), findsOneWidget);
    expect(find.textContaining('New message'), findsOneWidget);
    await tester.tap(find.byType(BackButtonPlain).last);
    await tester.pumpAndSettle();

    await tester.tap(_k('settings.howTo'));
    await tester.pumpAndSettle();
    expect(find.byType(HowToScreen), findsOneWidget);
    expect(_k('howTo.p4'), findsOneWidget, reason: '카메라 안내까지 다섯 문단');
    await tester.tap(find.byType(BackButtonPlain).last);
    await tester.pumpAndSettle();

    await tester.tap(_k('settings.blocked'));
    await tester.pumpAndSettle();
    expect(find.byType(BlockedListScreen), findsOneWidget);
  });

  testWidgets('privacy_link_opens_web_base', (tester) async {
    await h.show(tester, const SettingsScreen());
    await tester.tap(_k('settings.privacy'));
    await tester.pumpAndSettle();
    expect(
      h.links.opened.single.toString(),
      'https://contact.example/contact/privacy.html',
    );
    expect(_k('notice.line'), findsNothing);
    h.links.ok = false;
    await tester.tap(_k('settings.privacy'));
    await tester.pump();
    expect(find.text("Couldn't open the page."), findsOneWidget);
  });

  testWidgets('name_edit_saves_and_returns', (tester) async {
    await h.show(tester, const SettingsScreen());
    await tester.tap(_k('settings.name'));
    await tester.pumpAndSettle();
    expect(find.byType(NameEditScreen), findsOneWidget);
    Widget button() => tester.widget(_k('nameEdit.save'));
    expect((button() as dynamic).onPressed, isNull, reason: '같은 이름이면 꺼짐');
    await tester.enterText(_k('nameEdit.field'), '   ');
    await tester.pump();
    expect((button() as dynamic).onPressed, isNull, reason: '빈 이름');
    await tester.enterText(_k('nameEdit.field'), 'Alexa');
    await tester.pump();
    expect((button() as dynamic).onPressed, isNotNull);
    h.safety.nameResult = NameChangeResult.failed;
    await tester.tap(_k('nameEdit.save'));
    await tester.pumpAndSettle();
    expect(find.text("Couldn't save. Try again."), findsOneWidget);
    h.safety.nameResult = NameChangeResult.saved;
    await tester.tap(_k('nameEdit.save'));
    await tester.pumpAndSettle();
    expect(find.byType(NameEditScreen), findsNothing, reason: '저장하면 돌아감');
    expect(_valueOf(tester, 'settings.name'), 'Alexa');
  });

  testWidgets('blocked_list_unblock', (tester) async {
    h.safety.blockedPeople.addAll(const [
      BlockedPerson(contactId: 'c1', name: 'Sam'),
      BlockedPerson(contactId: 'c2', name: 'Dee'),
    ]);
    await h.show(tester, const BlockedListScreen());
    expect(find.text('Sam'), findsOneWidget);
    await tester.tap(_k('blocked.unblock.c1'));
    await tester.pumpAndSettle();
    expect(h.safety.calls, ['unblock:c1']);
    expect(find.text('Sam'), findsNothing);
    h.safety.unblockOk = false;
    await tester.tap(_k('blocked.unblock.c2'));
    await tester.pump();
    expect(find.text("Couldn't save. Try again."), findsOneWidget);
    h.safety.unblockOk = true;
    await tester.pumpAndSettle(const Duration(seconds: 4));
    await tester.tap(_k('blocked.unblock.c2'));
    await tester.pumpAndSettle();
    expect(_k('blocked.empty'), findsOneWidget);
  });

  testWidgets('room_name_opens_contact_menu_and_safety_number', (tester) async {
    h.chat.chat.addRoom(summary('r', 'Mia'));
    h.safety.peers['r'] = const PeerInfo(
      roomId: 'r',
      contactId: 'c',
      name: 'Mia',
    );
    await h.show(tester, const RoomScreen(roomId: 'r'));
    await tester.tap(_k('room.contactMenu'));
    await tester.pumpAndSettle();
    expect(_k('contactMenu.safetyNumber'), findsOneWidget);
    expect(_k('contactMenu.block'), findsOneWidget);
    await tester.tap(_k('contactMenu.safetyNumber'));
    await tester.pumpAndSettle();
    for (var i = 0; i < 12; i++) {
      expect(
        tester.widget<Text>(_k('safety.group.$i')).data,
        h.safety.groups![i],
      );
    }
    expect(find.textContaining("Mia's phone"), findsOneWidget);
  });

  // S11 명세 이름. S2 엔진이 만든 60자리가 화면에 순서대로, 큰 글자·좁은 화면에서도 잘리지 않고 모두 보인다
  // (S11a 넓은 검정 5번). 두 기기가 같은 숫자인지는 엔진 시험 safety_number_matches_s2 가 본다.
  for (final (size, scale) in [
    (const Size(360, 740), 1.0),
    (const Size(360, 740), 1.3),
    (const Size(320, 640), 1.6),
    (const Size(320, 640), 2.0),
    (const Size(320, 640), 3.2),
  ]) {
    testWidgets(
      'safety_number_screen_matches_s2 ${size.width.toInt()}dp x$scale',
      (tester) async {
        final digits = (await tester.runAsync(() async {
          final a = await IdentityKeys.generate();
          final b = await IdentityKeys.generate();
          try {
            return await safetyNumber(a.public, b.public);
          } finally {
            a.destroy();
            b.destroy();
          }
        }))!;
        h.safety.groups = safetyNumberGroups(digits);
        h.safety.peers['r'] = const PeerInfo(
          roomId: 'r',
          contactId: 'c',
          name: 'Mia',
        );
        tester.view.physicalSize = size * 3;
        tester.view.devicePixelRatio = 3;
        addTearDown(tester.view.reset);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await h.show(
          tester,
          SafetyNumberScreen(safety: h.safety, roomId: 'r', peerName: 'Mia'),
        );
        expect(tester.takeException(), isNull, reason: '넘침 없음');
        final shown = StringBuffer();
        Rect? prev;
        for (var i = 0; i < 12; i++) {
          final f = _k('safety.group.$i');
          await tester.ensureVisible(f);
          final t = tester.widget<Text>(f);
          shown.write(t.data);
          final r = tester.getRect(f);
          expect(r.left, greaterThanOrEqualTo(0), reason: '묶음 $i 왼쪽');
          expect(r.right, lessThanOrEqualTo(size.width), reason: '묶음 $i 오른쪽');
          if (prev != null) {
            // 읽는 순서: 같은 줄이면 오른쪽, 아니면 아래 줄.
            expect(
              r.top > prev.top + 1 ||
                  (r.top - prev.top).abs() < 1 && r.left > prev.left,
              isTrue,
              reason: '묶음 $i 순서',
            );
          }
          prev = r;
        }
        expect(shown.toString(), digits);
      },
    );
  }

  testWidgets('peer_renamed_line_in_room_and_list (S11a 넓은 검정 6번, (제안))', (
    tester,
  ) async {
    final m = h.chat.chat.msg('n1', kind: renamedKind);
    h.chat.chat.addRoom(
      summary(
        'r',
        'Mina',
        lastKind: renamedKind,
        lastSortAt: m.sortAt,
        earliestExpiresAt: m.expiresAt,
      ),
      [
        ChatMessage(
          id: m.id,
          fromMe: false,
          kind: renamedKind,
          sortAt: m.sortAt,
          createdAt: m.createdAt,
          expiresAt: m.expiresAt,
          ttl: m.ttl,
          status: m.status,
          renamedFrom: 'Mia',
          renamedTo: 'Mina',
        ),
      ],
    );
    await h.show(tester, const ChatsScreen());
    expect(find.text('Name changed'), findsOneWidget, reason: '목록 미리보기');
    await h.show(tester, const RoomScreen(roomId: 'r'));
    expect(_k('room.renamed.n1'), findsOneWidget);
    expect(find.text('Mia changed their name to Mina'), findsOneWidget);
    // 말풍선이 아니다(누를 것 없음, 가운데 회색 한 줄).
    expect(_k('room.msg.n1'), findsNothing);
    await h.show(
      tester,
      const RoomScreen(roomId: 'r'),
      locale: const Locale('ko'),
    );
    expect(find.text('Mia 님이 이름을 Mina(으)로 바꿨어요'), findsOneWidget);
  });

  testWidgets('block_from_room_confirms_and_leaves', (tester) async {
    h.chat.chat.addRoom(summary('r', 'Mia'));
    h.safety.peers['r'] = const PeerInfo(
      roomId: 'r',
      contactId: 'c',
      name: 'Mia',
    );
    await h.show(tester, const ChatsScreen());
    await tester.tap(find.text('Mia'));
    await tester.pumpAndSettle();
    expect(find.byType(RoomScreen), findsOneWidget);
    await tester.tap(_k('room.contactMenu'));
    await tester.pumpAndSettle();
    await tester.tap(_k('contactMenu.block'));
    await tester.pumpAndSettle();
    expect(find.text('Block Mia?'), findsOneWidget);
    await tester.tap(_k('block.cancel'));
    await tester.pumpAndSettle();
    expect(h.safety.calls, isEmpty, reason: '취소하면 아무것도 안 함');
    await tester.tap(_k('room.contactMenu'));
    await tester.pumpAndSettle();
    await tester.tap(_k('contactMenu.block'));
    await tester.pumpAndSettle();
    await tester.tap(_k('block.ok'));
    await tester.pumpAndSettle();
    expect(h.safety.calls, ['block:r']);
    expect(find.byType(RoomScreen), findsNothing, reason: '대화 목록으로');
  });

  testWidgets('delete_all_confirms_then_pops_to_root', (tester) async {
    await h.show(tester, const ChatsScreen());
    await tester.tap(_k('chats.settings'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(_k('settings.deleteAll'));
    await tester.tap(_k('settings.deleteAll'));
    await tester.pumpAndSettle();
    expect(find.text('Delete everything?'), findsOneWidget);
    await tester.tap(_k('deleteAll.cancel'));
    await tester.pumpAndSettle();
    expect(h.deletes, 0);
    await tester.tap(_k('settings.deleteAll'));
    await tester.pumpAndSettle();
    await tester.tap(_k('deleteAll.ok'));
    await tester.pumpAndSettle();
    expect(h.deletes, 1);
    expect(find.byType(SettingsScreen), findsNothing);
  });

  testWidgets('safety_screens_ko', (tester) async {
    await h.show(
      tester,
      const NotificationsScreen(),
      locale: const Locale('ko'),
    );
    expect(find.text('알림'), findsOneWidget);
    expect(find.textContaining('새 메시지'), findsOneWidget);
    await h.show(tester, const HowToScreen(), locale: const Locale('ko'));
    expect(find.text('CONNECT 사용법'), findsOneWidget);
    expect(find.textContaining('친구 목록도 사라지니'), findsOneWidget);
  });
}
