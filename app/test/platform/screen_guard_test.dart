// 캡처 감시 채널(Dart 쪽, S9a): 네이티브가 보내는 두 모양만 이벤트로 바꾸고,
// 이상한 값·오류·플러그인 없음에는 조용히(스트림을 끊지 않고) 넘어가는지 확인한다.

import 'package:contact/src/platform/screen_guard.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _codec = StandardMethodCodec();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const eventMethods = MethodChannel(MethodChannelScreenGuard.eventChannelName);
  const methods = MethodChannel(MethodChannelScreenGuard.methodChannelName);

  /// 네이티브가 이벤트 하나를 보낸 것처럼 한다.
  Future<void> nativeSends(ByteData? data) async {
    await messenger.handlePlatformMessage(
      MethodChannelScreenGuard.eventChannelName,
      data,
      (_) {},
    );
  }

  Future<void> nativeSendsValue(Object? value) =>
      nativeSends(_codec.encodeSuccessEnvelope(value));

  late List<String> nativeCalls;
  late List<FlutterErrorDetails> reported;
  FlutterExceptionHandler? oldOnError;

  setUp(() {
    nativeCalls = [];
    reported = [];
    oldOnError = FlutterError.onError;
    FlutterError.onError = reported.add;
  });

  tearDown(() {
    FlutterError.onError = oldOnError;
    messenger.setMockMethodCallHandler(eventMethods, null);
    messenger.setMockMethodCallHandler(methods, null);
  });

  void fakeNative({Object? captured = false}) {
    messenger.setMockMethodCallHandler(eventMethods, (call) async {
      nativeCalls.add(call.method);
      return null;
    });
    messenger.setMockMethodCallHandler(methods, (call) async {
      nativeCalls.add(call.method);
      return captured;
    });
  }

  test('screen_guard_channel_events_parsed', () async {
    fakeNative(captured: true);
    final guard = MethodChannelScreenGuard(isIOS: true);
    final got = <ScreenGuardEvent>[];
    final sub = guard.events.listen(got.add);
    await pumpEventQueue();
    expect(nativeCalls, ['listen']);

    await nativeSendsValue({'type': 'screenshot'});
    await nativeSendsValue({'type': 'captured', 'on': true});
    await nativeSendsValue({'type': 'captured', 'on': false});
    await pumpEventQueue();
    expect(got, const [
      ScreenshotTaken(),
      CaptureChanged(true),
      CaptureChanged(false),
    ]);

    expect(await guard.isCaptured(), isTrue);
    expect(nativeCalls.last, 'isCaptured');

    await sub.cancel();
    await pumpEventQueue();
    expect(nativeCalls.last, 'cancel');
    // 그만 들은 뒤 온 것은 아무 데도 가지 않는다.
    await nativeSendsValue({'type': 'screenshot'});
    await pumpEventQueue();
    expect(got, hasLength(3));

    // 다시 들으면 다시 listen 하고 받는다.
    final again = <ScreenGuardEvent>[];
    final sub2 = guard.events.listen(again.add);
    await pumpEventQueue();
    expect(nativeCalls.last, 'listen');
    await nativeSendsValue({'type': 'screenshot'});
    await pumpEventQueue();
    expect(again, const [ScreenshotTaken()]);
    await sub2.cancel();
    expect(reported, isEmpty);
  });

  test('screen_guard_bad_events_ignored', () async {
    fakeNative();
    final guard = MethodChannelScreenGuard(isIOS: true);
    final got = <ScreenGuardEvent>[];
    final errors = <Object>[];
    var done = false;
    final sub = guard.events.listen(
      got.add,
      onError: errors.add,
      onDone: () => done = true,
    );
    await pumpEventQueue();

    final bad = <Object?>[
      null,
      'screenshot',
      42,
      <Object?>['screenshot'],
      <String, Object?>{},
      {'type': 'unknown'},
      {'type': null},
      {'type': 'Screenshot'},
      {'type': 'screenshot', 'extra': 1},
      {'type': 'captured'},
      {'type': 'captured', 'on': 'true'},
      {'type': 'captured', 'on': 1},
      {'type': 'captured', 'on': null},
      {'type': 'captured', 'on': true, 'extra': 1},
      {'kind': 'captured', 'on': true},
      {1: 'screenshot'},
    ];
    for (final value in bad) {
      await nativeSendsValue(value);
    }
    // 오류 봉투, 깨진 바이트, 빈 바이트, "스트림 끝"(null).
    await nativeSends(_codec.encodeErrorEnvelope(code: 'x', message: 'm'));
    await nativeSends(ByteData.sublistView(Uint8List.fromList([0xFF, 1, 2])));
    await nativeSends(ByteData(0));
    await nativeSends(null);
    await pumpEventQueue();
    expect(got, isEmpty);
    expect(errors, isEmpty);
    expect(done, isFalse);

    // 그 뒤에도 스트림은 살아 있다.
    await nativeSendsValue({'type': 'captured', 'on': true});
    await pumpEventQueue();
    expect(got, const [CaptureChanged(true)]);
    await sub.cancel();
    expect(reported, isEmpty);
  });

  test('screen_guard_bad_isCaptured_values_are_false', () async {
    for (final value in <Object?>[null, 'true', 1, <String, Object?>{}]) {
      fakeNative(captured: value);
      expect(
        await MethodChannelScreenGuard(isIOS: true).isCaptured(),
        isFalse,
        reason: '$value',
      );
    }
    messenger.setMockMethodCallHandler(methods, (call) async {
      throw PlatformException(code: 'x');
    });
    expect(await MethodChannelScreenGuard(isIOS: true).isCaptured(), isFalse);
  });

  test('screen_guard_missing_plugin_is_quiet', () async {
    // iOS 인데 네이티브가 없음(핸들러 없음 → MissingPluginException).
    final guard = MethodChannelScreenGuard(isIOS: true);
    final got = <ScreenGuardEvent>[];
    final errors = <Object>[];
    final sub = guard.events.listen(got.add, onError: errors.add);
    await pumpEventQueue();
    expect(await guard.isCaptured(), isFalse);
    await sub.cancel();
    await pumpEventQueue();
    expect(got, isEmpty);
    expect(errors, isEmpty);
    // 앱 오류 보고(FlutterError)로도 올라가지 않는다.
    expect(reported, isEmpty);

    // listen·cancel 이 PlatformException 이어도 조용하다.
    messenger.setMockMethodCallHandler(eventMethods, (call) async {
      throw PlatformException(code: 'x');
    });
    final sub2 = guard.events.listen(got.add, onError: errors.add);
    await pumpEventQueue();
    await sub2.cancel();
    await pumpEventQueue();
    expect(errors, isEmpty);
    expect(reported, isEmpty);
  });

  test('screen_guard_android_never_calls_channel', () async {
    fakeNative(captured: true);
    final guard = MethodChannelScreenGuard(isIOS: false);
    final got = <ScreenGuardEvent>[];
    var done = false;
    guard.events.listen(got.add, onDone: () => done = true);
    await pumpEventQueue();
    expect(await guard.isCaptured(), isFalse);
    expect(nativeCalls, isEmpty);
    expect(got, isEmpty);
    expect(done, isTrue); // 빈 스트림
  });

  test('screen_guard_parse_event', () {
    expect(
      MethodChannelScreenGuard.parseEvent({'type': 'screenshot'}),
      const ScreenshotTaken(),
    );
    expect(
      MethodChannelScreenGuard.parseEvent({'type': 'captured', 'on': false}),
      const CaptureChanged(false),
    );
    expect(MethodChannelScreenGuard.parseEvent(null), isNull);
  });

  test('fake_screen_guard', () async {
    final fake = FakeScreenGuard();
    final got = <ScreenGuardEvent>[];
    final sub = fake.events.listen(got.add);
    fake.setCaptured(true);
    fake.emit(const ScreenshotTaken());
    await pumpEventQueue();
    expect(got, const [CaptureChanged(true), ScreenshotTaken()]);
    expect(await fake.isCaptured(), isTrue);
    expect(fake.isCapturedCalls, 1);
    await sub.cancel();
    expect(fake.hasListener, isFalse);
    await fake.close();
  });
}
