// 속성 시험: 무작위 순서·손실 속 1,000번 왕복(시드 고정 — 실패하면 같은 순서로 다시 볼 수 있음).
//
// 두 쪽이 무작위로 메시지를 보내고, 날아가는 메시지들을 무작위 순서로 배달하거나 잃어버린다.
// 배달된 메시지는 모두 정확히 열려야 하고, 같은 메시지를 다시 배달하면 실패해야 한다.

import 'dart:math';

import 'package:contact/src/crypto/crypto_failure.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';
import 'ratchet_helpers.dart';

void main() {
  test('ratchet_random_order_and_loss_1000', () async {
    final rng = Random(20261221);
    final (alice, bob) = await makePair();
    // 시작자가 먼저 하나 보내 응답자가 보낼 수 있게 한다(hello 자리).
    final first = await alice.send(ptOf(0), t0);
    expect(await bob.receive(first, t0), ptOf(0));

    final toBob = <Msg>[];
    final toAlice = <Msg>[];
    final delivered = <(Msg, Party)>[];
    var sent = 1;
    var opened = 1;
    var lost = 0;
    var now = t0;
    while (sent < 1000 || toBob.isNotEmpty || toAlice.isNotEmpty) {
      now += rng.nextInt(1000);
      final action = rng.nextInt(10);
      if (sent < 1000 && action < 5) {
        final fromAlice = rng.nextBool();
        final m = await (fromAlice ? alice : bob).send(ptOf(sent), now);
        (fromAlice ? toBob : toAlice).add(m);
        sent++;
        continue;
      }
      final queue = rng.nextBool() ? toBob : toAlice;
      if (queue.isEmpty) continue;
      final m = queue.removeAt(rng.nextInt(queue.length));
      if (rng.nextInt(10) == 0) {
        lost++; // 잃어버림(서버 만료 등)
        continue;
      }
      final receiver = identical(queue, toBob) ? bob : alice;
      expect(await receiver.receive(m, now), m.pt);
      delivered.add((m, receiver));
      opened++;
      // 가끔 이미 받은 메시지를 다시 배달 → 실패, 상태 그대로.
      if (rng.nextInt(20) == 0) {
        final (old, oldReceiver) = delivered[rng.nextInt(delivered.length)];
        final before = oldReceiver.state.toBytes();
        try {
          await oldReceiver.receive(old, now);
          fail('다시 배달한 메시지가 열림');
        } on CryptoFailure {
          expect(oldReceiver.state.toBytes(), before);
        }
      }
    }
    expect(sent, 1000);
    expect(opened + lost, 1000);
    expect(lost, greaterThan(0));
    // 잃어버린 만큼만 건너뛴 열쇠가 남는다(1,000개 한도 안).
    expect(
      alice.state.skipped.length + bob.state.skipped.length,
      lessThanOrEqualTo(lost),
    );
  });
}
