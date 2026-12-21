// S6b 가 대화 엔진에 더한 것: 방 하나 요약 `chat(roomId)` 와 화면용 시계 `clock`(실제 DB 로 확인).

import 'package:flutter_test/flutter_test.dart';

import '../pairing/pairing_helpers.dart';
import 'chat_helpers.dart';

void main() {
  late FakeNet net;
  setUp(() => net = FakeNet());
  tearDown(() => net.dispose());

  test('chat_service_chat_by_room', () async {
    final p = await pair(net, ttl: 3600);
    final chat = p.chatA;
    // 메시지가 없는 방: 사라진 대화 모양(목록 한 줄과 같은 값).
    var s = (await chat.chat(p.roomA))!;
    expect(s.roomId, p.roomA);
    expect(s.name, '민지');
    expect(s.roomTtl, 3600);
    expect(s.peerGone, isFalse);
    expect(s.cleared, isTrue);

    await chat.sendText(p.roomA, '첫 줄\n둘째 줄');
    await settle(p.a);
    s = (await chat.chat(p.roomA))!;
    expect(s.cleared, isFalse);
    expect(s.preview, '첫 줄');
    expect(s.earliestTtl, 3600);
    final list = await chat.chats();
    final fromList = list.singleWhere((c) => c.roomId == p.roomA);
    expect(s.lastSortAt, fromList.lastSortAt);
    expect(s.earliestExpiresAt, fromList.earliestExpiresAt);

    // 더 보낼 수 없음 표시가 그대로 보인다.
    await p.a.boot.storage.rooms.setPeerGone(p.roomA, true);
    expect((await chat.chat(p.roomA))!.peerGone, isTrue);

    // 없는 방은 null.
    expect(await chat.chat('nope'), isNull);

    // 화면 시계는 저장소의(되감기 막기) 시계와 같다.
    expect(chat.clock, same(p.a.boot.storage.clock));
  });
}
