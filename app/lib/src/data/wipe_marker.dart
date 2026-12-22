// "지우는 중" 표시(S11a 넓은 검정 3번).
//
// 설정의 "모두 지우기"는 서버에 기기 지우기를 보내고(최대 20초) 기기 안을 지운다. 그사이 앱이 꺼지면(사용자가
// 끔·OS 가 죽임) 다시 켰을 때 옛 이름·친구·대화가 그대로 돌아오면 안 된다("되돌릴 수 없어요"라고 확인받았음).
// 그래서 지우기를 시작할 때 **맨 먼저** 앱 저장 폴더에 빈 파일 `wipe_pending` 을 쓰고, 기기 안을 다 지운 뒤에
// 이 파일을 지운다. 부팅 때 이 파일이 있으면 다른 무엇(받기·보내기·알림 등록)보다 먼저 지우기를 끝낸다.
//
// 파일에는 아무 내용도 없다(있다/없다만). DB 밖에 두어 DB 를 열지 못해도 읽을 수 있다. 앱을 지우면 앱 폴더와 함께
// 사라진다.

import 'dart:io';

import 'package:path/path.dart' as p;

/// 표시 파일 이름.
const String wipePendingFileName = 'wipe_pending';

/// "지우는 중" 표시.
abstract interface class WipeMarker {
  /// 표시가 있는지. 읽기 실패는 "있음"으로 본다(지우기를 이어 하는 쪽이 안전).
  Future<bool> isSet();

  /// 표시를 쓴다(디스크에 내려쓰기까지).
  Future<void> set();

  /// 표시를 지운다.
  Future<void> clear();
}

/// 앱 저장 폴더의 빈 파일로 만든 [WipeMarker].
class FileWipeMarker implements WipeMarker {
  FileWipeMarker(this._dir);

  /// 앱 저장 폴더를 알려 주는 함수(실제: `Bootstrap.defaultAppSupportDir`).
  final Future<String> Function() _dir;

  Future<File> _file() async => File(p.join(await _dir(), wipePendingFileName));

  @override
  Future<bool> isSet() async {
    try {
      return (await _file()).existsSync();
    } on FileSystemException {
      return true;
    }
  }

  @override
  Future<void> set() async {
    final f = await _file();
    f.parent.createSync(recursive: true);
    f.writeAsBytesSync(const [], flush: true);
  }

  @override
  Future<void> clear() async {
    final f = await _file();
    if (f.existsSync()) f.deleteSync();
  }
}

/// 메모리 [WipeMarker](시험용 — 컨트롤러를 새로 만들어도 같은 것을 넘기면 "다시 켬"을 흉내 낸다).
class MemoryWipeMarker implements WipeMarker {
  bool value = false;
  int sets = 0;
  int clears = 0;

  /// [set] 이 던질 오류(시험용).
  Object? setError;

  @override
  Future<bool> isSet() async => value;

  @override
  Future<void> set() async {
    final e = setError;
    if (e != null) throw e;
    sets++;
    value = true;
  }

  @override
  Future<void> clear() async {
    clears++;
    value = false;
  }
}
