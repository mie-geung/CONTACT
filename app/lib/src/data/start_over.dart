// "처음부터 다시"(S4 시작 실패 화면, (제안)): 기기 안의 CONTACT 데이터를 모두 지운다.
//
// 오래가는 보관함 오류(Android Keystore 열쇠 무효화, 플러그인 이전 실패 등)로 앱이 영영 켜지지
// 않는 것을 막는 마지막 수단이다. 사용자가 확인 대화상자에서 고른 뒤에만 부른다.
// 순서: 비밀 보관함 전부 → 첫 실행 표시 파일 → DB 폴더 → 사진 폴더. 다음 부팅은 첫 실행이 된다.
// 중간에 실패하면 그대로 오류를 던진다(화면이 작은 한 줄로 알림). 표시 파일이 남아 있어도 보관함의
// 짝 값이 지워졌으므로 다음 부팅이 첫 실행으로 보고 나머지를 지운다.

import 'dart:io';

import 'package:path/path.dart' as p;

import 'first_run.dart';
import 'secret_store.dart';

/// 앱 데이터를 모두 지운다. 실패하면 [SecretStoreException] 이나 [FileSystemException].
Future<void> wipeAllAppData({
  required SecretStore secrets,
  required String appSupportDir,
}) async {
  await secrets.deleteAll();
  final marker = File(p.join(appSupportDir, firstRunFileName));
  if (marker.existsSync()) marker.deleteSync();
  for (final name in const ['db', 'media']) {
    final dir = Directory(p.join(appSupportDir, name));
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  }
}
