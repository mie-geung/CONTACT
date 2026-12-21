// 이름(열쇠)마다 한 줄로 줄 세우는 잠금(Dart 안에서만).
//
// 세션 상태는 "읽기 → 바꾸기 → 쓰기"를 한다. 같은 상대의 이 일이 동시에 둘 돌면, 늦게 끝난
// 쪽이 앞의 새 상태를 옛 상태로 덮어 같은 메시지 열쇠(mk)를 다시 쓰게 된다(PROTOCOL 6.3·13장).
// 그래서 같은 상대의 일은 앞 일이 끝난 뒤에 시작한다. (DB 의 `ver` 확인이 두 번째 안전장치.)

import 'dart:async';

/// 열쇠마다 한 번에 하나씩만 돌린다. 다른 열쇠끼리는 동시에 돈다.
/// 같은 열쇠로 안에서 다시 잠그면(재진입) 영원히 기다리므로 그렇게 쓰지 않는다.
class KeyedLock {
  final Map<String, Future<void>> _tails = {};

  /// [key] 의 앞 일이 모두 끝난 뒤 [task] 를 돌린다. 오류도 그대로 전한다.
  Future<T> run<T>(String key, Future<T> Function() task) {
    final prev = _tails[key] ?? Future<void>.value();
    final done = Completer<void>();
    final tail = done.future;
    _tails[key] = tail;
    return prev.then((_) => task()).whenComplete(() {
      done.complete();
      if (identical(_tails[key], tail)) _tails.remove(key);
    });
  }

  /// 지금 잠겨 있거나 기다리는 일이 있는지(테스트용).
  bool isBusy(String key) => _tails.containsKey(key);
}
