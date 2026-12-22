// 녹화 가림(S9a): 녹화·미러링 중 앱 전체를 흰 화면 + 회색 한 줄로 가리고,
// 아래 화면의 상태(입력 중인 글)는 그대로 두며, 화면 읽기에서도 빼는지 확인한다.
import 'dart:async';

import 'package:contact/src/app.dart';
import 'package:contact/src/l10n/app_localizations.dart';
import 'package:contact/src/platform/screen_guard.dart';
import 'package:contact/src/ui/theme.dart';
import 'package:contact/src/ui/tokens.dart';
import 'package:contact/src/ui/widgets/capture_cover.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../onboarding/fakes.dart';

const _cover = Key('captureCover');
const _coverText = Key('captureCover.text');
const _field = Key('test.field');

/// 이벤트(비동기 전달)를 받은 뒤 그 바뀜이 그려질 때까지 돌린다.
Future<void> _flush(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

/// 앱과 같은 모양(MaterialApp.builder 에서 감쌈)의 작은 시험 앱.
Widget _app(ScreenGuard guard, {Locale locale = const Locale('en')}) {
  return MaterialApp(
    theme: buildAppTheme(),
    locale: locale,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    builder: (context, child) => CaptureCover(guard: guard, child: child!),
    home: const Scaffold(
      body: Column(
        children: [
          TextField(key: _field),
          Text('secret message'),
        ],
      ),
    ),
  );
}

void main() {
  testWidgets('captured_shows_cover', (tester) async {
    final guard = FakeScreenGuard();
    await tester.pumpWidget(_app(guard));
    await tester.pumpAndSettle();
    expect(find.byKey(_cover), findsNothing);
    expect(find.text('secret message'), findsOneWidget);

    guard.setCaptured(true);
    await _flush(tester);
    expect(find.byKey(_cover), findsOneWidget);
    // 흰 바탕, 가운데 회색 작은 한 줄. 버튼 없음.
    final material = tester.widget<Material>(find.byKey(_cover));
    expect(material.color, AppColors.bg);
    final text = tester.widget<Text>(find.byKey(_coverText));
    expect(text.style, AppText.caption);
    expect(text.textAlign, TextAlign.center);
    final rect = tester.getRect(find.byKey(_cover));
    expect(rect, tester.getRect(find.byType(CaptureCover)));
    final center = tester.getCenter(find.byKey(_coverText));
    expect(center.dx, closeTo(rect.center.dx, 1));
    expect(
      find.descendant(
        of: find.byKey(_cover),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
      ),
      findsNothing,
    );
    // 아래 화면은 그려지지 않는다(Offstage: 기본 찾기에서 빠짐).
    expect(find.text('secret message'), findsNothing);
    expect(find.text('secret message', skipOffstage: false), findsOneWidget);
    // 가린 동안 아래 화면을 누를 수 없다.
    await tester.tapAt(
      tester.getCenter(find.byKey(_field, skipOffstage: false)),
    );
    await _flush(tester);
    final editable = tester.widget<EditableText>(
      find.byType(EditableText, skipOffstage: false),
    );
    expect(editable.focusNode.hasFocus, isFalse);

    guard.setCaptured(false);
    await _flush(tester);
    expect(find.byKey(_cover), findsNothing);
    expect(find.text('secret message'), findsOneWidget);
  });

  testWidgets('cover_keeps_child_state', (tester) async {
    final guard = FakeScreenGuard();
    await tester.pumpWidget(_app(guard));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(_field), 'half typed');
    final stateBefore = tester.state(find.byType(EditableText));

    guard.setCaptured(true);
    await _flush(tester);
    // 덮개 뒤에서도 같은 상태 객체가 살아 있다(dispose 되지 않음).
    expect(
      tester.state(find.byType(EditableText, skipOffstage: false)),
      same(stateBefore),
    );

    guard.setCaptured(false);
    await _flush(tester);
    expect(tester.state(find.byType(EditableText)), same(stateBefore));
    expect(find.text('half typed'), findsOneWidget);
  });

  testWidgets('cover_drops_keyboard_focus_keeps_text', (tester) async {
    final guard = FakeScreenGuard();
    await tester.pumpWidget(_app(guard));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(_field), 'half typed');
    EditableText editable() => tester.widget<EditableText>(
      find.byType(EditableText, skipOffstage: false),
    );
    expect(editable().focusNode.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);

    guard.setCaptured(true);
    await _flush(tester);
    // 초점이 빠져 키보드가 내려가고, 입력한 글은 그대로다.
    expect(editable().focusNode.hasFocus, isFalse);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(editable().controller.text, 'half typed');

    guard.setCaptured(false);
    await _flush(tester);
    expect(find.text('half typed'), findsOneWidget);
  });

  testWidgets('cover_hides_semantics', (tester) async {
    final semantics = tester.ensureSemantics();
    final guard = FakeScreenGuard();
    await tester.pumpWidget(_app(guard));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('secret message'), findsOneWidget);

    guard.setCaptured(true);
    await _flush(tester);
    expect(find.bySemanticsLabel('secret message'), findsNothing);
    expect(find.bySemanticsLabel('Hidden while recording'), findsOneWidget);
    // 움직임(애니메이션)도 멈춘다.
    final ticker = tester.widget<TickerMode>(
      find
          .ancestor(
            of: find.byKey(_field, skipOffstage: false),
            matching: find.byType(TickerMode, skipOffstage: false),
          )
          .last,
    );
    expect(ticker.enabled, isFalse);

    guard.setCaptured(false);
    await _flush(tester);
    expect(find.bySemanticsLabel('secret message'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('cover_rechecks_on_resume', (tester) async {
    // 시작 때 이미 녹화 중(이벤트 없이 물어서 앎).
    final guard = FakeScreenGuard(captured: true);
    await tester.pumpWidget(_app(guard));
    await _flush(tester);
    expect(guard.isCapturedCalls, 1);
    expect(find.byKey(_cover), findsOneWidget);

    // 배경에 있는 동안 녹화가 꺼졌는데 이벤트를 놓쳤다 → 앞으로 오면 다시 물어 덮개를 걷는다.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    guard.captured = false;
    await _flush(tester);
    expect(guard.isCapturedCalls, 1); // 앞으로 오기 전에는 묻지 않는다.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _flush(tester);
    expect(guard.isCapturedCalls, 2);
    expect(find.byKey(_cover), findsNothing);

    // 반대로 놓친 켜짐도 잡는다.
    guard.captured = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _flush(tester);
    expect(guard.isCapturedCalls, 3);
    expect(find.byKey(_cover), findsOneWidget);
  });

  testWidgets('cover_newer_event_wins_over_slow_query', (tester) async {
    final guard = _SlowGuard();
    await tester.pumpWidget(_app(guard));
    await _flush(tester);
    // 물음이 아직 안 돌아온 사이에 "녹화 켜짐" 이벤트가 왔다.
    guard.controller.add(const CaptureChanged(true));
    await _flush(tester);
    expect(find.byKey(_cover), findsOneWidget);
    // 늦게 온 옛 답(false)은 버린다.
    guard.answer.complete(false);
    await _flush(tester);
    expect(find.byKey(_cover), findsOneWidget);
    // 캡처 알림(screenshot)은 덮개를 바꾸지 않는다.
    guard.controller.add(const ScreenshotTaken());
    await _flush(tester);
    expect(find.byKey(_cover), findsOneWidget);
    // 오류가 와도 계속 듣는다.
    guard.controller.addError(StateError('x'));
    guard.controller.add(const CaptureChanged(false));
    await _flush(tester);
    expect(find.byKey(_cover), findsNothing);
  });

  testWidgets('cover_unsubscribes_on_dispose', (tester) async {
    final guard = FakeScreenGuard();
    await tester.pumpWidget(_app(guard));
    await _flush(tester);
    expect(guard.hasListener, isTrue);
    await tester.pumpWidget(const SizedBox());
    expect(guard.hasListener, isFalse);
  });

  testWidgets('cover_switches_guard', (tester) async {
    final a = FakeScreenGuard();
    final b = FakeScreenGuard(captured: true);
    await tester.pumpWidget(_app(a));
    await _flush(tester);
    await tester.pumpWidget(_app(b));
    await _flush(tester);
    expect(a.hasListener, isFalse);
    expect(b.hasListener, isTrue);
    expect(find.byKey(_cover), findsOneWidget);
  });

  for (final (locale, expected) in const [
    (Locale('en'), 'Hidden while recording'),
    (Locale('ko'), '녹화 중에는 가려져요'),
  ]) {
    testWidgets('cover_text_en_ko (${locale.languageCode})', (tester) async {
      final guard = FakeScreenGuard(captured: true);
      await tester.pumpWidget(_app(guard, locale: locale));
      await _flush(tester);
      expect(tester.widget<Text>(find.byKey(_coverText)).data, expected);
    });
  }

  testWidgets('app_wraps_everything_in_capture_cover', (tester) async {
    // 실제 앱(ContactApp)이 가짜 감시를 받아 앱 전체를 감싸는지.
    final h = Harness();
    final gate = h.bootGate = Completer<void>();
    final guard = FakeScreenGuard();
    await tester.pumpWidget(
      ContactApp(
        controller: h.controller,
        clock: h.session.clock,
        screenGuard: guard,
      ),
    );
    await _flush(tester);
    expect(find.text('CONNECT'), findsOneWidget);
    guard.setCaptured(true);
    await _flush(tester);
    expect(find.byKey(_cover), findsOneWidget);
    expect(find.text('CONNECT'), findsNothing);
    guard.setCaptured(false);
    await _flush(tester);
    expect(find.text('CONNECT'), findsOneWidget);
    gate.complete();
    await Harness.settle(tester);
  });
}

/// 물음(isCaptured)의 답을 시험이 정할 때까지 붙잡아 두는 감시.
class _SlowGuard implements ScreenGuard {
  final StreamController<ScreenGuardEvent> controller =
      StreamController<ScreenGuardEvent>.broadcast();
  final Completer<bool> answer = Completer<bool>();

  @override
  Stream<ScreenGuardEvent> get events => controller.stream;

  @override
  Future<bool> isCaptured() => answer.future;
}
