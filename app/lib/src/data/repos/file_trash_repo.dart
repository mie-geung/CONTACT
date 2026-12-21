// file_trash 표: 지우지 못한 사진 파일 이름. 다음 sweep 에서 다시 지운다.

import 'dart:io';

import 'package:meta/meta.dart';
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
}
