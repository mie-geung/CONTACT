// 앱 설정 값(S4). 빌드할 때 `--dart-define=이름=값` 으로 넣는다.
//
// - `CONTACT_SERVER`: 우체통 서버 주소. **origin 만**(`https://host[:port]`). 경로·쿼리·`#`·
//   사용자 정보는 받지 않는다. 요청 서명은 요청 줄의 경로를 그대로 쓰므로(PROTOCOL 4.2) 주소에
//   경로가 붙으면 서버가 보는 경로와 앱이 서명한 경로가 달라져 모든 요청이 실패한다.
// - `CONTACT_WEB_BASE`: 초대 링크 웹 주소(PROTOCOL 5.2). 비어 있으면 `<CONTACT_SERVER origin>/contact`
//   (호스팅 B: 서버가 `-web-dir` 로 web/ 을 직접 내줌, S5 기본). GitHub Pages(A)면
//   `https://mie-geung.github.io/contact`. 경로는 어느 쪽이든 **`/contact` 로 고정**(끝 `/` 하나는 없앰) —
//   Android `pathPrefix`·iOS AASA·web/ 배치가 모두 `/contact/i` 로 정해져 있어, 경로가 다르면 앱 링크가
//   조용히 안 열린다. 다른 경로면 설정 오류(`web_base_invalid`).
//
// - `CONTACT_SUPPORT_EMAIL`(S11b): 신고 메일을 받을 주소. 비었거나 메일 주소 모양이 아니면 신고 기능을 숨긴다
//   (앱을 멈추지 않음 — 신고만 없는 앱도 쓸 수 있으므로).
//
// 릴리스 앱은 https 만 쓴다(통신 내용을 중간에서 못 보게). 값이 비었거나 http 이거나 모양이
// 틀리면 앱이 "설정 오류" 화면으로 멈춘다 — 데이터를 지워도 고쳐지지 않으므로 "처음부터 다시"
// 버튼이 없다. 디버그 앱만 비었을 때 기본값 `http://127.0.0.1:8080`(iOS 시뮬레이터에서 내 PC 의
// 서버)을 쓴다. Android 에뮬레이터는 `--dart-define=CONTACT_SERVER=http://10.0.2.2:8080`.
//
// 판단 함수는 순수 함수로 두고 `release` 를 인자로 받아 테스트한다.

import 'package:flutter/foundation.dart';

/// 디버그 앱의 기본 서버 주소.
const String debugDefaultServer = 'http://127.0.0.1:8080';

/// 검사를 통과한 설정.
class AppConfig {
  const AppConfig({
    required this.serverOrigin,
    String? webBase,
    this.supportEmail,
  }) : _webBase = webBase;

  /// 신고 메일 받는 주소(S11b). 없으면 신고 기능을 숨긴다.
  final String? supportEmail;

  /// 서버 origin(끝 `/` 없음). 예: `https://contact.example.com`.
  final String serverOrigin;

  final String? _webBase;

  /// 초대 링크 웹 주소(끝 `/` 없음, 경로 `/contact`). 설정이 비었으면 `<서버 origin>/contact`.
  String get webBase => _webBase ?? '$serverOrigin$webBasePath';
}

/// 설정을 읽은 결과: [config] 나 [error](종류만) 중 하나.
class ConfigResult {
  const ConfigResult.ok(AppConfig this.config) : error = null;
  const ConfigResult.error(String this.error) : config = null;

  final AppConfig? config;

  /// 'server_missing', 'server_invalid', 'server_not_https', 'web_base_invalid' 중 하나.
  final String? error;

  bool get isOk => config != null;
}

/// 빌드 때 넣은 값으로 설정을 읽는다.
ConfigResult loadAppConfig() => parseAppConfig(
  server: const String.fromEnvironment('CONTACT_SERVER'),
  webBase: const String.fromEnvironment('CONTACT_WEB_BASE'),
  supportEmail: const String.fromEnvironment('CONTACT_SUPPORT_EMAIL'),
  release: kReleaseMode,
);

/// 설정 판단(순수 함수). [release] 가 true 면 https 만 받는다.
ConfigResult parseAppConfig({
  required String server,
  required String webBase,
  String supportEmail = '',
  required bool release,
}) {
  var raw = server.trim();
  if (raw.isEmpty) {
    if (release) return const ConfigResult.error('server_missing');
    raw = debugDefaultServer;
  }
  final origin = parseServerOrigin(raw, release: release);
  if (origin == null) {
    final looksHttp = raw.toLowerCase().startsWith('http://');
    return ConfigResult.error(
      release && looksHttp ? 'server_not_https' : 'server_invalid',
    );
  }
  String? web;
  if (webBase.trim().isNotEmpty) {
    web = parseWebBase(webBase.trim(), release: release);
    if (web == null) return const ConfigResult.error('web_base_invalid');
  }
  return ConfigResult.ok(
    AppConfig(
      serverOrigin: origin,
      webBase: web,
      supportEmail: parseSupportEmail(supportEmail),
    ),
  );
}

/// 메일 주소 모양(단순 검사): 앞부분@도메인.최상위. mailto 주소에 그대로 들어가므로 쓸 수 있는 글자만 받는다.
/// 릴리스 빌드 검사(android/app/build.gradle.kts, tool/check_release_defines.sh)도 **글자 그대로 같은** 규칙을
/// 쓴다(S12 넓은 검정 6번 — 빌드는 통과하는데 앱은 거절해 신고 기능이 소리 없이 숨는 일을 막음).
/// 바꾸면 두 파일도 함께 바꾼다(test/release_test.dart 가 확인).
const String supportEmailPattern =
    r'^[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}$';

/// 메일 주소 최대 길이(앞뒤 공백을 지운 뒤). 빌드 검사도 같은 값.
const int supportEmailMaxLength = 254;

final RegExp _emailShape = RegExp(supportEmailPattern);

/// 신고 메일 주소가 쓸 수 있는 모양이면 앞뒤 공백을 없앤 값, 아니면 null(신고 숨김).
String? parseSupportEmail(String raw) {
  final v = raw.trim();
  if (v.isEmpty || v.length > supportEmailMaxLength) return null;
  return _emailShape.hasMatch(v) ? v : null;
}

// 주소에 쓰면 안 되는 글자(공백·제어 문자·역슬래시). Uri.parse 가 조용히 고쳐 받는 것을 막는다.
final RegExp _badUrlChars = RegExp(r'[\s\\\x00-\x1f\x7f]');

// 호스트 이름의 한 부분(라벨): 영문·숫자·`-`, 1~63자, 앞뒤 `-` 없음.
final RegExp _hostLabel = RegExp(r'^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$');

/// 호스트가 쓸 수 있는 모양인지: 영문 소문자·숫자·`-`·`.` 로 된 이름(한글 등 다른 글자 도메인은
/// punycode `xn--…` 로 적어야 함, 전체 253자 이하) 또는 IP 주소(IPv4, IPv6). 빌드 설정 실수를
/// "연결 실패"가 아니라 "설정 오류" 화면으로 바로 알리려는 것.
bool isValidHost(String host) {
  if (host.isEmpty || host.length > 253) return false;
  if (host.contains(':')) {
    try {
      Uri.parseIPv6Address(host);
      return true;
    } on FormatException {
      return false;
    }
  }
  if (RegExp(r'^[0-9.]+$').hasMatch(host)) {
    try {
      Uri.parseIPv4Address(host);
      return true;
    } on FormatException {
      return false;
    }
  }
  final labels = host.toLowerCase().split('.');
  // 맨 끝 라벨이 숫자만이면 IP 를 잘못 적은 것으로 본다.
  if (RegExp(r'^[0-9]+$').hasMatch(labels.last)) return false;
  return labels.every(_hostLabel.hasMatch);
}

/// 서버 주소가 origin 모양이면 정리한 값(`scheme://host[:port]`, 소문자 scheme·host)을, 아니면 null.
/// 끝의 `/` 하나는 없앤다. 릴리스는 https 만.
String? parseServerOrigin(String raw, {required bool release}) {
  if (_badUrlChars.hasMatch(raw)) return null;
  var s = raw;
  if (s.endsWith('/')) s = s.substring(0, s.length - 1);
  final Uri u;
  try {
    u = Uri.parse(s);
  } on FormatException {
    return null;
  }
  final scheme = u.scheme.toLowerCase();
  if (scheme != 'https' && (release || scheme != 'http')) return null;
  if (u.host.isEmpty || u.userInfo.isNotEmpty) return null;
  if (!isValidHost(u.host)) return null;
  if (u.hasQuery || u.hasFragment || s.contains('?') || s.contains('#')) {
    return null;
  }
  if (u.path.isNotEmpty) return null;
  // 원문에 `@` 가 있으면(빈 사용자 정보 `https://@host` 등) 받지 않는다. `%` 도 받지 않는다
  // (Uri.parse 가 호스트의 `%41` 을 조용히 풀어 받으므로).
  final rest = s.substring(scheme.length + 3);
  if (rest.contains('@') || rest.contains('%')) return null;
  if (u.hasPort && (u.port < 1 || u.port > 65535)) return null;
  final port = u.hasPort ? ':${u.port}' : '';
  final host = u.host.contains(':') ? '[${u.host}]' : u.host;
  return '$scheme://${host.toLowerCase()}$port';
}

/// 웹 주소의 고정 경로(PROTOCOL 5.2).
const String webBasePath = '/contact';

/// 웹 주소(초대 링크용)가 쓸 수 있는 모양이면 정리한 문자열(`scheme://host[:port]/contact`, 소문자
/// scheme·host, 끝 `/` 없음), 아니면 null. 경로는 `/contact` 또는 `/contact/` 만. 쿼리·`#`·사용자
/// 정보는 받지 않는다.
String? parseWebBase(String raw, {required bool release}) {
  if (_badUrlChars.hasMatch(raw)) return null;
  final Uri u;
  try {
    u = Uri.parse(raw);
  } on FormatException {
    return null;
  }
  final scheme = u.scheme.toLowerCase();
  if (scheme != 'https' && (release || scheme != 'http')) return null;
  if (u.host.isEmpty || u.userInfo.isNotEmpty) return null;
  if (!isValidHost(u.host)) return null;
  if (u.hasQuery || u.hasFragment || raw.contains('?') || raw.contains('#')) {
    return null;
  }
  final authority = raw.substring(scheme.length + 3).split('/').first;
  if (authority.contains('@') || authority.contains('%')) return null;
  if (u.path != webBasePath && u.path != '$webBasePath/') return null;
  if (u.hasPort && (u.port < 1 || u.port > 65535)) return null;
  final port = u.hasPort ? ':${u.port}' : '';
  final host = u.host.contains(':') ? '[${u.host}]' : u.host;
  return '$scheme://${host.toLowerCase()}$port$webBasePath';
}
