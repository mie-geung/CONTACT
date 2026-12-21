// 시각 글자·남은 시간 글자(S6b, 순수 함수).

import 'package:contact/src/features/room/time_label.dart';
import 'package:contact/src/l10n/app_localizations.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';

void main() {
  late AppLocalizations en;
  late AppLocalizations ko;
  setUpAll(() async {
    await initializeDateFormatting();
    en = lookupAppLocalizations(const Locale('en'));
    ko = lookupAppLocalizations(const Locale('ko'));
  });

  group('chats_time_label_today_yesterday_weekday_date_en_ko', () {
    // 2026-12-21 은 월요일.
    final now = DateTime(2026, 12, 21, 0, 5);

    test('오늘(자정 직후)·미래는 시각', () {
      final at = DateTime(2026, 12, 21, 0, 1);
      expect(chatListTime(at, now, en), DateFormat.jm('en').format(at));
      // 영어는 "12:01" 와 "AM" 사이가 좁은 공백(U+202F).
      expect(chatListTime(at, now, en), '12:01\u202FAM');
      expect(chatListTime(at, now, ko), '오전 12:01');
      final future = DateTime(2026, 12, 23, 15, 12);
      expect(chatListTime(future, now, en), '3:12\u202FPM');
    });

    test('자정 직전(10분 전)은 어제', () {
      final at = DateTime(2026, 12, 20, 23, 55);
      expect(chatListTime(at, now, en), 'Yesterday');
      expect(chatListTime(at, now, ko), '어제');
    });

    test('2~6일 전은 요일', () {
      expect(chatListTime(DateTime(2026, 12, 19, 9), now, en), 'Saturday');
      expect(chatListTime(DateTime(2026, 12, 15, 9), now, en), 'Tuesday');
      expect(chatListTime(DateTime(2026, 12, 15, 9), now, ko), '화요일');
    });

    test('7일 이상 전은 날짜', () {
      expect(chatListTime(DateTime(2026, 12, 14, 23, 59), now, en), 'Dec 14');
      expect(chatListTime(DateTime(2026, 12, 14, 23, 59), now, ko), '12월 14일');
    });
  });

  test('time_label_calendar_days_not_24h', () {
    // 서머타임이 시작되는 날(미국 2026-03-08, 하루가 23시간)을 지역 값으로 만든다. 계산은 달력 날짜만 본다.
    expect(
      calendarDaysBefore(
        DateTime(2026, 3, 9, 0, 30),
        DateTime(2026, 3, 8, 0, 45),
      ),
      1,
    );
    // 24시간이 안 되어도 날짜가 바뀌면 어제(ms ÷ 하루로 재면 0일이 나오는 경우).
    expect(
      calendarDaysBefore(
        DateTime(2026, 3, 9, 0, 1),
        DateTime(2026, 3, 8, 23, 59),
      ),
      1,
    );
    // 24시간이 넘어도 같은 날짜 차이면 그대로(가을 서머타임 끝, 하루가 25시간).
    expect(
      calendarDaysBefore(
        DateTime(2026, 11, 2, 23, 59),
        DateTime(2026, 11, 1, 0, 0),
      ),
      1,
    );
    expect(
      calendarDaysBefore(DateTime(2026, 12, 21), DateTime(2026, 12, 21, 23)),
      0,
    );
    expect(
      calendarDaysBefore(DateTime(2026, 12, 21), DateTime(2026, 12, 22)),
      -1,
    );
    // 해가 바뀜.
    expect(
      calendarDaysBefore(
        DateTime(2027, 1, 1, 0, 1),
        DateTime(2026, 12, 31, 23),
      ),
      1,
    );
  });

  test('separator_time_formats', () {
    final now = DateTime(2026, 12, 21, 15, 12);
    expect(
      separatorTime(DateTime(2026, 12, 21, 15, 12), now, en),
      '3:12\u202FPM',
    );
    expect(separatorTime(DateTime(2026, 12, 21, 15, 12), now, ko), '오후 3:12');
    expect(
      separatorTime(DateTime(2026, 12, 20, 16, 10), now, en),
      'Yesterday 4:10\u202FPM',
    );
    expect(
      separatorTime(DateTime(2026, 12, 20, 16, 10), now, ko),
      '어제 오후 4:10',
    );
    expect(
      separatorTime(DateTime(2026, 12, 15, 16, 10), now, en),
      'Tuesday 4:10\u202FPM',
    );
    expect(
      separatorTime(DateTime(2026, 12, 15, 16, 10), now, ko),
      '화요일 오후 4:10',
    );
    expect(
      separatorTime(DateTime(2026, 12, 14, 16, 10), now, en),
      'Dec 14 4:10\u202FPM',
    );
    expect(
      separatorTime(DateTime(2026, 12, 14, 16, 10), now, ko),
      '12월 14일 오후 4:10',
    );
  });

  test('needs_separator_5min', () {
    expect(needsSeparator(null, 0), isTrue);
    expect(needsSeparator(0, 5 * 60 * 1000), isFalse);
    expect(needsSeparator(0, 5 * 60 * 1000 + 1), isTrue);
  });

  test('remaining_text_boundaries_en_ko', () {
    const s = 1000;
    const m = 60 * s;
    const h = 60 * m;
    expect(remainingText(59 * s, en), 'Less than a minute');
    expect(remainingText(59 * s, ko), '1분 미만');
    expect(remainingText(m, en), '1 minute');
    expect(remainingText(m, ko), '1분');
    expect(remainingText(59 * m + 59 * s, en), '59 minutes');
    expect(remainingText(59 * m + 59 * s, ko), '59분');
    expect(remainingText(h, en), '1 hour');
    expect(remainingText(47 * h + 59 * m, en), '47 hours');
    expect(remainingText(47 * h + 59 * m, ko), '47시간');
    expect(remainingText(48 * h, en), '2 days');
    expect(remainingText(48 * h, ko), '2일');
    expect(remainingText(7 * 24 * h, en), '7 days');
  });
}
