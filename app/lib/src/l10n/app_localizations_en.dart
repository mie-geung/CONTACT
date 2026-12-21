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
  String get pairTitle => 'Add a friend';

  @override
  String get pairSubtitle => 'Your friend scans this code to connect.';

  @override
  String get scanFriendQr => 'Scan friend\'s QR';

  @override
  String get myQrCode => 'My QR code';

  @override
  String get qrFailed => 'Couldn\'t make your code. Try again.';

  @override
  String get inviteFailed => 'Couldn\'t make a link. Try again.';

  @override
  String get scanHint => 'Point the camera at your friend\'s QR code.';

  @override
  String get cameraDenied => 'Allow camera access in Settings.';

  @override
  String get cameraUnavailable =>
      'Can\'t use the camera. Connect with an invite link instead.';

  @override
  String get codeInvalid => 'This code can\'t be used.';

  @override
  String get codeOwn => 'This is your code.';

  @override
  String invitedBy(String name) {
    return 'Invited by $name';
  }

  @override
  String inviteNameSubtitle(String name) {
    return '$name will see this name.';
  }

  @override
  String get next => 'Next';

  @override
  String connectTitle(String name) {
    return 'Connect with $name?';
  }

  @override
  String get connectBody =>
      'Once connected, only you two\ncan message each other.';

  @override
  String get connect => 'Connect';

  @override
  String get notNow => 'Not now';

  @override
  String get linkUsed => 'This link was already used or has expired.';

  @override
  String roomDisappears(String ttl) {
    String _temp0 = intl.Intl.selectLogic(ttl, {
      'hour': '1 hour',
      'week': '7 days',
      'other': '24 hours',
    });
    return 'Disappears after $_temp0';
  }

  @override
  String roomConnected(String name) {
    return 'You\'re connected with $name';
  }

  @override
  String roomEmptyBody(String ttl) {
    String _temp0 = intl.Intl.selectLogic(ttl, {
      'hour': '1 hour',
      'week': '7 days',
      'other': '24 hours',
    });
    return 'Messages here disappear after $_temp0.';
  }

  @override
  String get back => 'Back';

  @override
  String get addFriend => 'Add a friend';

  @override
  String get captureCoverText => 'Hidden while recording';

  @override
  String get captureCameraNotice =>
      'Photos taken with another device\'s camera can\'t be blocked.';
}
