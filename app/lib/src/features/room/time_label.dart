// 시각 글자와 남은 시간 글자(S6b). 화면 없이 시험할 수 있는 순수 함수만 둔다.
//
// - 날짜 비교는 기기 시간대의 **달력 날짜**(년·월·일)로 한다. ms 차이를 하루 길이(24시간)로 나누면 서머타임이
//   바뀌는 날(하루가 23·25시간)이나 자정 근처에서 "어제"가 틀린다.
// - 시각 모양(3:12 PM / 오후 3:12, 요일, 날짜)은 intl 의 DateFormat 이 기기 언어로 만든다. 영어 `jm` 은
//   "3:12" 와 "PM" 사이에 보통 공백이 아니라 좁은 공백(U+202F)을 쓴다.
// - 넘겨받는 DateTime 은 **기기 시간대 값**(DateTime.fromMillisecondsSinceEpoch 처럼 isUtc 가 아닌 것)이어야 한다.

import 'package:intl/intl.dart';

import '../../l10n/app_localizations.dart';

/// [at] 이 [now] 보다 며칠 앞인지(달력 날짜 기준). 같은 날 0, 어제 1, 미래면 음수.
int calendarDaysBefore(DateTime now, DateTime at) {
  // 시간대와 상관없는 UTC 자정끼리 빼면 서머타임 영향이 없다.
  final a = DateTime.utc(now.year, now.month, now.day);
  final b = DateTime.utc(at.year, at.month, at.day);
  return a.difference(b).inDays;
}

/// 대화 목록 오른쪽 위 시각: 오늘(또는 미래) "3:12 PM", 어제 "Yesterday", 2~6일 전 "Monday",
/// 7일 이상 전 "Dec 14".
String chatListTime(DateTime at, DateTime now, AppLocalizations l10n) {
  final locale = l10n.localeName;
  final days = calendarDaysBefore(now, at);
  if (days <= 0) return DateFormat.jm(locale).format(at);
  if (days == 1) return l10n.timeYesterday;
  if (days < 7) return DateFormat.EEEE(locale).format(at);
  return DateFormat.MMMd(locale).format(at);
}

/// 대화방 시각 구분 줄: 오늘(또는 미래) "3:12 PM", 어제 "Yesterday 4:10 PM", 2~6일 전 "Monday 4:10 PM",
/// 7일 이상 전 "Dec 14 4:10 PM".
String separatorTime(DateTime at, DateTime now, AppLocalizations l10n) {
  final locale = l10n.localeName;
  final time = DateFormat.jm(locale).format(at);
  final days = calendarDaysBefore(now, at);
  if (days <= 0) return time;
  if (days == 1) return l10n.timeYesterdayAt(time);
  final day = days < 7
      ? DateFormat.EEEE(locale).format(at)
      : DateFormat.MMMd(locale).format(at);
  return l10n.timeWeekdayAt(day, time);
}

/// 시각 구분 줄을 넣는 간격: 앞 메시지와 이보다 **더** 떨어지면(정확히 5분은 넣지 않음, 제안).
const int separatorGapMs = 5 * 60 * 1000;

/// [prevSortAt](바로 앞 메시지, 없으면 null) 다음 [sortAt] 메시지 위에 시각 구분 줄을 넣는지.
bool needsSeparator(int? prevSortAt, int sortAt) =>
    prevSortAt == null || sortAt - prevSortAt > separatorGapMs;

/// 링이 읽어 주는 남은 시간 글자(남은 ms 를 내림): 1분 미만, N분(60분 미만), N시간(48시간 미만), N일.
String remainingText(int remainingMs, AppLocalizations l10n) {
  const minute = 60 * 1000;
  const hour = 60 * minute;
  const day = 24 * hour;
  if (remainingMs < minute) return l10n.ringLessThanMinute;
  if (remainingMs < hour) return l10n.ringMinutes(remainingMs ~/ minute);
  if (remainingMs < 48 * hour) return l10n.ringHours(remainingMs ~/ hour);
  return l10n.ringDays(remainingMs ~/ day);
}
