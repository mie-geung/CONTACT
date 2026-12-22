// 대화 화면(S6b) 시험용 가짜 대화 엔진과 화면 띄우기 도우미.
// 실제 DB·암호 없이 메모리에서 방·메시지를 들고, 부른 기록을 남기고, 결과를 정할 수 있다.

import 'dart:async';

import 'package:contact/src/core/clock.dart';
import 'package:contact/src/features/room/chat_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../pairing/screen_fakes.dart';

/// 기준 시각(기기 시간대 2026-12-21 15:12 — 디자인의 "3:12 PM").
DateTime baseLocal() => DateTime(2026, 12, 21, 15, 12);

/// 메모리 가짜 대화 엔진.
class FakeChatService implements ChatService {
  FakeChatService(this.clock);

  @override
  final FakeClock clock;

  final StreamController<ChatChange> _changes =
      StreamController<ChatChange>.broadcast();

  /// 방 요약(목록 순서 = 넣은 순서, 엔진이 정렬했다고 본다).
  final List<ChatSummary> summaries = [];

  /// 방마다 메시지(화면 순서).
  final Map<String, List<ChatMessage>> roomMessages = {};

  // 부른 기록.
  final List<String> sent = [];
  final List<String> retried = [];
  final List<String> deleted = [];
  int chatsCalls = 0;
  int messagesCalls = 0;

  /// 다음 보내기 결과.
  SendResult sendResult = SendResult.queued;

  /// 보내기를 붙잡는 문(열릴 때까지 기다림).
  Completer<void>? sendGate;

  /// 지우기 결과.
  DeleteResult deleteResult = DeleteResult.everyone;

  /// 시간 바꾸기 부른 기록(S8): "request:3600", "accept", "decline", "cancel".
  final List<String> timerCalls = [];

  /// 시간 바꾸기 결과(S8).
  TimerResult timerResult = TimerResult.queued;

  /// 시간 바꾸기를 붙잡는 문(열릴 때까지 기다림, S8 넓은 검정 6번 시험).
  Completer<void>? timerGate;

  Future<TimerResult> _timer(String call) async {
    timerCalls.add(call);
    final gate = timerGate;
    if (gate != null) await gate.future;
    return timerResult;
  }

  /// 이 값이 있으면 `chats()` 가 이것을 던진다(목록 읽기 실패 시험).
  Object? chatsError;

  /// 메시지 읽기를 붙잡는 문.
  Completer<void>? messagesGate;

  int get nowMs => clock.now().millisecondsSinceEpoch;

  void emit([String? roomId]) => _changes.add(ChatChange(roomId: roomId));

  void addRoom(ChatSummary s, [List<ChatMessage> messages = const []]) {
    summaries.add(s);
    roomMessages[s.roomId] = [...messages];
  }

  /// 방 요약 하나를 바꾼다.
  void replaceRoom(ChatSummary s) {
    final i = summaries.indexWhere((e) => e.roomId == s.roomId);
    summaries[i] = s;
  }

  @override
  Stream<ChatChange> get changes => _changes.stream;

  @override
  Future<List<ChatSummary>> chats() async {
    chatsCalls++;
    final err = chatsError;
    if (err != null) throw err;
    return [...summaries];
  }

  @override
  Future<ChatSummary?> chat(String roomId) async {
    for (final s in summaries) {
      if (s.roomId == roomId) return s;
    }
    return null;
  }

  @override
  Future<List<ChatMessage>> messages(String roomId) async {
    messagesCalls++;
    final gate = messagesGate;
    if (gate != null) await gate.future;
    final now = nowMs;
    return [
      for (final m in roomMessages[roomId] ?? const <ChatMessage>[])
        if (m.expiresAt > now) m,
    ];
  }

  @override
  Future<TimerResult> requestTimer(String roomId, int to) async {
    return _timer('request:$to');
  }

  @override
  Future<TimerResult> acceptTimer(String roomId) async {
    return _timer('accept');
  }

  @override
  Future<TimerResult> declineTimer(String roomId) async {
    return _timer('decline');
  }

  @override
  Future<TimerResult> cancelTimer(String roomId) async {
    return _timer('cancel');
  }

  /// 캡처 알림 보낸 기록(S9b): 방 ID.
  final List<String> screenshots = [];

  /// 캡처 알림 결과(S9b).
  SendResult screenshotResult = SendResult.queued;

  @override
  Future<SendResult> sendScreenshot(String roomId) async {
    screenshots.add(roomId);
    return screenshotResult;
  }

  @override
  Future<SendResult> sendText(String roomId, String text) async {
    sent.add(text);
    final gate = sendGate;
    if (gate != null) await gate.future;
    if (text.trim().isEmpty) return SendResult.empty;
    final r = sendResult;
    if (r == SendResult.queued) {
      final now = nowMs;
      roomMessages[roomId]!.add(
        msg(
          's${sent.length}',
          fromMe: true,
          body: text.trim(),
          sortAt: now,
          status: MessageStatus.sending,
        ),
      );
    }
    return r;
  }

  @override
  Future<SendResult> retry(String messageId) async {
    retried.add(messageId);
    return SendResult.queued;
  }

  @override
  Future<DeleteResult> deleteForEveryone(String messageId) async {
    deleted.add(messageId);
    final r = deleteResult;
    if (r != DeleteResult.failed) {
      for (final l in roomMessages.values) {
        l.removeWhere((m) => m.id == messageId);
      }
    }
    return r;
  }

  /// 메시지 하나를 만든다(기본: 지금 보낸, 24시간 방).
  ChatMessage msg(
    String id, {
    bool fromMe = false,
    String body = 'hi',
    int? sortAt,
    int? expiresAt,
    int? ttl = 86400,
    String? status,
    int? sendingSince,
    String kind = 'text',
    ChatPhoto? photo,
  }) {
    final at = sortAt ?? nowMs;
    return ChatMessage(
      id: id,
      fromMe: fromMe,
      kind: kind,
      body: body,
      sortAt: at,
      createdAt: at,
      expiresAt: expiresAt ?? at + (ttl ?? 86400) * 1000,
      ttl: ttl,
      status: status ?? (fromMe ? MessageStatus.sent : MessageStatus.received),
      sendingSince: fromMe ? (sendingSince ?? at) : null,
      photo: photo,
    );
  }

  Future<void> close() => _changes.close();
}

/// 방 요약 하나.
ChatSummary summary(
  String id,
  String name, {
  int roomTtl = 86400,
  bool peerGone = false,
  int roomCreated = 0,
  String? lastKind,
  String? preview,
  int? lastSortAt,
  int? earliestExpiresAt,
  int? earliestTtl,
  int? pendingTo,
  bool pendingFromMe = false,
  int? pendingExpiresAt,
}) => ChatSummary(
  roomId: id,
  name: name,
  roomTtl: roomTtl,
  peerGone: peerGone,
  roomCreated: roomCreated,
  lastKind: lastKind,
  preview: preview,
  lastSortAt: lastSortAt,
  earliestExpiresAt: earliestExpiresAt,
  earliestTtl: earliestTtl,
  pendingTo: pendingTo,
  pendingFromMe: pendingFromMe,
  pendingExpiresAt: pendingExpiresAt,
);

/// 화면 시험 묶음: 가짜 시계·엔진·백엔드.
class ChatHarness {
  ChatHarness() : clock = FakeClock(baseLocal()) {
    chat = FakeChatService(clock);
    backend = FakeBackend(clock: clock)..chat = chat;
  }

  final FakeClock clock;
  late final FakeChatService chat;
  late final FakeBackend backend;
  final FakePlugins plugins = FakePlugins();

  /// 화면을 띄운다.
  Future<void> show(
    WidgetTester tester,
    Widget home, {
    Locale locale = const Locale('en'),
    double textScale = 1.0,
    Size? size,
  }) async {
    if (size != null) {
      tester.view.physicalSize = size * tester.view.devicePixelRatio;
      addTearDown(tester.view.resetPhysicalSize);
    }
    if (textScale != 1.0) {
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    }
    await tester.pumpWidget(
      pairingApp(
        home: home,
        backend: backend,
        plugins: plugins,
        clock: clock,
        locale: locale,
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  /// 시계와 타이머를 함께 [d] 만큼 보낸다.
  Future<void> advance(WidgetTester tester, Duration d) async {
    clock.advance(d);
    await tester.pump(d);
    await tester.pump();
  }
}
