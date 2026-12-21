// S4 넓은 검정 고침(2·4·5·6·9·10·12번): 이름 화면 넘침·누르는 높이·오류 글자 대비, 대화 목록 제목
// 줄, 429 기다리기·실패 문구 구분, 끝낼 때 서버 연결 닫기, NFC 로 센 이름 길이.
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:contact/src/app_state.dart';
import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/crypto/payload.dart';
import 'package:contact/src/data/repos/identity_repo.dart';
import 'package:contact/src/features/chats/chats_screen.dart';
import 'package:contact/src/features/onboarding/boot_failure_screen.dart';
import 'package:contact/src/features/onboarding/name_screen.dart';
import 'package:contact/src/l10n/app_localizations.dart';
import 'package:contact/src/net/api_client.dart';
import 'package:contact/src/ui/tokens.dart';
import 'package:contact/src/ui/widgets/primary_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:unorm_dart/unorm_dart.dart' as unorm;

import 'fakes.dart';

Finder get _field => find.byKey(const Key('name.field'));
Finder get _start => find.byKey(const Key('name.start'));

bool _enabled(WidgetTester tester) =>
    tester.widget<PrimaryButton>(_start).onPressed != null;

/// 화면 크기·글자 배율·키보드 높이를 바꾼다(끝나면 되돌림).
void _screen(
  WidgetTester tester, {
  required Size size,
  double textScale = 1.0,
  double keyboardFraction = 0,
}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  tester.view.viewInsets = FakeViewPadding(
    bottom: size.height * keyboardFraction,
  );
  addTearDown(() {
    tester.view.reset();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
}

/// 흰 바탕 대비(WCAG 상대 휘도).
double _contrastOnWhite(Color c) {
  double lin(double v) =>
      v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  final l = 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b);
  return 1.05 / (l + 0.05);
}

class _SaveFailStore extends MemoryProfileStore {
  @override
  Future<void> saveKeys(IdentityKeys keys) async => throw StateError('disk');
}

void main() {
  for (final (size, scale, kb) in const [
    (Size(320, 568), 1.0, 0.42),
    (Size(320, 568), 2.0, 0.42),
    (Size(375, 667), 1.3, 0.42),
    (Size(375, 667), 2.0, 0.42),
    (Size(360, 640), 1.3, 0.42),
    (Size(320, 568), 3.0, 0.0),
  ]) {
    testWidgets(
      'name_screen_no_overflow_large_text_keyboard ($size, x$scale, 키보드 $kb)',
      (tester) async {
        _screen(tester, size: size, textScale: scale, keyboardFraction: kb);
        final h = Harness();
        await h.pump(tester);
        expect(tester.takeException(), isNull);
        await tester.enterText(_field, 'Alex');
        await tester.pump();
        expect(tester.takeException(), isNull);
        // 버튼까지 스크롤해서 누를 수 있다.
        await tester.ensureVisible(_start);
        await tester.pumpAndSettle();
        final r = tester.getRect(_start);
        final visibleBottom = size.height * (1 - kb);
        expect(r.bottom, lessThanOrEqualTo(visibleBottom + 0.5));
        await tester.tap(_start);
        await Harness.settle(tester);
        expect(find.byType(ChatsScreen), findsOneWidget);
      },
    );
  }

  testWidgets('넉넉한 화면에서는 버튼이 맨 아래(스크롤 없이)', (tester) async {
    _screen(tester, size: const Size(390, 844));
    final h = Harness();
    await h.pump(tester);
    final r = tester.getRect(_start);
    // 버튼 아래에는 오류 한 줄 자리와 안전 영역만.
    expect(r.bottom, greaterThan(844 - 80));
  });

  testWidgets('name_field_tap_target_48', (tester) async {
    final handle = tester.ensureSemantics();
    final h = Harness();
    await h.pump(tester);
    expect(tester.getSize(_field).height, greaterThanOrEqualTo(48));
    await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
    await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
    handle.dispose();
  });

  testWidgets('오류 한 줄은 흰 바탕 대비 4.5:1 이상', (tester) async {
    expect(_contrastOnWhite(AppText.error.color!), greaterThanOrEqualTo(4.5));
    // 이름 화면 오류 한 줄.
    final h = Harness();
    h.api.registerFailures.add(apiError(ApiErrorKind.network));
    await h.pump(tester);
    await tester.enterText(_field, 'Alex');
    await tester.pump();
    await tester.tap(_start);
    await Harness.settle(tester);
    final t = tester.widget<Text>(find.byKey(const Key('name.error')));
    expect(t.style, AppText.error);
    // 시작 실패 화면의 지우기 실패 한 줄.
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: BootFailureScreen(
          kind: BootFailureKind.storage,
          busy: false,
          wipeFailed: true,
          onRetry: () {},
          onStartOver: () {},
        ),
      ),
    );
    final w = tester.widget<Text>(
      find.byKey(const Key('bootFailure.wipeError')),
    );
    expect(w.style, AppText.error);
  });

  testWidgets('chats_header_grows_with_large_text', (tester) async {
    _screen(tester, size: const Size(375, 667), textScale: 2.0);
    final store = await tester.runAsync(() async {
      final s = MemoryProfileStore();
      await s.saveKeys(await IdentityKeys.generate());
      s.profile = MyProfile(
        name: 'Alex',
        deliveryToken: Uint8List(32)..fillRange(0, 32, 1),
        registered: true,
      );
      return s;
    });
    final h = Harness(session: FakeSession(profile: store));
    await h.pump(tester);
    expect(tester.takeException(), isNull);
    final header = tester.getSize(find.byKey(const Key('chats.header')));
    final title = tester.getSize(find.byKey(const Key('chats.title')));
    expect(header.height, greaterThanOrEqualTo(ChatsScreen.headerHeight));
    expect(header.height, greaterThanOrEqualTo(title.height));
  });

  testWidgets('register_429_waits_retry_after', (tester) async {
    final h = Harness();
    h.api.registerFailures.add(
      const ApiException(
        ApiErrorKind.rateLimited,
        retryAfter: Duration(seconds: 60),
      ),
    );
    await h.pump(tester);
    await tester.enterText(_field, 'Alex');
    await tester.pump();
    await tester.tap(_start);
    await Harness.settle(tester);
    expect(
      find.text('Too many tries. Wait a moment, then try again.'),
      findsOneWidget,
    );
    expect(h.controller.registerError, RegisterError.rateLimited);
    // 기다리는 동안 버튼은 꺼지고, 키보드 "완료"로도 보내지 않는다.
    expect(_enabled(tester), isFalse);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await h.controller.register('Alex');
    await Harness.settle(tester);
    expect(h.api.registerCalls, hasLength(1));
    // (settle 이 가짜 시간을 조금 쓰므로 여유를 둔다.)
    await tester.pump(const Duration(seconds: 50));
    expect(_enabled(tester), isFalse);
    await tester.pump(const Duration(seconds: 11));
    expect(_enabled(tester), isTrue);
    await tester.tap(_start);
    await Harness.settle(tester);
    expect(find.byType(ChatsScreen), findsOneWidget);
    expect(h.api.registerCalls, hasLength(2));
  });

  testWidgets('429 에 Retry-After 가 없으면 30초, 너무 길면 10분까지만', (tester) async {
    for (final (after, wait) in [
      (null, defaultRegisterRetryAfter),
      (const Duration(days: 3), maxRegisterRetryAfter),
    ]) {
      final h = Harness();
      h.api.registerFailures.add(
        ApiException(ApiErrorKind.rateLimited, retryAfter: after),
      );
      await h.pump(tester);
      await tester.enterText(_field, 'Alex');
      await tester.pump();
      await tester.tap(_start);
      await Harness.settle(tester);
      expect(h.controller.registerWaiting, isTrue);
      await tester.pump(wait - const Duration(seconds: 10));
      expect(h.controller.registerWaiting, isTrue);
      await tester.pump(const Duration(seconds: 11));
      expect(h.controller.registerWaiting, isFalse);
      await tester.pumpWidget(Container());
      await Harness.settle(tester);
    }
  });

  testWidgets('저장 실패는 다른 한 줄', (tester) async {
    final h = Harness(session: FakeSession(profile: _SaveFailStore()));
    await h.pump(tester);
    await tester.enterText(_field, 'Alex');
    await tester.pump();
    await tester.tap(_start);
    await Harness.settle(tester);
    expect(h.controller.registerError, RegisterError.storage);
    expect(
      find.text("Couldn't save on this phone. Try again."),
      findsOneWidget,
    );
    expect(h.api.registerCalls, isEmpty);
    expect(_enabled(tester), isTrue);
  });

  testWidgets('실패 문구 한국어', (tester) async {
    for (final (k, text) in [
      (ApiErrorKind.network, '연결하지 못했어요. 다시 시도해 주세요.'),
      (ApiErrorKind.rateLimited, '시도가 너무 많아요. 잠시 뒤에 다시 시도해 주세요.'),
    ]) {
      final h = Harness();
      h.api.registerFailures.add(apiError(k));
      await h.pump(tester, locale: const Locale('ko'));
      await tester.enterText(_field, 'Alex');
      await tester.pump();
      await tester.tap(_start);
      await Harness.settle(tester);
      expect(find.text(text), findsOneWidget);
      await tester.pumpWidget(Container());
      await Harness.settle(tester);
    }
  });

  testWidgets('shutdown_closes_api_client', (tester) async {
    final h = Harness();
    await h.pump(tester);
    expect(h.api.closes, 0);
    await tester.pumpWidget(Container());
    await Harness.settle(tester);
    expect(h.api.closes, 1);
    expect(h.controller.api, isNull);
  });

  test('name_length_counted_after_nfc', () {
    const f = NameInputFormatter();
    // U+0958 은 NFC 에서 두 코드 포인트로 늘어난다: 20개 → 40. 정리한 길이 30 에 맞춰 15개로.
    final grow = '\u0958' * 20;
    final out = f.formatEditUpdate(
      TextEditingValue.empty,
      TextEditingValue(
        text: grow,
        selection: TextSelection.collapsed(offset: grow.length),
      ),
    );
    expect(isValidName(canonicalizeName(out.text)), isTrue);
    expect(canonicalizeName(out.text).runes.length, 30);
    // NFD 로 붙여 넣은 한글: 자모로 잘리지 않고 음절 그대로 30자.
    final nfd = unorm.nfd('${'가' * 29}각');
    expect(nfd.runes.length, greaterThan(30));
    final out2 = f.formatEditUpdate(
      TextEditingValue.empty,
      TextEditingValue(
        text: nfd,
        selection: TextSelection.collapsed(offset: nfd.length),
      ),
    );
    expect(out2.text, '${'가' * 29}각');
    expect(out2.selection.baseOffset, out2.text.length);
    // 31 음절이면 마지막 음절만 통째로 빠진다(받침만 잘리지 않음).
    final nfd31 = unorm.nfd('${'가' * 30}각');
    final out3 = f.formatEditUpdate(
      TextEditingValue.empty,
      TextEditingValue(
        text: nfd31,
        selection: TextSelection.collapsed(offset: nfd31.length),
      ),
    );
    expect(out3.text, '가' * 30);
    // 정리에서 지워지는 글자(제어 문자)는 세지 않는다.
    final withCtl = '${'a' * 30}\u200e';
    expect(truncateName(withCtl), withCtl);
    // 바이트 한도도 정리한 결과로.
    expect(utf8.encode(canonicalizeName(truncateName('😀' * 40))).length, 120);
  });
}
