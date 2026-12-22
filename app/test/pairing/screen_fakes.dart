// 친구 연결 화면 시험용 가짜(백엔드·카메라·공유 창·앱 링크).
// testWidgets 안에서 실제 DB(sqflite_common_ffi)를 쓰지 않는다(가짜 시간과 FFI 스레드가 섞이면 멈춤).
// 카드(서명 확인이 끝난 ContactCard)는 실제 암호로 만들되 testWidgets 바깥(setUpAll)에서 만든다.

import 'dart:async';

import 'package:contact/src/core/clock.dart';
import 'package:contact/src/crypto/bytes.dart';
import 'package:contact/src/crypto/card.dart';
import 'package:contact/src/crypto/identity.dart';
import 'package:contact/src/crypto/primitives.dart';
import 'package:contact/src/features/pairing/pairing_scope.dart';
import 'package:contact/src/features/photo/photo_picker.dart';
import 'package:contact/src/features/photo/photo_service.dart';
import 'package:contact/src/features/room/chat_service.dart';
import 'package:contact/src/features/safety/safety_service.dart';
import 'package:contact/src/features/pairing/pairing_service.dart';
import 'package:contact/src/features/pairing/plugins.dart';
import 'package:contact/src/l10n/app_localizations.dart';
import 'package:contact/src/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

/// 서명된 카드 하나(바이트 + 해석 결과).
class TestCard {
  TestCard(this.bytes, this.card);

  final List<int> bytes;
  final ContactCard card;

  /// 우리 웹 링크 모양(QR 글자와 같음).
  String link(String webBase) => cardWebLink(bytes, webBase);
}

/// 실제 서명으로 카드를 만든다(testWidgets 바깥에서 부를 것).
Future<TestCard> makeTestCard({
  required CardKind kind,
  required String name,
  IdentityKeys? keys,
  int ttl = 86400,
}) async {
  final k = keys ?? await IdentityKeys.generate();
  final other = await IdentityKeys.generate();
  final bytes = await buildCard(
    me: k,
    kind: kind,
    opkId: randomBytes(16),
    opkPub: other.public.dhPub,
    token: SecretBytes(randomBytes(32)),
    ttl: ttl,
    issuedMs: DateTime.utc(2026, 12, 21, 9).millisecondsSinceEpoch,
    name: name,
  );
  return TestCard(bytes, await parseCard(bytes));
}

/// 메모리 가짜 백엔드. 부른 기록을 남기고, 문(Completer)으로 결과를 붙잡을 수 있다.
class FakeBackend implements PairingBackend {
  FakeBackend({this.name = 'Mina', this.clock});

  String name;
  final Clock? clock;
  final StreamController<RoomChange> _changes =
      StreamController<RoomChange>.broadcast();

  // --- QR
  int qrCalls = 0;
  Completer<void>? qrGate;
  bool qrFails = false;
  final List<MyQr> qrs = [];

  // --- 초대
  int inviteCalls = 0;
  Completer<void>? inviteGate;
  Object? inviteError;
  String inviteLink = 'https://contact.example/contact/i/#invite';

  // --- 판정·연결
  final List<String> checked = [];
  CardCheck Function(String text)? onCheck;
  int connects = 0;
  Completer<void>? connectGate;
  Object? connectError;
  String connectRoom = 'room-new';

  // --- 방
  final Map<String, RoomSummary> roomsById = {};

  void addRoom(RoomSummary r) => roomsById[r.id] = r;

  void emit(RoomChange c) => _changes.add(c);

  // --- 대화(S6a): 화면 시험은 아직 쓰지 않음(S6b 가 가짜를 넣음).
  @override
  ChatService? chat;

  /// 안전·설정(S11a). 시험이 넣으면 대화 목록 톱니·방 머리 메뉴가 생긴다.
  @override
  SafetyService? safety;

  /// 사진(S7). 없으면 방 화면이 + 버튼을 숨긴다.
  @override
  PhotoService? photos;

  @override
  Future<String> myName() async => name;

  @override
  Future<MyQr> createQr() async {
    qrCalls++;
    final gate = qrGate;
    if (gate != null) await gate.future;
    if (qrFails) throw const PairingException(PairingError.storage);
    final now = (clock ?? const SystemClock()).now().millisecondsSinceEpoch;
    final q = MyQr(
      text: 'https://contact.example/contact/i/#qr$qrCalls',
      opkId: 'opk$qrCalls',
      validUntilMs: now + qrCardLifetime.inMilliseconds,
      name: name,
    );
    qrs.add(q);
    return q;
  }

  @override
  Future<String> createInviteLink() async {
    inviteCalls++;
    final gate = inviteGate;
    if (gate != null) await gate.future;
    final e = inviteError;
    if (e != null) throw e;
    return inviteLink;
  }

  @override
  Future<CardCheck> check(String text) async {
    checked.add(text);
    final f = onCheck;
    return f == null ? const CardInvalid() : f(text);
  }

  @override
  Future<String> connect(ContactCard card) async {
    connects++;
    final gate = connectGate;
    if (gate != null) await gate.future;
    final e = connectError;
    if (e != null) throw e;
    roomsById.putIfAbsent(
      connectRoom,
      () => RoomSummary(id: connectRoom, name: card.name, ttl: card.ttl),
    );
    return connectRoom;
  }

  @override
  Future<List<RoomSummary>> rooms() async => roomsById.values.toList();

  @override
  Future<RoomSummary?> room(String id) async => roomsById[id];

  @override
  Stream<RoomChange> get changes => _changes.stream;

  final List<bool> foreground = [];

  @override
  void setForeground(bool fg) => foreground.add(fg);

  bool closed = false;

  /// 있으면 [close] 가 이것이 끝날 때까지 기다린다(모두 지우기 중인 순간을 붙잡아 시험).
  Completer<void>? closeGate;

  @override
  Future<void> close() async {
    closed = true;
    final gate = closeGate;
    if (gate != null) await gate.future;
    await _changes.close();
  }
}

/// 가짜 카메라: 화면에 빈 상자를 두고, 시험이 [scan]·[deny]·[fail] 로 결과를 넣는다.
class FakeScanner implements QrScannerFactory {
  ValueChanged<String>? _onCode;
  VoidCallback? _onDenied;
  VoidCallback? _onUnavailable;

  void scan(String text) => _onCode?.call(text);

  void deny() => _onDenied?.call();

  /// 권한 말고 다른 카메라 오류(카메라 없음·사용 중 등).
  void fail() => _onUnavailable?.call();

  @override
  Widget build({
    required ValueChanged<String> onCode,
    required VoidCallback onDenied,
    required VoidCallback onUnavailable,
  }) {
    _onCode = onCode;
    _onDenied = onDenied;
    _onUnavailable = onUnavailable;
    return const SizedBox.expand(key: Key('fake.camera'));
  }
}

class FakeShare implements ShareSheet {
  final List<String> shared = [];

  @override
  Future<void> shareText(String text) async => shared.add(text);
}

class FakeLinks implements AppLinkSource {
  FakeLinks({this.initial});

  String? initial;
  final StreamController<String> controller =
      StreamController<String>.broadcast();

  @override
  Future<String?> initialLink() async => initial;

  @override
  Stream<String> get links => controller.stream;
}

/// 가짜 플러그인 한 벌.
class FakePlugins {
  FakePlugins({String? initialLink}) : links = FakeLinks(initial: initialLink);

  final FakeScanner scanner = FakeScanner();
  final FakeShare share = FakeShare();
  final FakeLinks links;

  /// 사진 고르기(S7). 없으면 방 화면이 + 버튼을 숨긴다.
  PhotoPicker? photos;

  PairingPlugins get plugins => PairingPlugins(
    scanner: scanner,
    share: share,
    links: links,
    photos: photos,
  );
}

/// 화면 하나를 친구 연결 기능과 함께 띄운다(Navigator 바깥에 PairingScope).
Widget pairingApp({
  required Widget home,
  required FakeBackend backend,
  required FakePlugins plugins,
  required Clock clock,
  Locale locale = const Locale('en'),
}) {
  return Provider<Clock>.value(
    value: clock,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(),
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => Provider<PairingScope?>.value(
        value: PairingScope(backend: backend, plugins: plugins.plugins),
        child: child,
      ),
      home: home,
    ),
  );
}
