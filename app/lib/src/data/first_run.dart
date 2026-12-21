// 첫 실행 처리(PLAN 2.2, PROTOCOL 13장 `first_run_marker`).
//
// iOS Keychain 은 앱을 지워도 남는다. 다시 설치한 앱이 옛 열쇠를 그대로 쓰면 "지운 앱"의 흔적이
// 살아난다. 그래서 앱 저장 폴더에 표시 파일 `first_run`(무작위 16바이트)을 두고 SecretStore 의
// `first_run_marker` 에 같은 값을 둔다. 앱 폴더는 앱을 지우면 함께 사라지므로,
// **파일이 없거나 두 값이 다르면** = 새로 설치된 것 → SecretStore 전부와 DB·사진 폴더를 지운다.
//
// 순서: 지우기 → SecretStore 에 새 값 → 파일 쓰기. 중간에 꺼지면 다음 실행에서 다시 지운다
// (그때는 아직 지킬 데이터가 없다).
// SecretStore **읽기 오류**(없음이 아님)면 아무것도 지우지 않고 시작 실패로 알린다.

import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../crypto/bytes.dart';
import '../crypto/primitives.dart';
import 'secret_store.dart';

/// SecretStore 이름.
const String firstRunMarkerName = 'first_run_marker';

/// 표시 파일 이름.
const String firstRunFileName = 'first_run';

/// 시작을 멈춰야 하는 문제(아무것도 지우지 않았음). [kind] 만 담는다.
class BootstrapException implements Exception {
  const BootstrapException(this.kind);

  final String kind;

  @override
  String toString() => 'BootstrapException($kind)';
}

/// 첫 실행이면 [wipeFiles](DB·사진 폴더 지우기)와 SecretStore 전부 지우기를 하고 true.
/// 이미 짝이 맞으면 아무것도 하지 않고 false.
Future<bool> ensureFirstRun({
  required SecretStore secrets,
  required String appSupportDir,
  required Future<void> Function() wipeFiles,
}) async {
  final file = File(p.join(appSupportDir, firstRunFileName));
  Uint8List? fileValue;
  try {
    if (file.existsSync()) fileValue = file.readAsBytesSync();
  } on FileSystemException {
    throw const BootstrapException('first_run_file');
  }
  final Uint8List? marker;
  try {
    marker = await secrets.read(firstRunMarkerName);
  } on SecretStoreException {
    throw const BootstrapException('secret_store');
  }
  if (fileValue != null &&
      marker != null &&
      fileValue.length == 16 &&
      constantTimeEquals(fileValue, marker)) {
    return false;
  }

  // 새로 설치됨(또는 앞 실행이 중간에 꺼짐): 모두 지우고 새로 시작.
  try {
    await secrets.deleteAll();
  } on SecretStoreException {
    throw const BootstrapException('secret_store');
  }
  await wipeFiles();
  final fresh = randomBytes(16);
  try {
    await secrets.write(firstRunMarkerName, fresh);
  } on SecretStoreException {
    throw const BootstrapException('secret_store');
  }
  Directory(appSupportDir).createSync(recursive: true);
  file.writeAsBytesSync(fresh, flush: true);
  return true;
}

/// SecretStore 를 "첫 실행 짝 값만 남기고" 모두 비운다(DB 를 새로 만들어야 할 때, Bootstrap).
///
/// 보관함 이름 목록을 읽지 않고(목록 읽기는 모든 비밀 값을 풀어 올림) `deleteAll` 뒤 짝 값을 다시
/// 쓴다. 짝 값은 표시 파일 `first_run` 에서 읽는다. 다시 쓰기 전에 꺼지면 다음 실행이 첫 실행으로
/// 보고 모두 지우므로 결과는 같다. 보관함 오류면 [BootstrapException](아직 아무 파일도 지우지 않음).
Future<void> resetSecretsKeepingMarker({
  required SecretStore secrets,
  required String appSupportDir,
}) async {
  final file = File(p.join(appSupportDir, firstRunFileName));
  final Uint8List marker;
  try {
    marker = file.readAsBytesSync();
  } on FileSystemException {
    throw const BootstrapException('first_run_file');
  }
  try {
    await secrets.deleteAll();
    await secrets.write(firstRunMarkerName, marker);
  } on SecretStoreException {
    throw const BootstrapException('secret_store');
  }
}
