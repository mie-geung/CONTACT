// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Korean (`ko`).
class AppLocalizationsKo extends AppLocalizations {
  AppLocalizationsKo([String locale = 'ko']) : super(locale);

  @override
  String get appTitle => 'CONTACT';

  @override
  String get tagline => 'Make talk easy';

  @override
  String get getStarted => '시작하기';

  @override
  String get sendInviteLink => '초대 링크 보내기';

  @override
  String get later => '나중에';

  @override
  String get ok => '확인';

  @override
  String get cancel => '취소';

  @override
  String get nameTitle => '어떤 이름으로\n보일까요?';

  @override
  String get nameSubtitle => '가입도, 전화번호도 필요 없어요.';

  @override
  String get nameFieldLabel => '이름';

  @override
  String get registerFailed => '연결하지 못했어요. 다시 시도해 주세요.';

  @override
  String get registerRateLimited => '시도가 너무 많아요. 잠시 뒤에 다시 시도해 주세요.';

  @override
  String get registerSaveFailed => '이 기기에 저장하지 못했어요. 다시 시도해 주세요.';

  @override
  String get chatsTitle => '대화';

  @override
  String get chatsEmpty => '+ 를 눌러 친구를 연결하세요';

  @override
  String get bootFailed => '저장된 데이터를 열지 못했어요.';

  @override
  String get tryAgain => '다시 시도';

  @override
  String get startOver => '처음부터 다시';

  @override
  String get startOverConfirmTitle => '처음부터 다시 시작할까요?';

  @override
  String get startOverConfirmBody => '이 기기의 모든 대화와 이름이 지워져요. 되돌릴 수 없어요.';

  @override
  String get startOverConfirmAction => '지우기';

  @override
  String get startOverFailed => '지우지 못했어요. 다시 시도해 주세요.';

  @override
  String get configError => '이 CONTACT 판은 연결할 수 없어요. 앱을 업데이트해 주세요.';

  @override
  String get pairTitle => '친구 연결';

  @override
  String get pairSubtitle => '친구가 이 코드를 찍으면 바로 연결돼요.';

  @override
  String get scanFriendQr => '친구 QR 찍기';

  @override
  String get myQrCode => '내 QR 코드';

  @override
  String get qrFailed => '코드를 만들지 못했어요. 다시 시도해 주세요.';

  @override
  String get inviteFailed => '링크를 만들지 못했어요. 다시 시도해 주세요.';

  @override
  String get scanHint => '친구의 QR 코드를 비춰 주세요.';

  @override
  String get cameraDenied => '설정에서 카메라를 허용해 주세요';

  @override
  String get cameraUnavailable => '카메라를 쓸 수 없어요. 초대 링크로 연결해 주세요';

  @override
  String get codeInvalid => '쓸 수 없는 코드예요';

  @override
  String get codeOwn => '내 코드예요';

  @override
  String invitedBy(String name) {
    return '$name님의 초대';
  }

  @override
  String inviteNameSubtitle(String name) {
    return '$name님에게 이 이름으로 보여요.';
  }

  @override
  String get next => '다음';

  @override
  String connectTitle(String name) {
    return '$name님과 연결할까요?';
  }

  @override
  String get connectBody => '연결하면 서로에게만 메시지를\n보낼 수 있어요.';

  @override
  String get connect => '연결하기';

  @override
  String get notNow => '나중에';

  @override
  String get linkUsed => '이 링크는 이미 쓰였거나 만료됐어요';

  @override
  String roomDisappears(String ttl) {
    String _temp0 = intl.Intl.selectLogic(ttl, {
      'hour': '1시간',
      'week': '7일',
      'other': '24시간',
    });
    return '$_temp0 뒤 사라져요';
  }

  @override
  String roomConnected(String name) {
    return '$name님과 연결됐어요';
  }

  @override
  String roomEmptyBody(String ttl) {
    String _temp0 = intl.Intl.selectLogic(ttl, {
      'hour': '1시간',
      'week': '7일',
      'other': '24시간',
    });
    return '이 대화의 메시지는 $_temp0 뒤 사라져요.';
  }

  @override
  String get back => '뒤로';

  @override
  String get addFriend => '친구 연결';

  @override
  String get captureCoverText => '녹화 중에는 가려져요';

  @override
  String get captureCameraNotice => '다른 기기 카메라로 찍는 것은 막을 수 없어요.';

  @override
  String get chatsRingHint => '오른쪽 작은 원은 가장 먼저 사라질 메시지까지 남은 시간이에요.';

  @override
  String get chatsCleared => '사라진 대화';

  @override
  String get timeYesterday => '어제';

  @override
  String timeYesterdayAt(String time) {
    return '어제 $time';
  }

  @override
  String timeWeekdayAt(String day, String time) {
    return '$day $time';
  }

  @override
  String get previewPhoto => '사진';

  @override
  String get roomInputHint => '메시지';

  @override
  String get roomSend => '보내기';

  @override
  String get roomSendFailed => '보내지 못했어요. 눌러서 다시';

  @override
  String get roomSendUnavailable => '보내지 못했어요';

  @override
  String get roomTooLong => '글이 너무 길어요';

  @override
  String get roomPeerGone => '이 친구에게는 더 보낼 수 없어요';

  @override
  String get roomDeleteForEveryone => '모두에게서 지우기';

  @override
  String get roomDeleteThisDevice => '이 기기에서 지우기';

  @override
  String get ringLabel => '가장 먼저 사라질 메시지까지 남은 시간';

  @override
  String get ringLessThanMinute => '1분 미만';

  @override
  String ringMinutes(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n분',
      one: '1분',
    );
    return '$_temp0';
  }

  @override
  String ringHours(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n시간',
      one: '1시간',
    );
    return '$_temp0';
  }

  @override
  String ringDays(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n일',
      one: '1일',
    );
    return '$_temp0';
  }

  @override
  String get timerSheetTitle => '사라지는 시간 바꾸기';

  @override
  String timerSheetBody(String name) {
    return '$name님이 수락하면, 그 뒤에 보내는 메시지부터 바뀌어요.';
  }

  @override
  String timerOption(String ttl) {
    String _temp0 = intl.Intl.selectLogic(ttl, {
      'hour': '1시간',
      'week': '7일',
      'other': '24시간',
    });
    return '$_temp0';
  }

  @override
  String get timerCurrent => '지금';

  @override
  String get timerSendRequest => '변경 요청 보내기';

  @override
  String get timerBusy => '이미 답을 기다리는 변경 요청이 있어요.';

  @override
  String get timerFailed => '보내지 못했어요. 다시 시도해 주세요.';

  @override
  String timerReceived(String name, String ttl) {
    String _temp0 = intl.Intl.selectLogic(ttl, {
      'hour': '1시간으로',
      'week': '7일로',
      'other': '24시간으로',
    });
    return '$name님이 $_temp0 바꾸자고 해요';
  }

  @override
  String timerSent(String ttl) {
    String _temp0 = intl.Intl.selectLogic(ttl, {
      'hour': '1시간으로',
      'week': '7일로',
      'other': '24시간으로',
    });
    return '$_temp0 바꾸자고 요청했어요';
  }

  @override
  String get timerAccept => '수락';

  @override
  String get timerDecline => '거절';

  @override
  String get timerCancel => '취소';

  @override
  String get codeBlocked => '차단한 사람이에요. 설정에서 차단을 풀 수 있어요.';

  @override
  String get settingsTitle => '설정';

  @override
  String get settingsSectionYou => '나';

  @override
  String get settingsSectionSafety => '안전';

  @override
  String get settingsSectionHelp => '도움';

  @override
  String get settingsName => '내 이름';

  @override
  String get settingsDefaultTimer => '새 대화 기본 시간';

  @override
  String get settingsBlocked => '차단한 사람';

  @override
  String settingsBlockedCount(int count) {
    return '$count명';
  }

  @override
  String get settingsNotifications => '알림';

  @override
  String get settingsHideContent => '내용 숨김';

  @override
  String get settingsHowTo => 'CONTACT 사용법';

  @override
  String get settingsPrivacy => '개인정보 처리방침';

  @override
  String get settingsDeleteAll => '모두 지우기';

  @override
  String settingsFooter(String version) {
    return 'CONTACT $version · geung';
  }

  @override
  String get settingsFooterNoVersion => 'CONTACT · geung';

  @override
  String get pageOpenFailed => '페이지를 열지 못했어요.';

  @override
  String get deleteAllTitle => '모두 지울까요?';

  @override
  String get deleteAllBody =>
      '이 기기의 이름·친구·대화가 모두 지워지고 서버에서도 이 기기가 지워져요(서버에 닿지 못하면 서버에서는 90일 뒤 지워져요). 되돌릴 수 없어요.';

  @override
  String get deleteAllConfirm => '지우기';

  @override
  String get nameEditTitle => '이름 바꾸기';

  @override
  String get nameEditNote => '친구들에게 새 이름으로 보여요. 암호화해서 보내므로 서버는 읽을 수 없어요.';

  @override
  String get nameEditSave => '저장';

  @override
  String get saveFailedLine => '저장하지 못했어요. 다시 시도해 주세요.';

  @override
  String get blockedEmpty => '차단한 사람이 없어요.';

  @override
  String get unblock => '차단 해제';

  @override
  String get contactMenuHint => '안전 번호·차단';

  @override
  String get contactMenuSafetyNumber => '안전 번호';

  @override
  String get contactMenuBlock => '차단';

  @override
  String blockTitle(String name) {
    return '$name님을 차단할까요?';
  }

  @override
  String get blockBody => '이 사람의 메시지가 보이지 않아요. 상대에게는 알리지 않아요.';

  @override
  String safetyNumberNote(String name) {
    return '$name님 휴대폰에도 같은 숫자가 보이면 중간에 끼어든 사람이 없어요.';
  }

  @override
  String get safetyNumberFailed => '안전 번호를 보여 주지 못했어요.';

  @override
  String get notificationsNoContent => '알림은 이름·내용 없이 \'새 메시지\'로만 와요.';

  @override
  String get notificationsOsSettings => '알림을 켜고 끄는 것은 휴대폰 설정에서 해요.';

  @override
  String get howToConnect => '+ 를 눌러 QR 코드나 초대 링크로 친구를 연결해요.';

  @override
  String get howToTimer =>
      '대화마다 사라지는 시간이 하나 있어요(1시간·24시간·7일). 대화방 위 오른쪽 원을 눌러 바꾸자고 할 수 있고, 친구가 수락하면 바뀌어요.';

  @override
  String get howToUnread => '시간이 지나면 읽지 않은 메시지도 조용히 사라져요.';

  @override
  String get howToNoAccount =>
      '계정이 없어요. 휴대폰을 잃거나 앱을 지우면 친구 목록도 사라지니 다시 연결해 주세요.';

  @override
  String get settingsAppLock => '앱 잠금';

  @override
  String get settingsOn => '켬';

  @override
  String get settingsOff => '끔';

  @override
  String get appLockUnavailable => '휴대폰에 화면 잠금을 먼저 설정해 주세요.';

  @override
  String get appLockTitle => 'CONTACT 잠금 풀기';

  @override
  String get appLockReason => '얼굴·지문 또는 휴대폰 암호로 풀어요.';

  @override
  String get appLockHint => '본인 확인';

  @override
  String get appLockUnlock => '잠금 풀기';

  @override
  String get contactMenuReport => '신고';

  @override
  String get reportTitle => '신고';

  @override
  String get reportNotice => '고른 메시지만 내가 보내는 메일로 CONTACT 밖에 나가요.';

  @override
  String get reportEmpty => '신고할 수 있는 받은 메시지가 없어요.';

  @override
  String get reportSend => '메일 쓰기';

  @override
  String get reportMailFailed => '메일 앱을 열지 못했어요.';

  @override
  String get reportTooLong => '메일 한 통에 담기에 너무 길어요. 조금만 골라 주세요.';

  @override
  String get reportMailSubject => 'CONTACT 신고';

  @override
  String get reportMailIntro => 'CONTACT에서 받은 메시지:';

  @override
  String get notificationsOpenSettings => '설정 열기';

  @override
  String get notificationsOpenFailed => '설정을 열지 못했어요.';

  @override
  String get defaultTimerTitle => '새 대화 기본 시간';

  @override
  String get defaultTimerNote => '내 QR·초대 링크로 새로 연결하는 대화에 적용돼요.';

  @override
  String get defaultTimerSaveFailed => '저장하지 못했어요. 다시 시도해 주세요.';

  @override
  String photoSendNotice(String ttl) {
    String _temp0 = intl.Intl.selectLogic(ttl, {
      'hour': '1시간',
      'week': '7일',
      'other': '24시간',
    });
    return '$_temp0 뒤 사라지고, 받은 사람은 저장할 수 없어요.';
  }

  @override
  String get photoSend => '보내기';

  @override
  String get photoClose => '닫기';

  @override
  String get photoViewNotice => '저장하거나 공유할 수 없어요';

  @override
  String get photoUnsupported => '이 사진은 보낼 수 없어요';

  @override
  String screenshotLine(String name) {
    return '$name님이 화면을 캡처했어요';
  }

  @override
  String roomPeerRenamed(String from, String to) {
    return '$from 님이 이름을 $to(으)로 바꿨어요';
  }

  @override
  String get previewRenamed => '이름이 바뀌었어요';
}
