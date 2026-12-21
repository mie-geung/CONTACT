// file_trash 표: 지우지 못한 사진 파일 이름. 다음 sweep 에서 다시 지운다.
// 시작 때 고아 파일 정리(S7): 사진 폴더에서 어느 메시지 행도 가리키지 않는 파일(쓰기 직후 앱이 꺼진 경우)을 지운다.

import 'dart:io';

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../storage.dart';

class FileTrashRepo {
  FileTrashRepo(this._s);

  final Storage _s;

  /// 파일 지우기(테스트에서 실패를 흉내 낼 때만 바꾼다).
  @visibleForTesting
  void Function(File file) deleteFile = _deleteFile;

  static void _deleteFile(File f) => f.deleteSync();

  /// [name] 을 지울 목록에 넣는다(행 삭제와 같은 트랜잭션에서 부른다).
  Future<void> add(String name, {DatabaseExecutor? ex}) async {
    await (ex ?? _s.db).insert('file_trash', {
      'path': name,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  Future<List<String>> list() async {
    final rows = await _s.db.query('file_trash', columns: ['path']);
    return [for (final r in rows) r['path'] as String];
  }

  Future<void> remove(String name) async {
    await _s.db.delete('file_trash', where: 'path = ?', whereArgs: [name]);
  }

  /// 목록의 파일을 지워 본다. 지웠거나 이미 없으면 목록에서 뺀다. 지운 개수를 돌려준다.
  /// 트랜잭션 **밖**(커밋 뒤)에서 부른다.
  Future<int> retry() async {
    var removed = 0;
    for (final name in await list()) {
      final f = _s.mediaFile(name);
      try {
        // 이름이 틀렸으면(폴더 밖 경로 등) 지우지 않고 목록에서만 뺀다. 그 이름이 파일이 아니라
        // 폴더면 앱이 만든 사진이 아니므로 역시 지우지 않고 목록에서 뺀다(sweep 마다 헛되이
        // 다시 시도하지 않게).
        final type = f == null
            ? FileSystemEntityType.notFound
            : FileSystemEntity.typeSync(f.path, followLinks: false);
        if (type == FileSystemEntityType.file ||
            type == FileSystemEntityType.link) {
          deleteFile(f!);
        }
        await remove(name);
        removed++;
      } on FileSystemException {
        // 다음 sweep 에서 다시(오류 내용은 남기지 않음).
      }
    }
    return removed;
  }

  /// 사진 폴더에서 어느 메시지 행(`messages.photo_path`)도 가리키지 않는 사진 파일을 지운다(S7). 사진을 쓰고
  /// 메시지 행을 저장하기 전·내려받는 중에 앱이 꺼지면 남는 파일이다. **앱 시작 때**(아무것도 쓰기 전) 부른다.
  /// 사진 이름 모양(b64u 22글자)이 아닌 항목과 폴더는 건드리지 않는다. 지운 개수.
  Future<int> removeUnreferencedMedia() async {
    final dir = Directory(_s.mediaDir);
    if (!dir.existsSync()) return 0;
    final used = {
      for (final r in await _s.db.rawQuery(
        'SELECT photo_path AS p FROM messages WHERE photo_path IS NOT NULL',
      ))
        r['p'] as String,
    };
    var removed = 0;
    for (final e in dir.listSync(followLinks: false)) {
      final name = p.basename(e.path);
      if (!Storage.isMediaName(name) || used.contains(name)) continue;
      if (e is! File && e is! Link) continue;
      try {
        e.deleteSync();
        removed++;
      } on FileSystemException {
        // 다음 시작 때 다시.
      }
    }
    return removed;
  }
}
