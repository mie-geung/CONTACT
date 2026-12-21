// 영어·한국어 arb 파일이 서로 맞는지 확인한다.
// 키가 빠지거나 자리표시자({name} 같은 것)가 다르면 한쪽 언어 화면이 깨진다.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _load(String name) =>
    jsonDecode(File('lib/src/l10n/$name').readAsStringSync())
        as Map<String, dynamic>;

/// 메타 정보(@로 시작)를 뺀 실제 글자 키.
Set<String> _keys(Map<String, dynamic> arb) =>
    arb.keys.where((k) => !k.startsWith('@')).toSet();

/// 글자 안의 자리표시자 이름들. ICU 복수형 안쪽까지 단순하게 모은다.
Set<String> _placeholders(String text) =>
    RegExp(r'\{(\w+)').allMatches(text).map((m) => m.group(1)!).toSet();

void main() {
  final en = _load('app_en.arb');
  final ko = _load('app_ko.arb');

  test('언어 표시가 맞다', () {
    expect(en['@@locale'], 'en');
    expect(ko['@@locale'], 'ko');
  });

  test('en·ko 키 집합이 같다', () {
    expect(_keys(ko), _keys(en));
  });

  test('자리표시자가 같다', () {
    for (final key in _keys(en)) {
      expect(
        _placeholders(ko[key] as String),
        _placeholders(en[key] as String),
        reason: key,
      );
    }
  });

  test('빈 글자가 없다', () {
    for (final key in _keys(en)) {
      expect((en[key] as String).trim(), isNotEmpty, reason: 'en $key');
      expect((ko[key] as String).trim(), isNotEmpty, reason: 'ko $key');
    }
  });

  test('필수 글자: 앱 이름과 시작 화면 한 줄', () {
    expect(en['appTitle'], 'CONTACT');
    expect(ko['appTitle'], 'CONTACT');
    expect(en['tagline'], 'Make talk easy');
    expect(ko['tagline'], 'Make talk easy');
  });

  test('camera_notice_en_ko: 다른 카메라는 못 막는다는 안내(S9a, S11 에서 씀)', () {
    expect(
      en['captureCameraNotice'],
      "Photos taken with another device's camera can't be blocked.",
    );
    expect(ko['captureCameraNotice'], '다른 기기 카메라로 찍는 것은 막을 수 없어요.');
  });

  test('cover_text_en_ko: 녹화 가림 한 줄(S9a)', () {
    expect(en['captureCoverText'], 'Hidden while recording');
    expect(ko['captureCoverText'], '녹화 중에는 가려져요');
  });

  test('l10n_new_keys_en_ko: 대화 화면(S6b) 문구', () {
    const expected = {
      'chatsRingHint': [
        'The small ring shows time left until the next message disappears.',
        '오른쪽 작은 원은 가장 먼저 사라질 메시지까지 남은 시간이에요.',
      ],
      'chatsCleared': ['Chat cleared', '사라진 대화'],
      'timeYesterday': ['Yesterday', '어제'],
      'timeYesterdayAt': ['Yesterday {time}', '어제 {time}'],
      'timeWeekdayAt': ['{day} {time}', '{day} {time}'],
      'previewPhoto': ['Photo', '사진'],
      'roomInputHint': ['Message', '메시지'],
      'roomSend': ['Send', '보내기'],
      'roomSendFailed': ["Couldn't send. Tap to retry", '보내지 못했어요. 눌러서 다시'],
      'roomSendUnavailable': ["Couldn't send", '보내지 못했어요'],
      'roomTooLong': ['Message is too long', '글이 너무 길어요'],
      'roomPeerGone': [
        "Can't send to this person anymore",
        '이 친구에게는 더 보낼 수 없어요',
      ],
      'roomDeleteForEveryone': ['Delete for everyone', '모두에게서 지우기'],
      'roomDeleteThisDevice': ['Delete from this device', '이 기기에서 지우기'],
      'ringLabel': [
        'Time left until the next message disappears',
        '가장 먼저 사라질 메시지까지 남은 시간',
      ],
      'ringLessThanMinute': ['Less than a minute', '1분 미만'],
    };
    expected.forEach((key, v) {
      expect(en[key], v[0], reason: key);
      expect(ko[key], v[1], reason: key);
    });
    for (final key in ['ringMinutes', 'ringHours', 'ringDays']) {
      expect(en[key], contains('plural'), reason: key);
      expect(ko[key], contains('plural'), reason: key);
    }
  });
}
