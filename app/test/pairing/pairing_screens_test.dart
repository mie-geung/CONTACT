// 친구 연결 화면(S5) 시험: 화면 4(QR·초대 링크), (제안) QR 찍기, I2 초대 이름 화면, I3 연결 확인, I4 빈 방,
// 대화 목록 +. 백엔드·카메라·공유 창·앱 링크는 가짜(screen_fakes.dart).

import 'dart:async';

import 'package:contact/src/core/clock.dart';
import 'package:contact/src/crypto/card.dart';
import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/crypto/primitives.dart';
import 'package:contact/src/data/repos/identity_repo.dart';
import 'package:contact/src/features/chats/chats_screen.dart';
import 'package:contact/src/features/pairing/connect_confirm_screen.dart';
import 'package:contact/src/features/pairing/pair_screen.dart';
import 'package:contact/src/features/pairing/pairing_service.dart';
import 'package:contact/src/features/pairing/scan_screen.dart';
import 'package:contact/src/features/room/room_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../onboarding/fakes.dart';
import 'screen_fakes.dart';

const _web = 'https://contact.example/contact';

Finder _k(String k) => find.byKey(Key(k));

String _textOf(WidgetTester t, String key) =>
    (t.widget<Text>(_k(key))).data ?? '';

void main() {
  late TestCard qrCard;
  late TestCard inviteCard;
  late TestCard weekCard;

  setUpAll(() async {
    qrCard = await makeTestCard(kind: CardKind.qr, name: 'Jiwoo');
    inviteCard = await makeTestCard(kind: CardKind.invite, name: '서연');
    weekCard = await makeTestCard(
      kind: CardKind.invite,
      name: 'Alex',
      ttl: 604800,
    );
  });

  late FakeClock clock;
  late FakeBackend backend;
  late FakePlugins plugins;

  setUp(() {
    clock = FakeClock(DateTime.utc(2026, 12, 21, 9));
    backend = FakeBackend(clock: clock);
    plugins = FakePlugins();
  });

  Future<void> show(
    WidgetTester tester,
    Widget home, {
    Locale locale = const Locale('en'),
  }) async {
    await tester.pumpWidget(
      pairingApp(
        home: home,
        backend: backend,
        plugins: plugins,
        clock: clock,
        locale: locale,
      ),
    );
    await tester.pumpAndSettle();
  }

  // ------------------------------------------------------------ 화면 4

  group('화면 4', () {
    testWidgets('pair_screen_shows_qr_and_name', (tester) async {
      await show(tester, const PairScreen());
      expect(_k('pair.title'), findsOneWidget);
      expect(_k('pair.qr.opk1'), findsOneWidget);
      expect(_textOf(tester, 'pair.name'), 'Mina');
      expect(find.text('Scan friend\'s QR'), findsWidgets);
    });

    testWidgets('qr_drawn_after_opk_saved', (tester) async {
      final gate = backend.qrGate = Completer<void>();
      await show(tester, const PairScreen());
      expect(backend.qrCalls, 1);
      expect(find.byKey(const Key('pair.qr.opk1')), findsNothing);
      gate.complete();
      await tester.pumpAndSettle();
      expect(_k('pair.qr.opk1'), findsOneWidget);
    });

    testWidgets('qr_failure_shows_line', (tester) async {
      backend.qrFails = true;
      await show(tester, const PairScreen());
      expect(_textOf(tester, 'pair.qrError'), isNotEmpty);
    });

    testWidgets('qr_refreshes_after_30_min', (tester) async {
      await show(tester, const PairScreen());
      expect(_k('pair.qr.opk1'), findsOneWidget);
      await tester.pump(const Duration(minutes: 29));
      expect(backend.qrCalls, 1);
      await tester.pump(const Duration(minutes: 1, seconds: 1));
      await tester.pumpAndSettle();
      expect(backend.qrCalls, 2);
      expect(_k('pair.qr.opk2'), findsOneWidget);
      // 화면을 닫으면 타이머도 멈춘다.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(hours: 2));
      expect(backend.qrCalls, 2);
    });

    // S5 넓은 검정 6번: 기기 시계를 되감아 앱 시계(저장소)가 하루 앞서 있어도 30분 뒤 새 QR.
    testWidgets('qr_refreshes_after_30_min_even_if_app_clock_ahead', (
      tester,
    ) async {
      backend = FakeBackend(clock: FakeClock(DateTime.utc(2026, 12, 22, 9)));
      await show(tester, const PairScreen());
      expect(_k('pair.qr.opk1'), findsOneWidget);
      await tester.pump(const Duration(minutes: 30, seconds: 1));
      await tester.pumpAndSettle();
      expect(backend.qrCalls, 2);
      expect(_k('pair.qr.opk2'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('qr_refreshes_when_used', (tester) async {
      backend.addRoom(const RoomSummary(id: 'r1', name: 'Jiwoo', ttl: 86400));
      await show(tester, const PairScreen());
      // 다른 opk 로 생긴 연결은 무시.
      backend.emit(
        const RoomChange(roomId: 'r1', opkId: 'other', connected: true),
      );
      await tester.pumpAndSettle();
      expect(backend.qrCalls, 1);
      expect(find.byType(RoomScreen), findsNothing);
      backend.emit(
        const RoomChange(roomId: 'r1', opkId: 'opk1', connected: true),
      );
      await tester.pumpAndSettle();
      expect(backend.qrCalls, 2);
      expect(find.byType(RoomScreen), findsOneWidget);
      expect(_textOf(tester, 'room.name'), 'Jiwoo');
    });

    testWidgets('invite_link_shared_only_after_server_ok', (tester) async {
      final gate = backend.inviteGate = Completer<void>();
      await show(tester, const PairScreen());
      await tester.tap(_k('pair.invite'));
      await tester.pump();
      expect(backend.inviteCalls, 1);
      expect(plugins.share.shared, isEmpty);
      // 처리 중 두 번째 누름은 무시.
      await tester.tap(_k('pair.invite'));
      await tester.pump();
      expect(backend.inviteCalls, 1);
      gate.complete();
      await tester.pumpAndSettle();
      expect(plugins.share.shared, [backend.inviteLink]);
      expect(_textOf(tester, 'pair.error'), isEmpty);
    });

    testWidgets('invite_error_shows_line_no_share', (tester) async {
      backend.inviteError = const PairingException(PairingError.network);
      await show(tester, const PairScreen());
      await tester.tap(_k('pair.invite'));
      await tester.pumpAndSettle();
      expect(plugins.share.shared, isEmpty);
      expect(_textOf(tester, 'pair.error'), isNotEmpty);
    });

    testWidgets('chats_plus_opens_pair_screen', (tester) async {
      backend.addRoom(const RoomSummary(id: 'r9', name: 'Bo', ttl: 3600));
      await show(tester, const ChatsScreen());
      expect(_k('chats.room.r9'), findsOneWidget);
      await tester.tap(_k('chats.add'));
      await tester.pumpAndSettle();
      expect(find.byType(PairScreen), findsOneWidget);
    });

    testWidgets('chats_list_updates_on_new_room', (tester) async {
      await show(tester, const ChatsScreen());
      expect(_k('chats.room.r2'), findsNothing);
      backend.addRoom(const RoomSummary(id: 'r2', name: 'Bo', ttl: 3600));
      backend.emit(const RoomChange(roomId: 'r2', connected: true));
      await tester.pumpAndSettle();
      expect(_k('chats.room.r2'), findsOneWidget);
      await tester.tap(_k('chats.room.r2'));
      await tester.pumpAndSettle();
      expect(find.byType(RoomScreen), findsOneWidget);
    });
  });

  // ------------------------------------------------------------ QR 찍기 (제안)

  group('QR 찍기', () {
    testWidgets('scan_invalid_code_message', (tester) async {
      await show(tester, const ScanScreen());
      final hint = _textOf(tester, 'scan.line');
      plugins.scanner.scan('hello');
      await tester.pumpAndSettle();
      expect(_textOf(tester, 'scan.line'), isNot(hint));
      expect(backend.connects, 0);
      // 다시 찍을 수 있다.
      plugins.scanner.scan('again');
      await tester.pumpAndSettle();
      expect(backend.checked, ['hello', 'again']);
    });

    testWidgets('own_card_ignored', (tester) async {
      backend.onCheck = (_) => const CardOwn();
      await show(tester, const ScanScreen(), locale: const Locale('ko'));
      plugins.scanner.scan(qrCard.link(_web));
      await tester.pumpAndSettle();
      expect(backend.connects, 0);
      expect(find.byType(ScanScreen), findsOneWidget);
      expect(_textOf(tester, 'scan.line'), contains('내'));
    });

    testWidgets('known_friend_card_opens_room_without_hello', (tester) async {
      backend.addRoom(const RoomSummary(id: 'old', name: 'Jiwoo', ttl: 3600));
      backend.onCheck = (_) => const CardKnownFriend('old');
      await show(tester, const ScanScreen());
      plugins.scanner.scan(qrCard.link(_web));
      await tester.pumpAndSettle();
      expect(backend.connects, 0);
      expect(find.byType(RoomScreen), findsOneWidget);
      expect(find.byType(ScanScreen), findsNothing);
    });

    testWidgets('qr_card_connects_right_away', (tester) async {
      backend.onCheck = (_) => CardFresh(qrCard.card);
      await show(tester, const ScanScreen());
      plugins.scanner.scan(qrCard.link(_web));
      await tester.pumpAndSettle();
      expect(backend.connects, 1);
      expect(find.byType(ConnectConfirmScreen), findsNothing);
      expect(_textOf(tester, 'room.name'), 'Jiwoo');
    });

    testWidgets('scanned_invite_card_asks_confirm', (tester) async {
      backend.onCheck = (_) => CardFresh(inviteCard.card);
      await show(tester, const ScanScreen());
      plugins.scanner.scan(inviteCard.link(_web));
      await tester.pumpAndSettle();
      expect(backend.connects, 0);
      expect(find.byType(ConnectConfirmScreen), findsOneWidget);
    });

    testWidgets('scan_one_code_at_a_time', (tester) async {
      final gate = backend.connectGate = Completer<void>();
      backend.onCheck = (_) => CardFresh(qrCard.card);
      await show(tester, const ScanScreen());
      plugins.scanner.scan(qrCard.link(_web));
      plugins.scanner.scan(qrCard.link(_web));
      await tester.pump();
      plugins.scanner.scan('third');
      await tester.pump();
      expect(backend.checked, hasLength(1));
      expect(backend.connects, 1);
      gate.complete();
      await tester.pumpAndSettle();
      expect(backend.connects, 1);
      expect(find.byType(RoomScreen), findsOneWidget);
    });

    testWidgets('scan_link_used_shows_line', (tester) async {
      backend.onCheck = (_) => CardFresh(qrCard.card);
      backend.connectError = const PairingException(PairingError.linkUsed);
      await show(tester, const ScanScreen(), locale: const Locale('ko'));
      plugins.scanner.scan(qrCard.link(_web));
      await tester.pumpAndSettle();
      expect(find.byType(RoomScreen), findsNothing);
      expect(_textOf(tester, 'scan.line'), isNotEmpty);
    });

    // S5 넓은 검정 7번: 같은 쓸 수 없는 코드를 카메라가 계속 감지해도 한 번만 판정한다.
    testWidgets('scan_same_invalid_code_checked_once', (tester) async {
      backend.onCheck = (_) => const CardInvalid();
      await show(tester, const ScanScreen());
      for (var i = 0; i < 5; i++) {
        plugins.scanner.scan('bad');
        await tester.pumpAndSettle();
      }
      expect(backend.checked, ['bad']);
      // 다른 코드는 판정한다.
      plugins.scanner.scan('other');
      await tester.pumpAndSettle();
      expect(backend.checked, ['bad', 'other']);
    });

    testWidgets('scan_same_own_or_used_code_checked_once', (tester) async {
      backend.onCheck = (_) => const CardOwn();
      await show(tester, const ScanScreen());
      plugins.scanner.scan('mine');
      await tester.pumpAndSettle();
      plugins.scanner.scan('mine');
      await tester.pumpAndSettle();
      expect(backend.checked, ['mine']);
      backend.onCheck = (_) => CardFresh(qrCard.card);
      backend.connectError = const PairingException(PairingError.linkUsed);
      plugins.scanner.scan('used');
      await tester.pumpAndSettle();
      plugins.scanner.scan('used');
      await tester.pumpAndSettle();
      expect(backend.checked, ['mine', 'used']);
      expect(backend.connects, 1);
    });

    testWidgets('scan_network_failure_can_retry_same_code', (tester) async {
      backend.onCheck = (_) => CardFresh(qrCard.card);
      backend.connectError = const PairingException(PairingError.network);
      await show(tester, const ScanScreen());
      plugins.scanner.scan('net');
      await tester.pumpAndSettle();
      plugins.scanner.scan('net');
      await tester.pumpAndSettle();
      expect(backend.connects, 2, reason: '네트워크 실패는 다시 해 볼 수 있음');
    });

    // S5 넓은 검정 8번: 권한 말고 다른 카메라 오류도 한 줄로 알린다.
    testWidgets('camera_unavailable_shows_line', (tester) async {
      await show(tester, const ScanScreen(), locale: const Locale('ko'));
      plugins.scanner.fail();
      await tester.pumpAndSettle();
      expect(_k('fake.camera'), findsNothing);
      expect(_textOf(tester, 'scan.line'), '카메라를 쓸 수 없어요. 초대 링크로 연결해 주세요');
    });

    testWidgets('camera_denied_shows_line', (tester) async {
      await show(tester, const ScanScreen());
      expect(_k('fake.camera'), findsOneWidget);
      plugins.scanner.deny();
      await tester.pumpAndSettle();
      expect(_k('fake.camera'), findsNothing);
      expect(_textOf(tester, 'scan.line'), contains('camera'));
    });
  });

  // ------------------------------------------------------------ I3 연결 확인

  group('I3', () {
    // S5 넓은 검정 11번: "나중에"로 나가면 카드의 상대 배달 토큰을 0으로 덮는다.
    testWidgets('confirm_not_now_destroys_token', (tester) async {
      final card = (await tester.runAsync(
        () => makeTestCard(kind: CardKind.invite, name: 'Mia'),
      ))!.card;
      expect(card.token.copyBytes().any((b) => b != 0), isTrue);
      await show(
        tester,
        Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ConnectConfirmScreen(card: card),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(_k('confirm.notNow'));
      await tester.pumpAndSettle();
      expect(find.byType(ConnectConfirmScreen), findsNothing);
      expect(backend.connects, 0);
      expect(card.token.copyBytes().every((b) => b == 0), isTrue);
    });

    testWidgets('confirm_destroys_token_only_after_connect_finishes', (
      tester,
    ) async {
      final card = (await tester.runAsync(
        () => makeTestCard(kind: CardKind.invite, name: 'Mia'),
      ))!.card;
      final gate = backend.connectGate = Completer<void>();
      await show(tester, ConnectConfirmScreen(card: card));
      await tester.tap(_k('confirm.connect'));
      await tester.pump();
      expect(backend.connects, 1);
      // 연결 중에 화면이 사라져도 연결이 끝나기 전에는 지우지 않는다.
      await tester.pumpWidget(const SizedBox());
      expect(card.token.copyBytes().any((b) => b != 0), isTrue);
      gate.complete();
      await tester.pump();
      expect(card.token.copyBytes().every((b) => b == 0), isTrue);
    });

    testWidgets('confirm_screen_initials', (tester) async {
      await show(tester, ConnectConfirmScreen(card: inviteCard.card));
      final peer = find.descendant(
        of: _k('confirm.peerInitial'),
        matching: find.byType(Text),
      );
      final mine = find.descendant(
        of: _k('confirm.myInitial'),
        matching: find.byType(Text),
      );
      expect(tester.widget<Text>(peer).data, '서');
      expect(tester.widget<Text>(mine).data, 'M');
      expect(_textOf(tester, 'confirm.title'), contains('서연'));
      expect(initialOf('jiwoo'), 'j');
      expect(initialOf(''), '');
      expect(initialOf('👩‍👩‍👧 family'), '👩‍👩‍👧');
    });

    testWidgets('not_now_sends_nothing', (tester) async {
      await show(tester, const SizedBox());
      final nav = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(
        nav.push(
          MaterialPageRoute<void>(
            builder: (_) => ConnectConfirmScreen(card: inviteCard.card),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(_k('confirm.notNow'));
      await tester.pumpAndSettle();
      expect(find.byType(ConnectConfirmScreen), findsNothing);
      expect(backend.connects, 0);
    });

    testWidgets('claim_404_shows_used_message', (tester) async {
      backend.connectError = const PairingException(PairingError.linkUsed);
      await show(tester, ConnectConfirmScreen(card: inviteCard.card));
      await tester.tap(_k('confirm.connect'));
      await tester.pumpAndSettle();
      expect(find.byType(RoomScreen), findsNothing);
      expect(_textOf(tester, 'confirm.error'), isNotEmpty);
      // 다시 누를 수 있다(버튼이 다시 켜짐).
      backend.connectError = null;
      await tester.tap(_k('confirm.connect'));
      await tester.pumpAndSettle();
      expect(find.byType(RoomScreen), findsOneWidget);
    });

    testWidgets('connect_button_once', (tester) async {
      final gate = backend.connectGate = Completer<void>();
      await show(tester, ConnectConfirmScreen(card: inviteCard.card));
      await tester.tap(_k('confirm.connect'));
      await tester.pump();
      await tester.tap(_k('confirm.connect'), warnIfMissed: false);
      await tester.pump();
      expect(backend.connects, 1);
      gate.complete();
      await tester.pumpAndSettle();
      expect(backend.connects, 1);
      expect(find.byType(RoomScreen), findsOneWidget);
    });
  });

  // ------------------------------------------------------------ I4 빈 방

  testWidgets('room_empty_state_ttl_text_en_ko', (tester) async {
    backend.addRoom(const RoomSummary(id: 'w', name: 'Alex', ttl: 604800));
    backend.addRoom(const RoomSummary(id: 'h', name: '지훈', ttl: 3600));
    await show(tester, const RoomScreen(roomId: 'w'));
    expect(_textOf(tester, 'room.connected'), contains('Alex'));
    expect(_textOf(tester, 'room.ttl'), contains('7 days'));
    expect(_textOf(tester, 'room.emptyBody'), contains('7 days'));
    await tester.pumpWidget(const SizedBox());
    await show(
      tester,
      const RoomScreen(roomId: 'h'),
      locale: const Locale('ko'),
    );
    expect(_textOf(tester, 'room.connected'), contains('지훈'));
    expect(_textOf(tester, 'room.ttl'), contains('1시간'));
    expect(ttlKey(86400), 'day');
    expect(ttlKey(3600), 'hour');
    expect(ttlKey(604800), 'week');
    expect(weekCard.card.ttl, 604800);
  });

  // ------------------------------------------------------------ 앱 링크(앱 전체)

  group('앱 링크', () {
    Future<MemoryProfileStore> registered(WidgetTester tester) async {
      final store = MemoryProfileStore();
      await tester.runAsync(() async {
        await store.saveKeys(await IdentityKeys.generate());
      });
      store.profile = MyProfile(
        name: 'Mina',
        deliveryToken: randomBytes(32),
        registered: true,
      );
      return store;
    }

    testWidgets(
      'pending_link_after_registration_opens_confirm (I2 초대 칩 → 등록 → I3)',
      (tester) async {
        backend.onCheck = (_) => CardFresh(inviteCard.card);
        final p = FakePlugins(initialLink: inviteCard.link(_web));
        final h = Harness(backend: backend, plugins: p.plugins);
        await h.pump(tester);
        // I2: 초대한 사람 칩이 붙은 이름 화면.
        expect(_k('name.inviteChip'), findsOneWidget);
        expect(find.textContaining('서연'), findsWidgets);
        await tester.enterText(_k('name.field'), 'Mina');
        await tester.pump();
        await tester.tap(_k('name.start'));
        await Harness.settle(tester);
        // 등록이 끝나면 대화 목록 위에 I3.
        expect(find.byType(ConnectConfirmScreen), findsOneWidget);
        expect(backend.connects, 0);
        await tester.tap(_k('confirm.notNow'));
        await tester.pumpAndSettle();
        expect(find.byType(ChatsScreen), findsOneWidget);
        expect(backend.connects, 0);
      },
    );

    testWidgets('invite_intro_skips_name_when_registered', (tester) async {
      final store = await registered(tester);
      backend.onCheck = (_) => CardFresh(inviteCard.card);
      final p = FakePlugins(initialLink: inviteCard.link(_web));
      final h = Harness(
        session: FakeSession(profile: store),
        backend: backend,
        plugins: p.plugins,
      );
      await h.pump(tester);
      expect(_k('name.inviteChip'), findsNothing);
      expect(find.byType(ConnectConfirmScreen), findsOneWidget);
      await tester.tap(_k('confirm.connect'));
      await Harness.settle(tester);
      expect(backend.connects, 1);
      expect(find.byType(RoomScreen), findsOneWidget);
    });

    testWidgets('qr_card_from_link_asks_confirm', (tester) async {
      final store = await registered(tester);
      backend.onCheck = (_) => CardFresh(qrCard.card);
      final p = FakePlugins();
      final h = Harness(
        session: FakeSession(profile: store),
        backend: backend,
        plugins: p.plugins,
      );
      await h.pump(tester);
      expect(find.byType(ChatsScreen), findsOneWidget);
      // 켜져 있는 동안 들어온 링크(QR 카드도 링크로 오면 확인을 거친다).
      p.links.controller.add(cardAppLink(qrCard.bytes));
      await Harness.settle(tester);
      expect(find.byType(ConnectConfirmScreen), findsOneWidget);
      expect(backend.connects, 0);
    });

    testWidgets('pending_link_known_friend_opens_room', (tester) async {
      final store = await registered(tester);
      backend.addRoom(const RoomSummary(id: 'old', name: 'Jiwoo', ttl: 3600));
      backend.onCheck = (_) => const CardKnownFriend('old');
      final p = FakePlugins(initialLink: qrCard.link(_web));
      final h = Harness(
        session: FakeSession(profile: store),
        backend: backend,
        plugins: p.plugins,
      );
      await h.pump(tester);
      expect(find.byType(RoomScreen), findsOneWidget);
      expect(backend.connects, 0);
    });

    testWidgets('foreign_links_ignored', (tester) async {
      final store = await registered(tester);
      final p = FakePlugins(initialLink: 'https://evil.example/contact/i/#x');
      final h = Harness(
        session: FakeSession(profile: store),
        backend: backend,
        plugins: p.plugins,
      );
      await h.pump(tester);
      p.links.controller.add('miecontact://other?c=abc');
      await Harness.settle(tester);
      expect(find.byType(ChatsScreen), findsOneWidget);
      expect(find.byType(ConnectConfirmScreen), findsNothing);
      expect(backend.checked, isEmpty);
    });

    testWidgets('broken_card_link_shows_invalid_line', (tester) async {
      final store = await registered(tester);
      final bad = List<int>.of(qrCard.bytes);
      bad[bad.length - 1] ^= 1;
      final p = FakePlugins(initialLink: cardWebLink(bad, _web));
      final h = Harness(
        session: FakeSession(profile: store),
        backend: backend,
        plugins: p.plugins,
      );
      await h.pump(tester);
      expect(find.byType(ConnectConfirmScreen), findsNothing);
      expect(_k('notice.line'), findsOneWidget);
    });
  });
}
