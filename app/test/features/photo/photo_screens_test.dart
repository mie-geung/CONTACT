// 사진 화면(S7) 위젯 시험: 화면 6(보내기)·7(보기) 글자, + 버튼 흐름, 사진 말풍선(회색 상자·사진), 보기 화면이
// 만료·지우기 때 닫힘, 이미지 캐시에서 빠짐.

import 'dart:async';
import 'dart:typed_data';

import 'package:contact/src/features/photo/photo_picker.dart';
import 'package:contact/src/features/photo/photo_prepare.dart';
import 'package:contact/src/features/photo/photo_send_screen.dart';
import 'package:contact/src/features/photo/photo_service.dart';
import 'package:contact/src/features/photo/photo_view_screen.dart';
import 'package:contact/src/features/room/chat_service.dart';
import 'package:contact/src/features/room/photo_bubble.dart';
import 'package:contact/src/features/room/room_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../photo/photo_test_helpers.dart';
import '../chat_fakes.dart';

Finder _k(String key) => find.byKey(ValueKey(key));

/// 가짜 사진 고르기: 정한 바이트(또는 취소)를 돌려준다.
class FakePhotoPicker implements PhotoPicker {
  Uint8List? next;
  Object? error;
  int picks = 0;
  int cleans = 0;

  @override
  Future<Uint8List?> pick() async {
    picks++;
    final e = error;
    if (e != null) throw e;
    final n = next;
    return n == null ? null : Uint8List.fromList(n);
  }

  @override
  Future<void> cleanTemp() async => cleans++;
}

/// 가짜 사진 기능: 보낸 것을 적고, 메시지 ID 마다 JPEG 를 돌려준다.
class FakePhotoService implements PhotoService {
  final Map<String, Uint8List> files = {};
  final List<(String, int, int)> sent = [];
  SendResult result = SendResult.queued;
  int opens = 0;

  @override
  Future<SendResult> sendPhoto(String roomId, PreparedPhoto photo) async {
    sent.add((roomId, photo.width, photo.height));
    return result;
  }

  @override
  Future<Uint8List?> open(String messageId) async {
    opens++;
    final f = files[messageId];
    return f == null ? null : Uint8List.fromList(f);
  }
}

void main() {
  late ChatHarness h;
  late FakePhotoService photos;
  late FakePhotoPicker picker;
  setUp(() {
    h = ChatHarness();
    photos = FakePhotoService();
    picker = FakePhotoPicker();
  });

  void withPhotos() {
    h.backend.photos = photos;
    h.plugins.photos = picker;
  }

  Future<void> openRoom(WidgetTester tester, {Locale? locale}) => h.show(
    tester,
    const RoomScreen(roomId: 'r'),
    locale: locale ?? const Locale('en'),
  );

  // 디코드가 실제로 끝나도록 실제 시간을 조금 흘린다.
  Future<void> settleImages(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
  }

  group('화면 6 보내기', () {
    Future<void> showSend(
      WidgetTester tester, {
      required int ttl,
      Locale locale = const Locale('en'),
      Future<SendResult> Function()? send,
    }) async {
      await h.show(
        tester,
        Builder(
          builder: (context) => Center(
            child: TextButton(
              key: const Key('go'),
              onPressed: () => Navigator.of(context).push<bool>(
                MaterialPageRoute(
                  builder: (_) => PhotoSendScreen(
                    photo: PreparedPhoto(
                      jpeg: testJpeg(30, 40),
                      width: 30,
                      height: 40,
                    ),
                    ttl: ttl,
                    send: send ?? () async => SendResult.queued,
                  ),
                ),
              ),
              child: const Text('go'),
            ),
          ),
        ),
        locale: locale,
      );
      await tester.tap(_k('go'));
      await tester.pumpAndSettle();
    }

    testWidgets('photo_screens_texts_en_ko (화면 6)', (tester) async {
      await showSend(tester, ttl: 86400);
      expect(
        find.text('Disappears after 24 hours. It can\'t be saved.'),
        findsOneWidget,
      );
      expect(find.text('Send'), findsOneWidget);
      expect(find.bySemanticsLabel('Close'), findsOneWidget);
      await tester.tap(_k('photoSend.close'));
      await tester.pumpAndSettle();

      await showSend(tester, ttl: 86400, locale: const Locale('ko'));
      expect(find.text('24시간 뒤 사라지고, 받은 사람은 저장할 수 없어요.'), findsOneWidget);
      expect(find.text('보내기'), findsOneWidget);
      await tester.tap(_k('photoSend.close'));
      await tester.pumpAndSettle();

      await showSend(tester, ttl: 3600, locale: const Locale('ko'));
      expect(find.text('1시간 뒤 사라지고, 받은 사람은 저장할 수 없어요.'), findsOneWidget);
      await tester.tap(_k('photoSend.close'));
      await tester.pumpAndSettle();
      await showSend(tester, ttl: 604800);
      expect(
        find.text('Disappears after 7 days. It can\'t be saved.'),
        findsOneWidget,
      );
    });

    testWidgets('보내기 실패면 한 줄, 다시 눌러 성공하면 닫힘', (tester) async {
      var results = [SendResult.unavailable, SendResult.queued];
      var calls = 0;
      await showSend(
        tester,
        ttl: 86400,
        send: () async {
          calls++;
          return results.removeAt(0);
        },
      );
      await tester.tap(_k('photoSend.send'));
      await tester.pumpAndSettle();
      expect(find.text("Couldn't send"), findsOneWidget);
      expect(_k('photoSend.image'), findsOneWidget);
      await tester.tap(_k('photoSend.send'));
      await tester.pumpAndSettle();
      expect(calls, 2);
      expect(_k('photoSend.image'), findsNothing);
      results = [];
    });

    testWidgets('보내는 동안은 버튼이 꺼지고 닫히지 않음', (tester) async {
      final gate = Completer<SendResult>();
      await showSend(tester, ttl: 86400, send: () => gate.future);
      await tester.tap(_k('photoSend.send'));
      await tester.pump();
      await tester.tap(_k('photoSend.close'));
      await tester.pump();
      expect(_k('photoSend.image'), findsOneWidget);
      gate.complete(SendResult.recipientGone);
      await tester.pumpAndSettle();
      expect(find.text("Can't send to this person anymore"), findsOneWidget);
    });
  });

  group('방의 + 버튼', () {
    testWidgets('사진 기능이 없으면 + 가 없음', (tester) async {
      h.chat.addRoom(summary('r', 'Mia'));
      await openRoom(tester);
      expect(_k('room.photo'), findsNothing);
    });

    testWidgets('plus_button_picks_and_opens_send_screen', (tester) async {
      withPhotos();
      h.chat.addRoom(summary('r', 'Mia'));
      await openRoom(tester);
      expect(_k('room.photo'), findsOneWidget);
      expect(find.bySemanticsLabel('Photo'), findsOneWidget);

      // 취소하면 아무 일 없음.
      await tester.tap(_k('room.photo'));
      await tester.pumpAndSettle();
      expect(picker.picks, 1);
      expect(_k('photoSend.send'), findsNothing);

      // 사진을 고르면 준비(다른 isolate) 뒤 화면 6.
      picker.next = testJpeg(40, 30, gps: true);
      await tester.tap(_k('room.photo'));
      for (var i = 0; i < 40 && _k('photoSend.send').evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(_k('photoSend.send'), findsOneWidget);
      await tester.tap(_k('photoSend.send'));
      await tester.pumpAndSettle();
      expect(photos.sent, [('r', 40, 30)]);
      expect(_k('photoSend.send'), findsNothing);
    });

    testWidgets('읽을 수 없는 사진은 한 줄 (en)', (tester) async {
      withPhotos();
      h.chat.addRoom(summary('r', 'Mia'));
      picker.next = Uint8List.fromList(List.filled(100, 7));
      await openRoom(tester);
      await tester.tap(_k('room.photo'));
      for (var i = 0; i < 20 && _k('room.notice').evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
      expect(find.text("This photo can't be sent."), findsOneWidget);
      expect(photos.sent, isEmpty);
    });

    testWidgets('읽을 수 없는 사진 한 줄 (ko)', (tester) async {
      withPhotos();
      h.chat.addRoom(summary('r', 'Mia'));
      picker.next = Uint8List.fromList(List.filled(100, 7));
      await openRoom(tester, locale: const Locale('ko'));
      await tester.tap(_k('room.photo'));
      for (var i = 0; i < 20 && _k('room.notice').evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
      expect(find.text('이 사진은 보낼 수 없어요'), findsOneWidget);
    });

    testWidgets('고르기에서 예상 못 한 오류가 나도 같은 한 줄 (S7 고침 7)', (tester) async {
      withPhotos();
      h.chat.addRoom(summary('r', 'Mia'));
      picker.error = StateError('plugin');
      await openRoom(tester);
      await tester.tap(_k('room.photo'));
      await tester.pumpAndSettle();
      expect(find.text("This photo can't be sent."), findsOneWidget);
      expect(photos.sent, isEmpty);
    });
  });

  group('사진 말풍선·화면 7', () {
    ChatMessage photoMsg({
      String id = 'p1',
      bool ready = true,
      bool fromMe = false,
      int? expiresAt,
    }) => h.chat.msg(
      id,
      kind: 'photo',
      body: '',
      fromMe: fromMe,
      expiresAt: expiresAt,
      photo: ChatPhoto(width: 300, height: 400, ready: ready),
    );

    testWidgets('받기 전에는 회색 상자, 눌러도 열리지 않음', (tester) async {
      withPhotos();
      h.chat.addRoom(summary('r', 'Mia'), [photoMsg(ready: false)]);
      await openRoom(tester);
      final bubble = tester.state<PhotoBubbleState>(find.byType(PhotoBubble));
      expect(bubble.provider, isNull);
      expect(photos.opens, 0);
      await tester.tap(find.byType(PhotoBubble));
      await tester.pumpAndSettle();
      expect(_k('photoView.notice'), findsNothing);
      // 크기: 너비 = 화면의 50%, 세로 사진은 높이 = 너비 × 4/3.
      final size = tester.getSize(find.byType(PhotoBubble));
      final screenW =
          tester.view.physicalSize.width / tester.view.devicePixelRatio;
      expect(size.width, closeTo(screenW * 0.5, 0.5));
      expect(size.height, closeTo(screenW * 0.5 * 4 / 3, 0.5));
    });

    testWidgets('photo_view_closes_at_expiry (화면 7 글자·만료 때 닫힘)', (
      tester,
    ) async {
      withPhotos();
      final exp = h.chat.nowMs + 2 * 60 * 1000;
      photos.files['p1'] = testJpeg(30, 40);
      h.chat.addRoom(summary('r', 'Mia'), [photoMsg(expiresAt: exp)]);
      await openRoom(tester);
      await settleImages(tester);
      await tester.tap(find.byType(PhotoBubble));
      await tester.pumpAndSettle();
      await settleImages(tester);
      expect(find.text("Can't be saved or shared"), findsOneWidget);
      expect(_k('photoView.name'), findsOneWidget);
      expect(find.text('Mia'), findsWidgets);
      expect(find.text('3:12\u202fPM'), findsOneWidget);
      expect(_k('photoView.image'), findsOneWidget);
      // 만료 → 바로 닫힘.
      await h.advance(tester, const Duration(minutes: 2));
      await tester.pumpAndSettle();
      expect(_k('photoView.notice'), findsNothing);
      expect(find.byType(PhotoBubble), findsNothing);
    });

    testWidgets('화면 7 한국어 글자, 지워지면 닫힘', (tester) async {
      withPhotos();
      photos.files['p1'] = testJpeg(30, 40);
      h.chat.addRoom(summary('r', 'Mia'), [photoMsg(fromMe: true)]);
      await openRoom(tester, locale: const Locale('ko'));
      await settleImages(tester);
      await tester.tap(find.byType(PhotoBubble));
      await tester.pumpAndSettle();
      expect(find.text('저장하거나 공유할 수 없어요'), findsOneWidget);
      // 내 사진에는 상대 이름을 쓰지 않는다(상대가 보낸 것처럼 읽히지 않게, 제안).
      expect(tester.widget<Text>(_k('photoView.name')).data, '');
      // 상대의 delete 등으로 방에서 빠짐.
      h.chat.roomMessages['r']!.clear();
      h.chat.emit('r');
      await tester.pumpAndSettle();
      expect(_k('photoView.notice'), findsNothing);
    });

    testWidgets('photo_image_cache_evicted (말풍선이 사라지면 캐시에서 빠짐)', (
      tester,
    ) async {
      withPhotos();
      final exp = h.chat.nowMs + 60 * 1000;
      photos.files['p1'] = testJpeg(30, 40);
      h.chat.addRoom(summary('r', 'Mia'), [photoMsg(expiresAt: exp)]);
      await openRoom(tester);
      await settleImages(tester);
      final state = tester.state<PhotoBubbleState>(find.byType(PhotoBubble));
      final provider = state.provider;
      expect(provider, isNotNull);
      final key = await tester.runAsync(
        () => provider!.obtainKey(ImageConfiguration.empty),
      );
      final cache = PaintingBinding.instance.imageCache;
      expect(cache.statusForKey(key!).untracked, isFalse);
      // 만료 → 말풍선이 빠지고 캐시에서도 빠진다.
      await h.advance(tester, const Duration(minutes: 1));
      await tester.pumpAndSettle();
      await settleImages(tester);
      expect(find.byType(PhotoBubble), findsNothing);
      expect(cache.statusForKey(key).untracked, isTrue);
    });

    testWidgets('보기 화면은 줄여서 푼다(디코드 크기 ≤ 4000, S7 고침 3)', (tester) async {
      withPhotos();
      photos.files['p1'] = testJpeg(30, 40);
      h.chat.addRoom(summary('r', 'Mia'), [photoMsg()]);
      await openRoom(tester);
      await settleImages(tester);
      await tester.tap(find.byType(PhotoBubble));
      await tester.pumpAndSettle();
      await settleImages(tester);
      final image = tester.widget<Image>(_k('photoView.image'));
      final p = image.image;
      expect(p, isA<ResizeImage>());
      final r = p as ResizeImage;
      expect(r.width, isNotNull);
      expect(r.height, isNotNull);
      expect(r.width! <= photoViewMaxDecodeSide, isTrue);
      expect(r.policy, ResizeImagePolicy.fit);
      expect(r.allowUpscaling, isFalse);
    });

    test('photoViewDecodeSide: 화면 긴 변 × dpr × 2, 최대 4000', () {
      expect(
        photoViewDecodeSide(
          const MediaQueryData(size: Size(400, 800), devicePixelRatio: 2),
        ),
        3200,
      );
      expect(
        photoViewDecodeSide(
          const MediaQueryData(size: Size(500, 1000), devicePixelRatio: 3),
        ),
        photoViewMaxDecodeSide,
      );
    });

    testWidgets('보기 화면을 닫으면 이미지 캐시가 빔', (tester) async {
      withPhotos();
      photos.files['p1'] = testJpeg(30, 40);
      h.chat.addRoom(summary('r', 'Mia'), [photoMsg()]);
      await openRoom(tester);
      await settleImages(tester);
      await tester.tap(find.byType(PhotoBubble));
      await tester.pumpAndSettle();
      await settleImages(tester);
      await tester.tap(_k('photoView.close'));
      await tester.pumpAndSettle();
      final cache = PaintingBinding.instance.imageCache;
      expect(cache.currentSize, 0);
      expect(cache.liveImageCount, 0);
    });
  });
}
