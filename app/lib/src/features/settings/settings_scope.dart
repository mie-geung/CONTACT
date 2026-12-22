// 설정 화면들이 함께 쓰는 것(S11a): 안전·설정 엔진, 모두 지우기, 웹 주소, 링크 열기, 앱 판 글자.
// S11b: 앱 잠금 컨트롤러, 신고 메일 주소, 휴대폰 알림 설정 열기.
//
// 준비가 끝난 뒤(대화 목록) ContactApp 이 Provider 로 Navigator 바깥에 넣는다. 없으면(S4·S5 시험) 대화 목록의
// 톱니가 숨는다. 링크 열기·판 읽기는 플러그인이라 인터페이스 뒤에 두고 시험은 가짜를 넣는다.

import 'package:flutter/widgets.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../safety/app_lock.dart';
import '../safety/safety_service.dart';

/// 바깥 앱(브라우저)으로 주소를 연다.
abstract interface class LinkOpener {
  /// 열었으면 true. 열 앱이 없거나 실패하면 false.
  Future<bool> open(Uri uri);
}

/// `url_launcher` 로 연다. `canLaunchUrl` 은 쓰지 않는다(Android `<queries>`·iOS 허용 목록이 필요 없게).
class UrlLauncherLinks implements LinkOpener {
  const UrlLauncherLinks();

  @override
  Future<bool> open(Uri uri) async {
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }
}

/// 앱 판 글자(예: 1.0.0).
abstract interface class AppVersion {
  /// 판. 읽지 못하면 null.
  Future<String?> read();
}

/// `package_info_plus` 로 읽는다.
class PackageInfoVersion implements AppVersion {
  const PackageInfoVersion();

  @override
  Future<String?> read() async {
    try {
      final v = (await PackageInfo.fromPlatform()).version.trim();
      return v.isEmpty ? null : v;
    } catch (_) {
      return null;
    }
  }
}

class SettingsScope {
  const SettingsScope({
    required this.safety,
    required this.webBase,
    required this.deleteEverything,
    this.links = const UrlLauncherLinks(),
    this.version = const PackageInfoVersion(),
    this.appLock,
    this.supportEmail,
    this.openNotificationSettings,
  });

  final SafetyService safety;

  /// 웹 페이지 주소(설정 `CONTACT_WEB_BASE`, 끝에 `/` 없음).
  final String webBase;

  /// 모두 지우기(AppController.deleteEverything). 쌓인 화면은 부르기 전에 닫는다.
  final Future<void> Function() deleteEverything;

  final LinkOpener links;
  final AppVersion version;

  /// 앱 잠금(S11b). null 이면 설정의 "앱 잠금" 행을 숨긴다(시험).
  final AppLockController? appLock;

  /// 신고 메일 받는 주소(S11b, 빌드 설정). null 이면 상대 메뉴의 "신고"를 숨긴다.
  final String? supportEmail;

  /// 휴대폰 설정의 알림 화면 열기(S11b). null 이면 알림 안내 화면의 버튼을 숨긴다. 열었으면 true.
  final Future<bool> Function()? openNotificationSettings;

  /// 개인정보 처리방침 주소.
  Uri get privacyUri => Uri.parse('${_base()}/privacy.html');

  String _base() => webBase.endsWith('/')
      ? webBase.substring(0, webBase.length - 1)
      : webBase;

  static SettingsScope? maybeOf(BuildContext context) =>
      Provider.of<SettingsScope?>(context, listen: false);

  static SettingsScope of(BuildContext context) => maybeOf(context)!;
}
