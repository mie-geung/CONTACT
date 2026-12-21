// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'CONTACT';

  @override
  String get tagline => 'Make talk easy';

  @override
  String get getStarted => 'Get started';

  @override
  String get sendInviteLink => 'Send invite link';

  @override
  String get later => 'Later';

  @override
  String get ok => 'OK';

  @override
  String get cancel => 'Cancel';

  @override
  String get nameTitle => 'What should\nwe call you?';

  @override
  String get nameSubtitle => 'No sign-up. No phone number.';

  @override
  String get nameFieldLabel => 'Name';

  @override
  String get registerFailed => 'Couldn\'t connect. Try again.';

  @override
  String get registerRateLimited =>
      'Too many tries. Wait a moment, then try again.';

  @override
  String get registerSaveFailed => 'Couldn\'t save on this phone. Try again.';

  @override
  String get chatsTitle => 'Chats';

  @override
  String get chatsEmpty => 'Add a friend with +';

  @override
  String get bootFailed => 'Couldn\'t open your saved data.';

  @override
  String get tryAgain => 'Try again';

  @override
  String get startOver => 'Start over';

  @override
  String get startOverConfirmTitle => 'Start over?';

  @override
  String get startOverConfirmBody =>
      'All chats and your name on this phone will be deleted. This can\'t be undone.';

  @override
  String get startOverConfirmAction => 'Delete';

  @override
  String get startOverFailed => 'Couldn\'t delete. Try again.';

  @override
  String get configError =>
      'This version of CONTACT can\'t connect. Please update the app.';

  @override
  String get captureCoverText => 'Hidden while recording';

  @override
  String get captureCameraNotice =>
      'Photos taken with another device\'s camera can\'t be blocked.';
}
