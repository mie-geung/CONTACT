// file_trash 표: 지우지 못한 사진 파일 이름. 다음 sweep 에서 다시 지운다.

import 'dart:io';

import 'package:sqflite/sqflite.dart';

import '../storage.dart';

class FileTrashRepo {
  FileTrashRepo(this._s);

  final Storage _s;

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
        // 이름이 틀렸으면(폴더 밖 경로 등) 지우지 않고 목록에서만 뺀다.
        if (f != null &&
            FileSystemEntity.typeSync(f.path, followLinks: false) !=
                FileSystemEntityType.notFound) {
          f.deleteSync();
        }
        await remove(name);
        removed++;
      } on FileSystemException {
        // 다음 sweep 에서 다시(오류 내용은 남기지 않음).
      }
    }
    return removed;
  }
}
