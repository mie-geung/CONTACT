import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_ko.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('ko'),
  ];

  /// 앱 이름. 시작 화면 로고와 OS 작업 전환 화면에 쓴다.
  ///
  /// In en, this message translates to:
  /// **'CONTACT'**
  String get appTitle;

  /// 시작 화면 아래 작은 한 줄(디자인 그대로, 한국어도 영어로 둔다).
  ///
  /// In en, this message translates to:
  /// **'Make talk easy'**
  String get tagline;

  /// 처음 켜기 화면의 강조 버튼.
  ///
  /// In en, this message translates to:
  /// **'Get started'**
  String get getStarted;

  /// 친구 연결 화면의 글자 버튼.
  ///
  /// In en, this message translates to:
  /// **'Send invite link'**
  String get sendInviteLink;

  /// 지금 하지 않고 넘어가는 글자 버튼.
  ///
  /// In en, this message translates to:
  /// **'Later'**
  String get later;

  /// 확인 버튼.
  ///
  /// In en, this message translates to:
  /// **'OK'**
  String get ok;

  /// 취소 버튼.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// 화면 2(이름 정하기) 큰 제목. 디자인처럼 두 줄로 나눈다(\n 자리에서 줄바꿈).
  ///
  /// In en, this message translates to:
  /// **'What should\nwe call you?'**
  String get nameTitle;

  /// 화면 2 제목 아래 회색 한 줄.
  ///
  /// In en, this message translates to:
  /// **'No sign-up. No phone number.'**
  String get nameSubtitle;

  /// 화면 2 이름 입력 칸의 이름표. 화면에는 보이지 않고 화면 읽기(접근성)에서만 읽힌다.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get nameFieldLabel;

  /// (제안) 서버 등록이 실패했을 때 시작하기 버튼 아래 작은 회색 한 줄.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t connect. Try again.'**
  String get registerFailed;

  /// (제안) 서버가 등록 요청이 너무 많다고(429) 했을 때 버튼 아래 한 줄. 기다리는 동안 버튼은 잠시 꺼진다.
  ///
  /// In en, this message translates to:
  /// **'Too many tries. Wait a moment, then try again.'**
  String get registerRateLimited;

  /// (제안) 등록 중 기기 안 저장(열쇠·내 정보)이 실패했을 때 버튼 아래 한 줄.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save on this phone. Try again.'**
  String get registerSaveFailed;

  /// 화면 3(대화 목록) 큰 제목.
  ///
  /// In en, this message translates to:
  /// **'Chats'**
  String get chatsTitle;

  /// (제안) 대화가 하나도 없을 때 가운데 회색 한 줄.
  ///
  /// In en, this message translates to:
  /// **'Add a friend with +'**
  String get chatsEmpty;

  /// (제안) 시작 실패 화면: 기기 안 저장소(비밀 보관함·DB)를 열지 못했을 때 회색 한 줄.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t open your saved data.'**
  String get bootFailed;

  /// (제안) 시작 실패 화면의 강조 버튼. 저장소 열기를 다시 해 본다.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get tryAgain;

  /// (제안) 시작 실패 화면의 작은 글자 버튼. 확인 뒤 기기 안 CONTACT 데이터를 모두 지운다.
  ///
  /// In en, this message translates to:
  /// **'Start over'**
  String get startOver;

  /// (제안) 처음부터 다시 확인 대화상자 제목.
  ///
  /// In en, this message translates to:
  /// **'Start over?'**
  String get startOverConfirmTitle;

  /// (제안) 처음부터 다시 확인 대화상자 내용.
  ///
  /// In en, this message translates to:
  /// **'All chats and your name on this phone will be deleted. This can\'t be undone.'**
  String get startOverConfirmBody;

  /// (제안) 처음부터 다시 확인 대화상자의 지우기 버튼.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get startOverConfirmAction;

  /// (제안) 처음부터 다시 지우기가 실패했을 때 같은 화면의 작은 한 줄.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t delete. Try again.'**
  String get startOverFailed;

  /// (제안) 설정 오류(서버 주소가 없거나 잘못됨) 시작 실패 화면 한 줄. 지워도 고쳐지지 않으므로 버튼이 없다.
  ///
  /// In en, this message translates to:
  /// **'This version of CONTACT can\'t connect. Please update the app.'**
  String get configError;

  /// (제안 영어) 화면 4(친구 연결) 큰 제목. 한국어는 디자인 그대로.
  ///
  /// In en, this message translates to:
  /// **'Add a friend'**
  String get pairTitle;

  /// (제안 영어) 화면 4 제목 아래 회색 한 줄.
  ///
  /// In en, this message translates to:
  /// **'Your friend scans this code to connect.'**
  String get pairSubtitle;

  /// (제안 영어) 화면 4 강조 버튼. 누르면 카메라 찍기 화면.
  ///
  /// In en, this message translates to:
  /// **'Scan friend\'s QR'**
  String get scanFriendQr;

  /// 화면 4 의 QR 그림 이름표. 화면에는 보이지 않고 화면 읽기(접근성)에서만 읽힌다.
  ///
  /// In en, this message translates to:
  /// **'My QR code'**
  String get myQrCode;

  /// (제안) 화면 4 에서 내 QR 을 만들지 못했을 때(기기 안 저장 실패) QR 자리의 한 줄.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t make your code. Try again.'**
  String get qrFailed;

  /// (제안) 초대 링크를 만들지 못했을 때(연결 실패·서버 거절·저장 실패) 버튼 아래 작은 한 줄. 링크는 보여 주지 않는다.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t make a link. Try again.'**
  String get inviteFailed;

  /// (제안) 찍기 화면 아래 회색 한 줄.
  ///
  /// In en, this message translates to:
  /// **'Point the camera at your friend\'s QR code.'**
  String get scanHint;

  /// (제안) 카메라 권한이 없을 때 찍기 화면의 한 줄.
  ///
  /// In en, this message translates to:
  /// **'Allow camera access in Settings.'**
  String get cameraDenied;

  /// (제안) 카메라를 쓸 수 없을 때(권한 거부 말고: 카메라 없음·사용 중·지원 안 함 등) 찍기 화면의 한 줄.
  ///
  /// In en, this message translates to:
  /// **'Can\'t use the camera. Connect with an invite link instead.'**
  String get cameraUnavailable;

  /// (제안) 찍은 코드·연 링크가 CONTACT 코드가 아니거나 틀렸을 때 작은 한 줄.
  ///
  /// In en, this message translates to:
  /// **'This code can\'t be used.'**
  String get codeInvalid;

  /// (제안) 내 QR·링크를 찍었을 때 작은 한 줄. 아무것도 보내지 않는다.
  ///
  /// In en, this message translates to:
  /// **'This is your code.'**
  String get codeOwn;

  /// 초대 흐름 I2: 제목 위 작은 칩(링크 아이콘 옆). name = 초대한 사람 이름.
  ///
  /// In en, this message translates to:
  /// **'Invited by {name}'**
  String invitedBy(String name);

  /// 초대 흐름 I2: 이름 화면 제목 아래 회색 한 줄.
  ///
  /// In en, this message translates to:
  /// **'{name} will see this name.'**
  String inviteNameSubtitle(String name);

  /// 초대 흐름 I2 의 강조 버튼(이름 정하고 다음으로).
  ///
  /// In en, this message translates to:
  /// **'Next'**
  String get next;

  /// 초대 흐름 I3 큰 글.
  ///
  /// In en, this message translates to:
  /// **'Connect with {name}?'**
  String connectTitle(String name);

  /// 초대 흐름 I3 회색 두 줄(\n 자리에서 줄바꿈).
  ///
  /// In en, this message translates to:
  /// **'Once connected, only you two\ncan message each other.'**
  String get connectBody;

  /// 초대 흐름 I3 강조 버튼.
  ///
  /// In en, this message translates to:
  /// **'Connect'**
  String get connect;

  /// 초대 흐름 I3 글자 버튼. 아무것도 보내지 않고 대화 목록으로.
  ///
  /// In en, this message translates to:
  /// **'Not now'**
  String get notNow;

  /// 초대 링크 claim 이 거절됐을 때(이미 쓰였거나 24시간 지남) 버튼 아래 한 줄.
  ///
  /// In en, this message translates to:
  /// **'This link was already used or has expired.'**
  String get linkUsed;

  /// 방 머리 이름 아래 작은 회색 한 줄. ttl = hour(1시간)·day(24시간)·week(7일).
  ///
  /// In en, this message translates to:
  /// **'Disappears after {ttl, select, hour{1 hour} week{7 days} other{24 hours}}'**
  String roomDisappears(String ttl);

  /// 빈 방 가운데 첫 줄(저장하지 않는 표시).
  ///
  /// In en, this message translates to:
  /// **'You\'re connected with {name}'**
  String roomConnected(String name);

  /// 빈 방 가운데 둘째 줄(회색). ttl 은 roomDisappears 와 같음.
  ///
  /// In en, this message translates to:
  /// **'Messages here disappear after {ttl, select, hour{1 hour} week{7 days} other{24 hours}}.'**
  String roomEmptyBody(String ttl);

  /// 뒤로 가기 버튼 이름표(화면 읽기용).
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get back;

  /// 대화 목록 + 버튼 이름표(화면 읽기용).
  ///
  /// In en, this message translates to:
  /// **'Add a friend'**
  String get addFriend;

  /// (제안) 화면 녹화·미러링·AirPlay 중 앱 전체를 가리는 흰 화면 가운데의 회색 작은 한 줄(S9a).
  ///
  /// In en, this message translates to:
  /// **'Hidden while recording'**
  String get captureCoverText;

  /// (제안) 다른 기기 카메라로 찍는 것은 막을 수 없다는 안내. S11 사용법 화면에서 쓴다(S9a에서 추가).
  ///
  /// In en, this message translates to:
  /// **'Photos taken with another device\'s camera can\'t be blocked.'**
  String get captureCameraNotice;

  /// 대화 목록 아래 가운데 작은 회색 설명(방이 하나 이상일 때). 영어·한국어 모두 디자인 문구 그대로(contact-v2-english 둘째, contact-v2-1 셋째).
  ///
  /// In en, this message translates to:
  /// **'The small ring shows time left until the next message disappears.'**
  String get chatsRingHint;

  /// 대화 목록에서 살아 있는 메시지가 하나도 없는 방의 미리보기(더 연한 회색). 영어는 디자인 그대로, 한국어는 (제안).
  ///
  /// In en, this message translates to:
  /// **'Chat cleared'**
  String get chatsCleared;

  /// 대화 목록 시각: 어제 받은 메시지(달력 날짜 기준). (제안)
  ///
  /// In en, this message translates to:
  /// **'Yesterday'**
  String get timeYesterday;

  /// 대화방 시각 구분 줄: 어제. time = 기기 언어의 시각(예 4:10 PM). (제안)
  ///
  /// In en, this message translates to:
  /// **'Yesterday {time}'**
  String timeYesterdayAt(String time);

  /// 대화방 시각 구분 줄: 2~6일 전(day = 요일) 또는 7일 이상 전(day = 날짜). time = 시각. (제안)
  ///
  /// In en, this message translates to:
  /// **'{day} {time}'**
  String timeWeekdayAt(String day, String time);

  /// 대화 목록 미리보기: 마지막 메시지가 사진. 영어는 디자인 그대로, 한국어는 (제안).
  ///
  /// In en, this message translates to:
  /// **'Photo'**
  String get previewPhoto;

  /// 대화방 입력 칸의 회색 안내 글자(디자인 그대로).
  ///
  /// In en, this message translates to:
  /// **'Message'**
  String get roomInputHint;

  /// 대화방 보내기 원 버튼 이름표(화면 읽기용). (제안)
  ///
  /// In en, this message translates to:
  /// **'Send'**
  String get roomSend;

  /// 내 말풍선 아래 오른쪽 작은 한 줄: 보내기 실패(또는 30초 넘게 보내는 중). 누르면 다시 보냄. (제안)
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t send. Tap to retry'**
  String get roomSendFailed;

  /// 입력 줄 바로 위 작은 한 줄: 기기 안 저장 실패 등으로 보내지 못함(글은 남음). (제안)
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t send'**
  String get roomSendUnavailable;

  /// 입력 줄 바로 위 작은 한 줄: 글이 너무 김(글은 남음, 고치면 사라짐). (제안)
  ///
  /// In en, this message translates to:
  /// **'Message is too long'**
  String get roomTooLong;

  /// 입력 줄 자리의 가운데 한 줄: 상대가 서버에서 사라져 더 보낼 수 없음. (제안)
  ///
  /// In en, this message translates to:
  /// **'Can\'t send to this person anymore'**
  String get roomPeerGone;

  /// 내 말풍선을 길게 누르면 나오는 작은 한 줄 메뉴. (제안)
  ///
  /// In en, this message translates to:
  /// **'Delete for everyone'**
  String get roomDeleteForEveryone;

  /// 더 보낼 수 없는 방에서 길게 누르기 메뉴(내 기기에서만 지워짐). (제안)
  ///
  /// In en, this message translates to:
  /// **'Delete from this device'**
  String get roomDeleteThisDevice;

  /// 남은 시간 링 이름표(화면 읽기용). (제안) 링 설명 디자인 문구에 맞춤.
  ///
  /// In en, this message translates to:
  /// **'Time left until the next message disappears'**
  String get ringLabel;

  /// 링이 읽어 주는 남은 시간: 1분 미만. (제안)
  ///
  /// In en, this message translates to:
  /// **'Less than a minute'**
  String get ringLessThanMinute;

  /// 링이 읽어 주는 남은 시간: N분(1~59). (제안)
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1{1 minute} other{{n} minutes}}'**
  String ringMinutes(int n);

  /// 링이 읽어 주는 남은 시간: N시간(1~47). (제안)
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1{1 hour} other{{n} hours}}'**
  String ringHours(int n);

  /// 링이 읽어 주는 남은 시간: N일(2 이상). (제안)
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1{1 day} other{{n} days}}'**
  String ringDays(int n);

  /// 시간 바꾸기 시트 제목(화면 8). 방 머리 링을 화면 읽기로 읽을 때 '누르면 할 일'로도 씀.
  ///
  /// In en, this message translates to:
  /// **'Change disappearing time'**
  String get timerSheetTitle;

  /// 시트 제목 아래 회색 한 줄. 디자인 '민지가' 대신 '님이'(받침에 따른 이/가 오류를 피함, 제안).
  ///
  /// In en, this message translates to:
  /// **'If {name} accepts, it applies to messages sent after that.'**
  String timerSheetBody(String name);

  /// 시트의 시간 칸 글자. ttl = hour·day·week.
  ///
  /// In en, this message translates to:
  /// **'{ttl, select, hour{1 hour} week{7 days} other{24 hours}}'**
  String timerOption(String ttl);

  /// 시트에서 지금 방 시간 칸 아래 작은 회색 글자.
  ///
  /// In en, this message translates to:
  /// **'Current'**
  String get timerCurrent;

  /// 시트의 강조 버튼.
  ///
  /// In en, this message translates to:
  /// **'Send request'**
  String get timerSendRequest;

  /// 요청이 답을 기다리는 동안 시트 버튼 위 회색 한 줄(제안).
  ///
  /// In en, this message translates to:
  /// **'A change is already waiting for an answer.'**
  String get timerBusy;

  /// 시간 바꾸기 신호를 저장·보내지 못했을 때 한 줄(제안).
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t send. Try again.'**
  String get timerFailed;

  /// 받은 요청 작은 한 줄(디자인 '시간 변경 요청(작게)').
  ///
  /// In en, this message translates to:
  /// **'{name} wants to change it to {ttl, select, hour{1 hour} week{7 days} other{24 hours}}'**
  String timerReceived(String name, String ttl);

  /// 보낸 요청 작은 한 줄.
  ///
  /// In en, this message translates to:
  /// **'You asked to change it to {ttl, select, hour{1 hour} week{7 days} other{24 hours}}'**
  String timerSent(String ttl);

  /// 받은 요청 줄의 진한 작은 버튼.
  ///
  /// In en, this message translates to:
  /// **'Accept'**
  String get timerAccept;

  /// 받은 요청 줄의 흰 작은 버튼.
  ///
  /// In en, this message translates to:
  /// **'Decline'**
  String get timerDecline;

  /// 보낸 요청 줄의 흰 작은 버튼.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get timerCancel;

  /// (제안) 차단한 사람의 QR·초대 링크를 다시 찍거나 열었을 때 한 줄(S11a).
  ///
  /// In en, this message translates to:
  /// **'You blocked this person. Unblock in Settings.'**
  String get codeBlocked;

  /// 설정 화면 큰 제목(디자인 화면 11). 대화 목록 톱니의 화면 읽기 이름으로도 씀.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settingsTitle;

  /// 설정 첫 묶음 제목(디자인).
  ///
  /// In en, this message translates to:
  /// **'You'**
  String get settingsSectionYou;

  /// 설정 둘째 묶음 제목(디자인).
  ///
  /// In en, this message translates to:
  /// **'Safety'**
  String get settingsSectionSafety;

  /// 설정 셋째 묶음 제목(디자인).
  ///
  /// In en, this message translates to:
  /// **'Help'**
  String get settingsSectionHelp;

  /// 설정 행: 내 이름(디자인).
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get settingsName;

  /// 설정 행: 새 대화 기본 시간(디자인).
  ///
  /// In en, this message translates to:
  /// **'Default timer'**
  String get settingsDefaultTimer;

  /// 설정 행: 차단한 사람(디자인).
  ///
  /// In en, this message translates to:
  /// **'Blocked'**
  String get settingsBlocked;

  /// 설정 행 '차단한 사람' 오른쪽 값(디자인 영어 '0', 한국어 '0명').
  ///
  /// In en, this message translates to:
  /// **'{count}'**
  String settingsBlockedCount(int count);

  /// 설정 행: 알림(디자인).
  ///
  /// In en, this message translates to:
  /// **'Notifications'**
  String get settingsNotifications;

  /// 설정 행 '알림' 오른쪽 값(디자인, 늘 같음 — 알림에는 내용이 없음).
  ///
  /// In en, this message translates to:
  /// **'Hide content'**
  String get settingsHideContent;

  /// 설정 행·사용법 화면 제목(디자인).
  ///
  /// In en, this message translates to:
  /// **'How to use CONTACT'**
  String get settingsHowTo;

  /// 설정 행: 처리방침 웹 페이지 열기(디자인).
  ///
  /// In en, this message translates to:
  /// **'Privacy Policy'**
  String get settingsPrivacy;

  /// (제안) 설정 맨 아래 묶음의 한 행(S11a).
  ///
  /// In en, this message translates to:
  /// **'Delete everything'**
  String get settingsDeleteAll;

  /// 설정 맨 아래 작은 회색 글자(디자인). version = 앱 판(예: 1.0.0).
  ///
  /// In en, this message translates to:
  /// **'CONTACT {version} · geung'**
  String settingsFooter(String version);

  /// 판을 읽지 못했을 때 설정 맨 아래 글자.
  ///
  /// In en, this message translates to:
  /// **'CONTACT · geung'**
  String get settingsFooterNoVersion;

  /// (제안) 처리방침 웹 페이지를 열지 못했을 때 한 줄.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t open the page.'**
  String get pageOpenFailed;

  /// (제안) 모두 지우기 확인 대화상자 제목.
  ///
  /// In en, this message translates to:
  /// **'Delete everything?'**
  String get deleteAllTitle;

  /// (제안) 모두 지우기 확인 대화상자 설명.
  ///
  /// In en, this message translates to:
  /// **'Your name, friends and chats on this phone are deleted, and this phone is removed from the server (if the server can\'t be reached, it\'s removed there after 90 days). This can\'t be undone.'**
  String get deleteAllBody;

  /// (제안) 모두 지우기 확인 대화상자의 지우기 버튼.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get deleteAllConfirm;

  /// (제안) 이름 바꾸기 화면 제목.
  ///
  /// In en, this message translates to:
  /// **'Change your name'**
  String get nameEditTitle;

  /// (제안) 이름 바꾸기 화면 회색 설명.
  ///
  /// In en, this message translates to:
  /// **'Your friends will see the new name. It goes to them encrypted, so the server can\'t read it.'**
  String get nameEditNote;

  /// (제안) 이름 바꾸기 화면 강조 버튼.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get nameEditSave;

  /// (제안) 이름 바꾸기·차단·차단 해제를 저장하지 못했을 때 한 줄.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save. Try again.'**
  String get saveFailedLine;

  /// (제안) 차단 목록이 비었을 때 회색 한 줄.
  ///
  /// In en, this message translates to:
  /// **'No one is blocked.'**
  String get blockedEmpty;

  /// (제안) 차단 목록 줄 오른쪽 작은 버튼.
  ///
  /// In en, this message translates to:
  /// **'Unblock'**
  String get unblock;

  /// (제안) 방 머리 이름을 누르면 여는 메뉴(화면 읽기 안내).
  ///
  /// In en, this message translates to:
  /// **'Safety number and block'**
  String get contactMenuHint;

  /// (제안) 상대 메뉴 한 줄·안전 번호 화면 제목.
  ///
  /// In en, this message translates to:
  /// **'Safety number'**
  String get contactMenuSafetyNumber;

  /// (제안) 상대 메뉴 한 줄·차단 확인 버튼.
  ///
  /// In en, this message translates to:
  /// **'Block'**
  String get contactMenuBlock;

  /// (제안) 차단 확인 대화상자 제목.
  ///
  /// In en, this message translates to:
  /// **'Block {name}?'**
  String blockTitle(String name);

  /// (제안) 차단 확인 대화상자 설명.
  ///
  /// In en, this message translates to:
  /// **'Their messages won\'t show. They won\'t be told.'**
  String get blockBody;

  /// (제안) 안전 번호 화면 아래 회색 설명.
  ///
  /// In en, this message translates to:
  /// **'If {name}\'s phone shows the same numbers, no one is in between.'**
  String safetyNumberNote(String name);

  /// (제안) 안전 번호를 계산하지 못했을 때 한 줄.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t show the safety number.'**
  String get safetyNumberFailed;

  /// (제안) 알림 안내 화면 첫 문단.
  ///
  /// In en, this message translates to:
  /// **'Notifications only say \"New message\". They never show a name or what was said.'**
  String get notificationsNoContent;

  /// (제안) 알림 안내 화면 둘째 문단(설정 열기 버튼은 S11b).
  ///
  /// In en, this message translates to:
  /// **'To turn notifications on or off, use your phone\'s Settings.'**
  String get notificationsOsSettings;

  /// (제안) 사용법 1.
  ///
  /// In en, this message translates to:
  /// **'Tap + to add a friend with your QR code or an invite link.'**
  String get howToConnect;

  /// (제안) 사용법 2.
  ///
  /// In en, this message translates to:
  /// **'Each chat has one disappearing time: 1 hour, 24 hours or 7 days. Tap the ring at the top of a chat to ask for a change. It changes when your friend accepts.'**
  String get howToTimer;

  /// (제안) 사용법 3(확정 사항: 안 읽은 메시지도 조용히 사라짐).
  ///
  /// In en, this message translates to:
  /// **'When the time is up, messages disappear quietly, even if they weren\'t read.'**
  String get howToUnread;

  /// (제안) 사용법 4(확정 사항: 분실 = 친구 목록 사라짐).
  ///
  /// In en, this message translates to:
  /// **'There\'s no account. If you lose your phone or delete the app, your friends list is gone too, and you connect again.'**
  String get howToNoAccount;

  /// (제안, S11b) 설정 안전 묶음: 앱 잠금 행 이름.
  ///
  /// In en, this message translates to:
  /// **'App lock'**
  String get settingsAppLock;

  /// (제안, S11b) 설정 값: 켜짐.
  ///
  /// In en, this message translates to:
  /// **'On'**
  String get settingsOn;

  /// (제안, S11b) 설정 값: 꺼짐.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get settingsOff;

  /// (제안, S11b) 앱 잠금 행 아래 회색 한 줄: 기기에 화면 잠금(암호·생체)이 없어 켤 수 없음.
  ///
  /// In en, this message translates to:
  /// **'Set a screen lock on your phone first.'**
  String get appLockUnavailable;

  /// (제안, S11b) Android 인증 창 제목.
  ///
  /// In en, this message translates to:
  /// **'Unlock CONTACT'**
  String get appLockTitle;

  /// (제안, S11b) 인증 창 안 설명(iOS·Android).
  ///
  /// In en, this message translates to:
  /// **'Use your face, fingerprint or phone passcode.'**
  String get appLockReason;

  /// (제안, S11b 넓은 검정 2번) Android 인증 창 부제(제목 아래 한 줄).
  ///
  /// In en, this message translates to:
  /// **'Confirm it\'s you'**
  String get appLockHint;

  /// (제안, S11b) 잠금 덮개의 강조 버튼(자동 인증이 실패·취소됐을 때).
  ///
  /// In en, this message translates to:
  /// **'Unlock'**
  String get appLockUnlock;

  /// (제안, S11b) 상대 메뉴 셋째 줄: 신고.
  ///
  /// In en, this message translates to:
  /// **'Report'**
  String get contactMenuReport;

  /// (제안, S11b) 신고 화면 제목.
  ///
  /// In en, this message translates to:
  /// **'Report'**
  String get reportTitle;

  /// (제안, S11b) 신고 화면 회색 한 줄: 앱 밖으로 평문이 나가는 유일한 길.
  ///
  /// In en, this message translates to:
  /// **'Only the messages you pick leave CONTACT, in an email you send yourself.'**
  String get reportNotice;

  /// (제안, S11b) 신고 화면: 고를 받은 글이 없음.
  ///
  /// In en, this message translates to:
  /// **'There are no messages from this person to report.'**
  String get reportEmpty;

  /// (제안, S11b) 신고 화면 강조 버튼: 메일 앱 열기.
  ///
  /// In en, this message translates to:
  /// **'Email'**
  String get reportSend;

  /// (제안, S11b) 신고: 메일 앱을 열지 못함(앱이 없거나 여는 데 실패 — 까닭은 알 수 없음).
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t open an email app.'**
  String get reportMailFailed;

  /// (제안, S11b 넓은 검정 1번) 신고 화면 버튼 위 회색 한 줄: 고른 글이 메일 한 통에 너무 김(버튼 꺼짐).
  ///
  /// In en, this message translates to:
  /// **'Too long for one email. Pick fewer messages.'**
  String get reportTooLong;

  /// (제안, S11b) 신고 메일 제목.
  ///
  /// In en, this message translates to:
  /// **'CONTACT report'**
  String get reportMailSubject;

  /// (제안, S11b) 신고 메일 본문 첫 줄(그 아래 고른 글).
  ///
  /// In en, this message translates to:
  /// **'Messages I received in CONTACT:'**
  String get reportMailIntro;

  /// (제안, S11b) 알림 안내 화면 강조 버튼: 휴대폰 알림 설정 열기.
  ///
  /// In en, this message translates to:
  /// **'Open Settings'**
  String get notificationsOpenSettings;

  /// (제안, S11b) 알림 설정을 열지 못함.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t open Settings.'**
  String get notificationsOpenFailed;

  /// 새 대화 기본 시간 화면 제목(설정 행 이름과 같음, 화면은 제안).
  ///
  /// In en, this message translates to:
  /// **'Default time for new chats'**
  String get defaultTimerTitle;

  /// 새 대화 기본 시간 화면 아래 회색 한 줄(제안).
  ///
  /// In en, this message translates to:
  /// **'Applies to new chats started from your QR or invite link.'**
  String get defaultTimerNote;

  /// 새 대화 기본 시간을 저장하지 못했을 때 한 줄(제안).
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save. Try again.'**
  String get defaultTimerSaveFailed;

  /// 화면 6(사진 보내기) 사진 아래 작은 한 줄. ttl = 방 시간(hour·day·week). 디자인 문구(24시간).
  ///
  /// In en, this message translates to:
  /// **'Disappears after {ttl, select, hour{1 hour} week{7 days} other{24 hours}}. It can\'t be saved.'**
  String photoSendNotice(String ttl);

  /// 화면 6(사진 보내기)의 흰 강조 버튼. 디자인 문구.
  ///
  /// In en, this message translates to:
  /// **'Send'**
  String get photoSend;

  /// 화면 6·7 왼쪽 위 X 버튼 이름표(화면 읽기용). (제안)
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get photoClose;

  /// 화면 7(사진 보기) 사진 아래 작은 한 줄. 디자인 문구(한국어), 영어는 (제안).
  ///
  /// In en, this message translates to:
  /// **'Can\'t be saved or shared'**
  String get photoViewNotice;

  /// 방 입력 줄 위 작은 한 줄: 고른 사진을 읽을 수 없거나(HEIC 등) 너무 큼. (제안)
  ///
  /// In en, this message translates to:
  /// **'This photo can\'t be sent.'**
  String get photoUnsupported;

  /// 대화방 가운데 작은 회색 한 줄(카메라 아이콘과 함께): 상대가 이 방에서 화면을 캡처함(S9b). 대화 목록 미리보기에도 씀. (제안: 디자인 '민지가' 대신 '님이')
  ///
  /// In en, this message translates to:
  /// **'{name} took a screenshot'**
  String screenshotLine(String name);

  /// (제안) 대화방 가운데 작은 회색 한 줄: 상대가 이름을 바꿈(사칭 막기). 다른 메시지처럼 시간이 지나면 사라짐.
  ///
  /// In en, this message translates to:
  /// **'{from} changed their name to {to}'**
  String roomPeerRenamed(String from, String to);

  /// (제안) 대화 목록 미리보기: 마지막 줄이 상대 이름 바뀜 줄일 때.
  ///
  /// In en, this message translates to:
  /// **'Name changed'**
  String get previewRenamed;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'ko'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'ko':
      return AppLocalizationsKo();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
