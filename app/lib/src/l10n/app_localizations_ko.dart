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
  String get captureCoverText => '녹화 중에는 가려져요';

  @override
  String get captureCameraNotice => '다른 기기 카메라로 찍는 것은 막을 수 없어요.';
}
