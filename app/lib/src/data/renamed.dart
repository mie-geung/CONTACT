// 상대 이름 바뀜 표시 줄(S11a 넓은 검정 6번, (제안)).
//
// 연결된 친구가 `profile` 로 이름을 바꾸면, 받는 쪽 방에 작은 회색 한 줄("Mia 님이 이름을 Mina(으)로 바꿨어요")을
// 메시지 행(종류 `renamed`)으로 남긴다. 다른 메시지처럼 방의 사라지는 시간이 지나면 지워진다. 상대가 `delete` 로
// 지울 수 없다(바꾼 흔적을 감추지 못하게 — 소리 없는 이름 바꾸기로 다른 친구를 흉내 내는 것을 막음).

import 'dart:convert';

/// 상대 이름 바뀜 표시 줄의 메시지 종류(S11a, (제안)).
const String renamedKind = 'renamed';

/// 상대의 `delete` 가 지울 수 있는 종류(글·사진).
const List<String> deletableKinds = ['text', 'photo'];

/// 이름 바뀜 줄의 내용: `{"from": 옛 이름, "to": 새 이름}` UTF-8(만료 칸 열쇠로 암호화해 저장됨).
List<int> encodeRenamed(String from, String to) =>
    utf8.encode(jsonEncode({'from': from, 'to': to}));

/// [encodeRenamed] 를 읽는다. 모양이 틀리면 null.
({String from, String to})? decodeRenamed(List<int>? body) {
  if (body == null) return null;
  try {
    final m = jsonDecode(utf8.decode(body));
    if (m is! Map) return null;
    final from = m['from'];
    final to = m['to'];
    if (from is! String || to is! String) return null;
    return (from: from, to: to);
  } on FormatException {
    return null;
  }
}
