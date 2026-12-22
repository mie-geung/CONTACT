// 처음 켜기(S4): 시작 화면 → 이름 → 등록 → 대화 목록, 시작 실패 화면.
import 'dart:async';
import 'dart:convert';

import 'package:contact/src/app.dart';
import 'package:contact/src/app_state.dart';
import 'package:contact/src/config.dart';
import 'package:contact/src/crypto/b64u.dart';
import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/crypto/payload.dart';
import 'package:contact/src/crypto/primitives.dart';
import 'package:contact/src/data/bootstrap.dart';
import 'package:contact/src/data/repos/identity_repo.dart';
import 'package:contact/src/features/chats/chats_screen.dart';
import 'package:contact/src/features/onboarding/boot_failure_screen.dart';
import 'package:contact/src/features/onboarding/name_screen.dart';
import 'package:contact/src/features/onboarding/splash_screen.dart';
import 'package:contact/src/net/api_client.dart';
import 'package:contact/src/ui/widgets/primary_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';

Finder get _field => find.byKey(const Key('name.field'));
Finder get _start => find.byKey(const Key('name.start'));

/// 등록된 사용자를 미리 넣는다.
Future<MemoryProfileStore> _storeWith({
  required bool registered,
  String name = 'Alex',
  bool keys = true,
}) async {
  final store = MemoryProfileStore();
  if (keys) {
    final k = await IdentityKeys.generate();
    await store.saveKeys(k);
  }
  store.profile = MyProfile(
    name: name,
    deliveryToken: randomBytes(32),
    registered: registered,
  );
  store.events.clear();
  return store;
}

void main() {
  testWidgets('splash_then_name_when_new', (tester) async {
    final h = Harness(session: FakeSession(resetReason: ResetReason.firstRun));
    // 부팅이 끝나기 전에는 시작 화면 상태.
    expect(h.controller.phase, isA<Booting>());
    await h.pump(tester);
    expect(find.byType(SplashScreen), findsNothing);
    expect(find.byType(NameScreen), findsOneWidget);
    expect(find.text('What should\nwe call you?'), findsOneWidget);
    expect(find.text('No sign-up. No phone number.'), findsOneWidget);
    expect(h.session.lifecycleStarted, isTrue);
  });

  testWidgets('시작 화면은 부팅 중에만 보인다', (tester) async {
    final h = Harness();
    final gate = h.bootGate = Completer<void>();
    await tester.pumpWidget(
      ContactApp(controller: h.controller, clock: h.session.clock),
    );
    await Harness.settle(tester);
    expect(find.byType(SplashScreen), findsOneWidget);
    gate.complete();
    await Harness.settle(tester);
    expect(find.byType(SplashScreen), findsNothing);
    expect(find.byType(NameScreen), findsOneWidget);
  });

  testWidgets('splash_then_chats_when_registered', (tester) async {
    final store = await tester.runAsync(() => _storeWith(registered: true));
    final h = Harness(session: FakeSession(profile: store));
    await h.pump(tester);
    expect(find.byType(ChatsScreen), findsOneWidget);
    expect(h.api.registerCalls, isEmpty);
  });

  testWidgets('reset_reason_goes_to_name', (tester) async {
    for (final reason in [
      ResetReason.firstRun,
      ResetReason.dbKeyMissing,
      ResetReason.dbMissing,
    ]) {
      final store = await tester.runAsync(() => _storeWith(registered: true));
      final h = Harness(
        session: FakeSession(resetReason: reason, profile: store),
      );
      await h.pump(tester);
      expect(find.byType(NameScreen), findsOneWidget, reason: '$reason');
      await tester.pumpWidget(Container());
    }
  });

  testWidgets('어긋난 저장(열쇠만 또는 내 정보만) → 이름 화면, 새 열쇠', (tester) async {
    final store = (await tester.runAsync(
      () => _storeWith(registered: true, keys: false),
    ))!;
    final h = Harness(session: FakeSession(profile: store));
    await h.pump(tester);
    expect(find.byType(NameScreen), findsOneWidget);
    // 미리 채우지 않는다.
    expect(tester.widget<TextField>(_field).controller!.text, '');
    await tester.enterText(_field, 'Mia');
    await tester.pump();
    await tester.tap(_start);
    await Harness.settle(tester);
    expect(store.events.first, 'saveKeys');
    expect(find.byType(ChatsScreen), findsOneWidget);
  });

  testWidgets('unregistered_profile_prefills_name_and_reuses_keys', (
    tester,
  ) async {
    final store = (await tester.runAsync(
      () => _storeWith(registered: false, name: '지훈'),
    ))!;
    final seed = List<int>.of(store.signSeed!);
    final token = List<int>.of(store.profile!.deliveryToken!);
    final h = Harness(session: FakeSession(profile: store));
    await h.pump(tester);
    expect(tester.widget<TextField>(_field).controller!.text, '지훈');
    await tester.tap(_start);
    await Harness.settle(tester);
    expect(find.byType(ChatsScreen), findsOneWidget);
    // 열쇠를 새로 만들지 않았다.
    expect(store.events, isNot(contains('saveKeys')));
    expect(store.signSeed, seed);
    expect(store.profile!.deliveryToken, token);
    expect(store.profile!.registered, isTrue);
    final hash = (await tester.runAsync(() => sha256(token)))!;
    expect(h.api.registerCalls.single.$2, b64uEncode(hash));
  });

  testWidgets('name_button_disabled_when_empty', (tester) async {
    final h = Harness();
    await h.pump(tester);
    expect(_enabled(tester), isFalse);
    await tester.enterText(_field, '   ');
    await tester.pump();
    expect(_enabled(tester), isFalse);
    await tester.enterText(_field, 'Alex');
    await tester.pump();
    expect(_enabled(tester), isTrue);
  });

  testWidgets('name_button_disabled_when_only_invisible_chars', (tester) async {
    final h = Harness();
    await h.pump(tester);
    for (final s in ['\u3164', '\u200B\u200B', '\u2800', '\u115F\u1160']) {
      await tester.enterText(_field, s);
      await tester.pump();
      expect(_enabled(tester), isFalse, reason: s.runes.toString());
    }
  });

  testWidgets('name_rules_strip_control_chars', (tester) async {
    final h = Harness();
    await h.pump(tester);
    await tester.enterText(_field, '  Al\u202Eex\u0007 ');
    await tester.pump();
    expect(_enabled(tester), isTrue);
    await tester.tap(_start);
    await Harness.settle(tester);
    // 저장·전송된 이름은 정리한 값.
    expect(h.session.profile.profile!.name, 'Alex');
  });

  testWidgets('줄바꿈은 들어가지 않는다(한 줄)', (tester) async {
    final h = Harness();
    await h.pump(tester);
    await tester.enterText(_field, 'Al\nex');
    await tester.pump();
    expect(tester.widget<TextField>(_field).controller!.text, 'Alex');
    expect(tester.widget<TextField>(_field).maxLines, 1);
  });

  testWidgets('name_max_30', (tester) async {
    final h = Harness();
    await h.pump(tester);
    String text() => tester.widget<TextField>(_field).controller!.text;
    // 영어 31자 → 30자.
    await tester.enterText(_field, 'a' * 31);
    await tester.pump();
    expect(text().runes.length, 30);
    // 이모지(대리 쌍)는 코드 포인트로 센다: 31개 → 30개, 반쪽 글자 없음.
    await tester.enterText(_field, '😀' * 31);
    await tester.pump();
    expect(text().runes.length, 30);
    expect(text(), '😀' * 30);
    // 한글 31자 → 30자(90바이트).
    await tester.enterText(_field, '가' * 31);
    await tester.pump();
    expect(text(), '가' * 30);
    // 120바이트: 4바이트 글자 30개 = 120 → 통과. 정리한 이름이 규칙에 맞아 버튼 활성.
    expect(_enabled(tester), isTrue);
    // 바이트 한도: 4바이트 글자 29개 + 'ab' → 118 + 2 = 120 OK.
    expect(truncateName('😀' * 29 + 'abc'), '😀' * 29 + 'a');
  });

  test('name_hangul_composing_not_broken', () {
    const f = NameInputFormatter();
    final long = '가' * 30;
    // 조합 중(마지막 글자 '하')이면 31자여도 자르지 않는다.
    final composing = TextEditingValue(
      text: '$long하',
      selection: const TextSelection.collapsed(offset: 31),
      composing: const TextRange(start: 30, end: 31),
    );
    expect(f.formatEditUpdate(TextEditingValue.empty, composing), composing);
    // 그 사이 버튼은 비활성(정리한 이름이 31자라 규칙 밖).
    expect(isValidNameForButton('$long하'), isFalse);
    // 조합이 끝나면 자른다.
    final done = TextEditingValue(
      text: '$long한',
      selection: const TextSelection.collapsed(offset: 31),
    );
    final out = f.formatEditUpdate(composing, done);
    expect(out.text, long);
    expect(out.selection.baseOffset, 30);
    // 한도 안에서 조합 중인 글자는 그대로.
    const short = TextEditingValue(
      text: '지ㅎ',
      selection: TextSelection.collapsed(offset: 2),
      composing: TextRange(start: 1, end: 2),
    );
    expect(f.formatEditUpdate(TextEditingValue.empty, short), short);
  });

  testWidgets('name_keyboard_learning_off', (tester) async {
    final h = Harness();
    await h.pump(tester);
    final field = tester.widget<TextField>(_field);
    expect(field.autocorrect, isFalse);
    expect(field.enableSuggestions, isFalse);
    expect(field.enableIMEPersonalizedLearning, isFalse);
    expect(field.textCapitalization, TextCapitalization.none);
    expect(field.autofocus, isTrue);
    expect(field.maxLength, isNull);
    // 이름표는 보이지 않고 화면 읽기에서만.
    expect(find.text('Name'), findsNothing);
    final node = tester.getSemantics(_field);
    expect(node.label, contains('Name'));
    // 제목은 머리글.
    expect(
      tester
          .getSemantics(find.byKey(const Key('name.title')))
          .flagsCollection
          .isHeader,
      isTrue,
    );
  });

  testWidgets('register_success_goes_to_chats', (tester) async {
    final h = Harness();
    await h.pump(tester);
    await tester.enterText(_field, 'Alex');
    await tester.pump();
    await tester.tap(_start);
    await Harness.settle(tester);
    expect(find.byType(ChatsScreen), findsOneWidget);
    expect(h.session.profile.profile!.registered, isTrue);
    expect(h.session.profile.events, [
      'saveKeys',
      'save(registered: false)',
      'save(registered: true)',
    ]);
    // 뒤로 가기로 이름 화면에 돌아가지 않는다.
    final handled = await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(handled, isFalse);
    expect(find.byType(NameScreen), findsNothing);
    expect(find.byType(ChatsScreen), findsOneWidget);
    // 보낸 열쇠는 저장한 열쇠와 같다.
    final keys = (await tester.runAsync(() => h.session.profile.loadKeys()))!;
    expect(h.api.registerCalls.single.$1, b64uEncode(keys.public.signPub));
  });

  testWidgets('register_network_error_shows_retry', (tester) async {
    final h = Harness();
    h.api.registerFailures.add(apiError(ApiErrorKind.network));
    await h.pump(tester);
    await tester.enterText(_field, 'Alex');
    await tester.pump();
    await tester.tap(_start);
    await Harness.settle(tester);
    expect(find.byType(NameScreen), findsOneWidget);
    expect(find.text("Couldn't connect. Try again."), findsOneWidget);
    expect(_enabled(tester), isTrue);
    expect(h.session.profile.profile!.registered, isFalse);
    // 다시 누르면 같은 열쇠·같은 토큰.
    await tester.tap(_start);
    await Harness.settle(tester);
    expect(find.byType(ChatsScreen), findsOneWidget);
    expect(h.api.registerCalls, hasLength(2));
    expect(h.api.registerCalls[0], h.api.registerCalls[1]);
    expect(
      h.session.profile.events.where((e) => e == 'saveKeys'),
      hasLength(1),
    );
  });

  testWidgets('5xx·연결 실패는 같은 한 줄, 429 는 다른 한 줄', (tester) async {
    for (final (k, text) in [
      (ApiErrorKind.internal, "Couldn't connect. Try again."),
      (ApiErrorKind.serverFull, "Couldn't connect. Try again."),
      (
        ApiErrorKind.rateLimited,
        'Too many tries. Wait a moment, then try again.',
      ),
    ]) {
      final h = Harness();
      h.api.registerFailures.add(apiError(k));
      await h.pump(tester);
      await tester.enterText(_field, 'Alex');
      await tester.pump();
      await tester.tap(_start);
      await Harness.settle(tester);
      expect(find.text(text), findsOneWidget, reason: k.name);
      await tester.pumpWidget(Container());
      await Harness.settle(tester);
    }
  });

  testWidgets('register_double_tap_once', (tester) async {
    final h = Harness();
    final gate = h.api.registerGate = Completer<void>();
    await h.pump(tester);
    await tester.enterText(_field, 'Alex');
    await tester.pump();
    await tester.tap(_start);
    await Harness.settle(tester);
    // 진행 중: 버튼 비활성, 다시 눌러도 아무 일 없음.
    expect(_enabled(tester), isFalse);
    await tester.tap(_start);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await Harness.settle(tester);
    gate.complete();
    await Harness.settle(tester);
    expect(h.api.registerCalls, hasLength(1));
    expect(
      h.session.profile.events.where((e) => e == 'saveKeys'),
      hasLength(1),
    );
    expect(find.byType(ChatsScreen), findsOneWidget);
  });

  testWidgets('token_saved_before_register_request', (tester) async {
    final h = Harness();
    MyProfile? atRequest;
    bool? keysAtRequest;
    h.api.onRegister = () async {
      atRequest = await h.session.profile.load();
      keysAtRequest = h.session.profile.signSeed != null;
    };
    await h.pump(tester);
    await tester.enterText(_field, 'Alex');
    await tester.pump();
    await tester.tap(_start);
    await Harness.settle(tester);
    expect(keysAtRequest, isTrue);
    expect(atRequest, isNotNull);
    expect(atRequest!.registered, isFalse);
    final hash = (await tester.runAsync(
      () => sha256(atRequest!.deliveryToken!),
    ))!;
    expect(h.api.registerCalls.single.$2, b64uEncode(hash));
  });

  for (final locale in const [Locale('en'), Locale('ko')]) {
    testWidgets('chats_empty_state_en_ko (${locale.languageCode})', (
      tester,
    ) async {
      final store = await tester.runAsync(() => _storeWith(registered: true));
      final h = Harness(session: FakeSession(profile: store));
      await h.pump(tester, locale: locale);
      final ko = locale.languageCode == 'ko';
      expect(find.text(ko ? '대화' : 'Chats'), findsOneWidget);
      expect(
        find.text(ko ? '+ 를 눌러 친구를 연결하세요' : 'Add a friend with +'),
        findsOneWidget,
      );
      // + 와 톱니는 이 단계에서 없다(제목 줄 높이는 유지).
      expect(find.byType(Icon), findsNothing);
      expect(find.byType(IconButton), findsNothing);
      expect(
        tester.getSize(find.byKey(const Key('chats.header'))).height,
        ChatsScreen.headerHeight,
      );
      // 링 설명 한 줄은 빈 상태에 없다.
      expect(find.textContaining('ring'), findsNothing);
      expect(find.textContaining('원은'), findsNothing);
      expect(
        tester
            .getSemantics(find.byKey(const Key('chats.title')))
            .flagsCollection
            .isHeader,
        isTrue,
      );
    });

    testWidgets('이름 화면 글자 (${locale.languageCode})', (tester) async {
      final h = Harness();
      await h.pump(tester, locale: locale);
      final ko = locale.languageCode == 'ko';
      expect(
        find.text(ko ? '어떤 이름으로\n보일까요?' : 'What should\nwe call you?'),
        findsOneWidget,
      );
      expect(
        find.text(ko ? '가입도, 전화번호도 필요 없어요.' : 'No sign-up. No phone number.'),
        findsOneWidget,
      );
      expect(find.text(ko ? '시작하기' : 'Get started'), findsOneWidget);
      // 제목이 맨 위, 버튼이 맨 아래.
      final title = tester.getRect(find.byKey(const Key('name.title')));
      final field = tester.getRect(_field);
      final button = tester.getRect(_start);
      expect(title.bottom, lessThan(field.top));
      expect(field.bottom, lessThan(button.top));
      expect(title.left, field.left);
    });
  }

  testWidgets('boot_failure_shows_retry', (tester) async {
    final h = Harness(bootFailures: [const BootstrapException('secret_store')]);
    await h.pump(tester);
    expect(find.byType(BootFailureScreen), findsOneWidget);
    expect(find.text("Couldn't open your saved data."), findsOneWidget);
    // 예외 내용은 보이지 않는다.
    expect(find.textContaining('secret_store'), findsNothing);
    await tester.tap(find.byKey(const Key('bootFailure.retry')));
    await Harness.settle(tester);
    expect(h.boots, 2);
    expect(find.byType(NameScreen), findsOneWidget);
    expect(h.wipes, 0);
  });

  testWidgets('부팅 뒤 내 정보 읽기 실패도 시작 실패 화면(DB 닫음)', (tester) async {
    final session = FakeSession(profile: _ThrowingStore());
    final h = Harness(session: session);
    await h.pump(tester);
    expect(find.byType(BootFailureScreen), findsOneWidget);
    expect(session.closes, 1);
  });

  testWidgets('boot_failure_reset_requires_confirm', (tester) async {
    final h = Harness(
      bootFailures: [StateError('x'), const BootstrapException('bad_db_key')],
    );
    await h.pump(tester);
    await tester.tap(find.byKey(const Key('bootFailure.startOver')));
    await tester.pumpAndSettle();
    expect(find.text('Start over?'), findsOneWidget);
    // 취소하면 아무것도 지우지 않는다.
    await tester.tap(find.byKey(const Key('bootFailure.confirm.cancel')));
    await tester.pumpAndSettle();
    expect(h.wipes, 0);
    expect(find.byType(BootFailureScreen), findsOneWidget);
    // 지우기가 실패하면 같은 화면에 한 줄.
    h.wipeFailures.add(StateError('disk'));
    await tester.tap(find.byKey(const Key('bootFailure.startOver')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('bootFailure.confirm.delete')));
    await Harness.settle(tester);
    expect(h.wipes, 1);
    expect(find.text("Couldn't delete. Try again."), findsOneWidget);
    // 다시: 지우고 다시 부팅(여기서는 한 번 더 실패 → 다시 시도로 성공).
    await tester.tap(find.byKey(const Key('bootFailure.startOver')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('bootFailure.confirm.delete')));
    await Harness.settle(tester);
    expect(h.wipes, 2);
    expect(find.byType(BootFailureScreen), findsOneWidget);
    await tester.tap(find.byKey(const Key('bootFailure.retry')));
    await Harness.settle(tester);
    expect(find.byType(NameScreen), findsOneWidget);
  });

  testWidgets('config_error_has_no_reset', (tester) async {
    final h = Harness(config: const ConfigResult.error('server_not_https'));
    await h.pump(tester);
    expect(find.byType(BootFailureScreen), findsOneWidget);
    expect(
      find.text(
        "This version of CONNECT can't connect. Please update the app.",
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('bootFailure.startOver')), findsNothing);
    expect(find.byKey(const Key('bootFailure.retry')), findsNothing);
    expect(h.boots, 0);
    await h.controller.startOver();
    expect(h.wipes, 0);
  });

  testWidgets('앱이 앞으로 오면 저장소 onResume, 위젯이 사라지면 닫음', (tester) async {
    final h = Harness();
    await h.pump(tester);
    for (final st in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(st);
    }
    await tester.pump();
    expect(h.session.resumes, 1);
    await tester.pumpWidget(Container());
    await Harness.settle(tester);
    expect(h.session.closes, 1);
  });

  test('NameInputFormatter: 120바이트 한도', () {
    // 3바이트 한글 40자 = 120바이트지만 30자에서 먼저 잘린다.
    expect(utf8.encode(truncateName('가' * 40)).length, 90);
  });
}

bool _enabled(WidgetTester tester) =>
    tester.widget<PrimaryButton>(_start).onPressed != null;

bool isValidNameForButton(String s) => isValidName(canonicalizeName(s));

class _ThrowingStore extends MemoryProfileStore {
  @override
  Future<MyProfile?> load() async => throw StateError('db');
}
