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

  @override
  String get chatsRingHint =>
      'The small ring shows time left until the next message disappears.';

  @override
  String get chatsCleared => 'Chat cleared';

  @override
  String get timeYesterday => 'Yesterday';

  @override
  String timeYesterdayAt(String time) {
    return 'Yesterday $time';
  }

  @override
  String timeWeekdayAt(String day, String time) {
    return '$day $time';
  }

  @override
  String get previewPhoto => 'Photo';

  @override
  String get roomInputHint => 'Message';

  @override
  String get roomSend => 'Send';

  @override
  String get roomSendFailed => 'Couldn\'t send. Tap to retry';

  @override
  String get roomSendUnavailable => 'Couldn\'t send';

  @override
  String get roomTooLong => 'Message is too long';

  @override
  String get roomPeerGone => 'Can\'t send to this person anymore';

  @override
  String get roomDeleteForEveryone => 'Delete for everyone';

  @override
  String get roomDeleteThisDevice => 'Delete from this device';

  @override
  String get ringLabel => 'Time left until the next message disappears';

  @override
  String get ringLessThanMinute => 'Less than a minute';

  @override
  String ringMinutes(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n minutes',
      one: '1 minute',
    );
    return '$_temp0';
  }

  @override
  String ringHours(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n hours',
      one: '1 hour',
    );
    return '$_temp0';
  }

  @override
  String ringDays(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n days',
      one: '1 day',
    );
    return '$_temp0';
  }

  @override
  String get timerSheetTitle => 'Change disappearing time';

  @override
  String timerSheetBody(String name) {
    return 'If $name accepts, it applies to messages sent after that.';
  }

  @override
  String timerOption(String ttl) {
    String _temp0 = intl.Intl.selectLogic(ttl, {
      'hour': '1 hour',
      'week': '7 days',
      'other': '24 hours',
    });
    return '$_temp0';
  }

  @override
  String get timerCurrent => 'Current';

  @override
  String get timerSendRequest => 'Send request';

  @override
  String get timerBusy => 'A change is already waiting for an answer.';

  @override
  String get timerFailed => 'Couldn\'t send. Try again.';

  @override
  String timerReceived(String name, String ttl) {
    String _temp0 = intl.Intl.selectLogic(ttl, {
      'hour': '1 hour',
      'week': '7 days',
      'other': '24 hours',
    });
    return '$name wants to change it to $_temp0';
  }

  @override
  String timerSent(String ttl) {
    String _temp0 = intl.Intl.selectLogic(ttl, {
      'hour': '1 hour',
      'week': '7 days',
      'other': '24 hours',
    });
    return 'You asked to change it to $_temp0';
  }

  @override
  String get timerAccept => 'Accept';

  @override
  String get timerDecline => 'Decline';

  @override
  String get timerCancel => 'Cancel';

  @override
  String get codeBlocked => 'You blocked this person. Unblock in Settings.';

  @override
  String get settingsTitle => 'Settings';

  @override
  String get settingsSectionYou => 'You';

  @override
  String get settingsSectionSafety => 'Safety';

  @override
  String get settingsSectionHelp => 'Help';

  @override
  String get settingsName => 'Name';

  @override
  String get settingsDefaultTimer => 'Default timer';

  @override
  String get settingsBlocked => 'Blocked';

  @override
  String settingsBlockedCount(int count) {
    return '$count';
  }

  @override
  String get settingsNotifications => 'Notifications';

  @override
  String get settingsHideContent => 'Hide content';

  @override
  String get settingsHowTo => 'How to use CONTACT';

  @override
  String get settingsPrivacy => 'Privacy Policy';

  @override
  String get settingsDeleteAll => 'Delete everything';

  @override
  String settingsFooter(String version) {
    return 'CONTACT $version · geung';
  }

  @override
  String get settingsFooterNoVersion => 'CONTACT · geung';

  @override
  String get pageOpenFailed => 'Couldn\'t open the page.';

  @override
  String get deleteAllTitle => 'Delete everything?';

  @override
  String get deleteAllBody =>
      'Your name, friends and chats on this phone are deleted, and this phone is removed from the server (if the server can\'t be reached, it\'s removed there after 90 days). This can\'t be undone.';

  @override
  String get deleteAllConfirm => 'Delete';

  @override
  String get nameEditTitle => 'Change your name';

  @override
  String get nameEditNote =>
      'Your friends will see the new name. It goes to them encrypted, so the server can\'t read it.';

  @override
  String get nameEditSave => 'Save';

  @override
  String get saveFailedLine => 'Couldn\'t save. Try again.';

  @override
  String get blockedEmpty => 'No one is blocked.';

  @override
  String get unblock => 'Unblock';

  @override
  String get contactMenuHint => 'Safety number and block';

  @override
  String get contactMenuSafetyNumber => 'Safety number';

  @override
  String get contactMenuBlock => 'Block';

  @override
  String blockTitle(String name) {
    return 'Block $name?';
  }

  @override
  String get blockBody => 'Their messages won\'t show. They won\'t be told.';

  @override
  String safetyNumberNote(String name) {
    return 'If $name\'s phone shows the same numbers, no one is in between.';
  }

  @override
  String get safetyNumberFailed => 'Couldn\'t show the safety number.';

  @override
  String get notificationsNoContent =>
      'Notifications only say \"New message\". They never show a name or what was said.';

  @override
  String get notificationsOsSettings =>
      'To turn notifications on or off, use your phone\'s Settings.';

  @override
  String get howToConnect =>
      'Tap + to add a friend with your QR code or an invite link.';

  @override
  String get howToTimer =>
      'Each chat has one disappearing time: 1 hour, 24 hours or 7 days. Tap the ring at the top of a chat to ask for a change. It changes when your friend accepts.';

  @override
  String get howToUnread =>
      'When the time is up, messages disappear quietly, even if they weren\'t read.';

  @override
  String get howToNoAccount =>
      'There\'s no account. If you lose your phone or delete the app, your friends list is gone too, and you connect again.';

  @override
  String get settingsAppLock => 'App lock';

  @override
  String get settingsOn => 'On';

  @override
  String get settingsOff => 'Off';

  @override
  String get appLockUnavailable => 'Set a screen lock on your phone first.';

  @override
  String get appLockTitle => 'Unlock CONTACT';

  @override
  String get appLockReason => 'Use your face, fingerprint or phone passcode.';

  @override
  String get appLockHint => 'Confirm it\'s you';

  @override
  String get appLockUnlock => 'Unlock';

  @override
  String get contactMenuReport => 'Report';

  @override
  String get reportTitle => 'Report';

  @override
  String get reportNotice =>
      'Only the messages you pick leave CONTACT, in an email you send yourself.';

  @override
  String get reportEmpty => 'There are no messages from this person to report.';

  @override
  String get reportSend => 'Email';

  @override
  String get reportMailFailed => 'Couldn\'t open an email app.';

  @override
  String get reportTooLong => 'Too long for one email. Pick fewer messages.';

  @override
  String get reportMailSubject => 'CONTACT report';

  @override
  String get reportMailIntro => 'Messages I received in CONTACT:';

  @override
  String get notificationsOpenSettings => 'Open Settings';

  @override
  String get notificationsOpenFailed => 'Couldn\'t open Settings.';

  @override
  String get defaultTimerTitle => 'Default time for new chats';

  @override
  String get defaultTimerNote =>
      'Applies to new chats started from your QR or invite link.';

  @override
  String get defaultTimerSaveFailed => 'Couldn\'t save. Try again.';

  @override
  String photoSendNotice(String ttl) {
    String _temp0 = intl.Intl.selectLogic(ttl, {
      'hour': '1 hour',
      'week': '7 days',
      'other': '24 hours',
    });
    return 'Disappears after $_temp0. It can\'t be saved.';
  }

  @override
  String get photoSend => 'Send';

  @override
  String get photoClose => 'Close';

  @override
  String get photoViewNotice => 'Can\'t be saved or shared';

  @override
  String get photoUnsupported => 'This photo can\'t be sent.';

  @override
  String screenshotLine(String name) {
    return '$name took a screenshot';
  }

  @override
  String roomPeerRenamed(String from, String to) {
    return '$from changed their name to $to';
  }

  @override
  String get previewRenamed => 'Name changed';
}
