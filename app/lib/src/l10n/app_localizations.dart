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
