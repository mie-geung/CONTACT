// 암호 처리에서 생기는 모든 실패를 나타내는 예외 하나.
//
// 서명이 틀림, 태그(위조 검사)가 틀림, 형식이 틀림, 0 결과 같은 실패를 모두 이 하나로 알린다.
// 실패 종류를 너무 자세히 알려 주면 공격자에게 힌트가 될 수 있고, 부르는 쪽은 어차피
// "버리고 ack"(PROTOCOL 7장 4)만 하면 되기 때문이다.
//
// 메시지에는 열쇠·내용·바이트를 절대 넣지 않는다. [code] 는 미리 정한 짧은 영어 낱말뿐이다
// (개수를 세거나 테스트에서 구분하는 데만 쓴다).

/// 암호 처리 실패. [code] 는 고정된 짧은 낱말(예: `bad_tag`)이고 비밀 값은 담지 않는다.
final class CryptoFailure implements Exception {
  const CryptoFailure(this.code);

  /// 실패 종류를 나타내는 고정 낱말. 사용자에게 보여 주지 않는다.
  final String code;

  @override
  String toString() => 'CryptoFailure($code)';
}
