// Double Ratchet 테스트 (PROTOCOL 6.3).

import 'dart:typed_data';

import 'package:contact/src/crypto/bytes.dart';
import 'package:contact/src/crypto/crypto_failure.dart';
import 'package:contact/src/crypto/primitives.dart';
import 'package:contact/src/crypto/ratchet.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';
import 'ratchet_helpers.dart';

Matcher _failsWith([String? code]) => throwsA(
  code == null
      ? isA<CryptoFailure>()
      : isA<CryptoFailure>().having((e) => e.code, 'code', code),
);

const int _day = 24 * 60 * 60 * 1000;

void main() {
  test('ratchet_roundtrip_100', () async {
    final (alice, bob) = await makePair();
    // 시작자가 먼저 보낸다(hello 자리). 그 뒤 방향을 섞어 100통.
    var i = 0;
    expect(await bob.receive(await alice.send(ptOf(i), t0), t0), ptOf(i));
    final pattern = [true, true, false, true, false, false, false, true];
    for (i = 1; i < 100; i++) {
      final fromAlice = pattern[i % pattern.length];
      final (s, r) = fromAlice ? (alice, bob) : (bob, alice);
      final m = await s.send(ptOf(i), t0 + i);
      expect(await r.receive(m, t0 + i), ptOf(i), reason: 'msg $i');
    }
    expect(alice.state.skipped, isEmpty);
    expect(bob.state.skipped, isEmpty);
  });

  test('ratchet_out_of_order', () async {
    final (alice, bob) = await makePair();
    final m0 = await alice.send(ptOf(0), t0);
    final m1 = await alice.send(ptOf(1), t0);
    final m2 = await alice.send(ptOf(2), t0);
    expect(await bob.receive(m2, t0), ptOf(2));
    expect(bob.state.skipped.length, 2);
    // Bob 이 답하고 Alice 가 새 체인으로 보냄.
    final b0 = await bob.send(ptOf(10), t0);
    expect(await alice.receive(b0, t0), ptOf(10));
    final a3 = await alice.send(ptOf(3), t0);
    final a4 = await alice.send(ptOf(4), t0);
    expect(await bob.receive(a4, t0), ptOf(4));
    expect(await bob.receive(m0, t0), ptOf(0));
    expect(await bob.receive(a3, t0), ptOf(3));
    expect(await bob.receive(m1, t0), ptOf(1));
    expect(bob.state.skipped, isEmpty);
  });

  test('ratchet_skip_limit_1000', () async {
    final (alice, bob) = await makePair();
    await bob.receive(await alice.send(ptOf(0), t0), t0); // nr = 1
    final msgs = <Msg>[];
    for (var i = 1; i <= 1002; i++) {
      msgs.add(await alice.send(ptOf(i), t0));
    }
    // n − Nr = 1002 − 1 = 1001 > 1000 → 버림(복호화를 해 보기 전에).
    await expectLater(
      ratchetDecrypt(bob.state, msgs[1001].header, msgs[1001].ct, bob.ad, t0),
      _failsWith('limit'),
    );
    // 가짜 큰 n 도 바로 버림.
    await expectLater(
      ratchetDecrypt(
        bob.state,
        RatchetHeader(dhPub: msgs[0].header.dhPub, pn: 0, n: 0xFFFFFFF0),
        Uint8List(16),
        bob.ad,
        t0,
      ),
      _failsWith('limit'),
    );
    // n − Nr = 1000 → 받음(1000개 저장).
    expect(await bob.receive(msgs[1000], t0), ptOf(1001));
    expect(bob.state.skipped.length, 1000);
    // 새 DH 단계에서 n > 1000 이면 버림.
    final (a2, b2) = await makePair();
    final far = <Msg>[];
    for (var i = 0; i <= 1001; i++) {
      far.add(await a2.send(ptOf(i), t0));
    }
    await expectLater(
      ratchetDecrypt(b2.state, far[1001].header, far[1001].ct, b2.ad, t0),
      _failsWith('limit'),
    );
    expect(await b2.receive(far[1000], t0), ptOf(1000));
  });

  test('ratchet_skipped_keys_expire_7d', () async {
    final (alice, bob) = await makePair();
    final m0 = await alice.send(ptOf(0), t0);
    final m1 = await alice.send(ptOf(1), t0);
    final m2 = await alice.send(ptOf(2), t0);
    await bob.receive(m2, t0); // 0, 1 저장(시각 t0).
    // 7일이 되기 1ms 전에는 열림.
    expect(await bob.receive(m0, t0 + 7 * _day - 1), ptOf(0));
    // 7일이 되면 지워져 열리지 않음(그리고 지운 상태로 남지 않게 실패만).
    await expectLater(
      ratchetDecrypt(bob.state, m1.header, m1.ct, bob.ad, t0 + 7 * _day),
      _failsWith(),
    );
    // 보내기·받기 성공 때 오래된 열쇠가 빠진다.
    final b0 = await bob.send(ptOf(9), t0 + 7 * _day);
    expect(bob.state.skipped, isEmpty);
    expect(await alice.receive(b0, t0 + 7 * _day), ptOf(9));
  });

  test('ratchet_replay_rejected', () async {
    final (alice, bob) = await makePair();
    final m0 = await alice.send(ptOf(0), t0);
    final m1 = await alice.send(ptOf(1), t0);
    final m2 = await alice.send(ptOf(2), t0);
    await bob.receive(m0, t0);
    await expectLater(bob.receive(m0, t0), _failsWith('replay'));
    await bob.receive(m2, t0); // m1 은 건너뛴 열쇠로.
    await bob.receive(m1, t0);
    // 건너뛴 열쇠는 한 번 쓰면 지워진다.
    await expectLater(bob.receive(m1, t0), _failsWith());
    await expectLater(bob.receive(m2, t0), _failsWith('replay'));
    // DH 단계를 지난 뒤 옛 체인의 메시지가 다시 와도 실패.
    final b0 = await bob.send(ptOf(5), t0);
    await alice.receive(b0, t0);
    await bob.receive(await alice.send(ptOf(6), t0), t0);
    await expectLater(bob.receive(m0, t0), _failsWith());
    await expectLater(alice.receive(b0, t0), _failsWith());
  });

  test('ratchet_tamper_header_rejected', () async {
    final (alice, bob) = await makePair();
    await bob.receive(await alice.send(ptOf(0), t0), t0);
    final m = await alice.send(ptOf(1), t0);
    final tampered = [
      RatchetHeader(dhPub: m.header.dhPub, pn: m.header.pn + 1, n: m.header.n),
      RatchetHeader(dhPub: m.header.dhPub, pn: m.header.pn, n: m.header.n + 1),
      RatchetHeader(
        dhPub: Uint8List.fromList(m.header.dhPub)..[5] ^= 1,
        pn: m.header.pn,
        n: m.header.n,
      ),
      RatchetHeader(dhPub: (await x25519NewKeyPair()).publicKey, pn: 0, n: 0),
    ];
    final before = bob.state.toBytes();
    for (final h in tampered) {
      await expectLater(
        ratchetDecrypt(bob.state, h, m.ct, bob.ad, t0),
        _failsWith(),
      );
    }
    expect(bob.state.toBytes(), before);
    expect(await bob.receive(m, t0), ptOf(1));
    // 헤더 바이트 길이가 틀림.
    expect(
      () => RatchetHeader.parse(Uint8List(39)),
      throwsA(isA<CryptoFailure>()),
    );
    expect(
      () => RatchetHeader.parse(Uint8List(41)),
      throwsA(isA<CryptoFailure>()),
    );
    final h = RatchetHeader.parse(m.header.encode());
    expect(h.n, m.header.n);
    expect(h.pn, m.header.pn);
  });

  test('ratchet_tamper_ct_rejected', () async {
    final (alice, bob) = await makePair();
    final m = await alice.send(ptOf(0), t0);
    for (final i in [0, m.ct.length ~/ 2, m.ct.length - 1]) {
      final bad = Uint8List.fromList(m.ct)..[i] ^= 0x80;
      await expectLater(
        ratchetDecrypt(bob.state, m.header, bad, bob.ad, t0),
        _failsWith('bad_tag'),
      );
    }
    await expectLater(
      ratchetDecrypt(bob.state, m.header, m.ct.sublist(1), bob.ad, t0),
      _failsWith(),
    );
    await expectLater(
      ratchetDecrypt(bob.state, m.header, Uint8List(0), bob.ad, t0),
      _failsWith(),
    );
    expect(await bob.receive(m, t0), ptOf(0));
  });

  test('ratchet_wrong_ad_rejected', () async {
    final (alice, bob) = await makePair();
    final m = await alice.send(ptOf(0), t0);
    final wrongAd = Uint8List.fromList(bob.ad)..[137] ^= 1;
    await expectLater(
      ratchetDecrypt(bob.state, m.header, m.ct, wrongAd, t0),
      _failsWith('bad_tag'),
    );
    expect(await bob.receive(m, t0), ptOf(0));
  });

  test('ratchet_failure_leaves_state_unchanged', () async {
    final (alice, bob) = await makePair();
    await bob.receive(await alice.send(ptOf(0), t0), t0);
    final m1 = await alice.send(ptOf(1), t0);
    final m2 = await alice.send(ptOf(2), t0);
    await bob.receive(m2, t0);
    final before = bob.state.toBytes();
    final state = bob.state;
    final bad = Uint8List.fromList(m1.ct)..[0] ^= 1;
    // 건너뛴 열쇠로 여는 길, 지금 체인 길, 새 DH 길 모두 실패해도 그대로.
    await expectLater(
      ratchetDecrypt(state, m1.header, bad, bob.ad, t0),
      _failsWith(),
    );
    final m3 = await alice.send(ptOf(3), t0);
    await expectLater(
      ratchetDecrypt(state, m3.header, Uint8List(20), bob.ad, t0),
      _failsWith(),
    );
    await expectLater(
      ratchetDecrypt(
        state,
        RatchetHeader(dhPub: (await x25519NewKeyPair()).publicKey, pn: 5, n: 3),
        Uint8List(20),
        bob.ad,
        t0,
      ),
      _failsWith(),
    );
    expect(identical(state, bob.state), isTrue);
    expect(bob.state.toBytes(), before);
    expect(await bob.receive(m1, t0), ptOf(1));
    expect(await bob.receive(m3, t0), ptOf(3));
  });

  test('ratchet_state_serialization_roundtrip', () async {
    final (alice, bob) = await makePair();
    final m0 = await alice.send(ptOf(0), t0);
    final m1 = await alice.send(ptOf(1), t0);
    await bob.receive(m1, t0 + 5);
    final bytes = bob.state.toBytes();
    expect(bytes[0], ratchetStateVersion);
    final restored = RatchetState.fromBytes(bytes);
    expect(restored.toBytes(), bytes);
    expect(restored.skipped.single.n, 0);
    expect(restored.skipped.single.storedAtMs, t0 + 5);
    bob.state = restored;
    expect(await bob.receive(m0, t0), ptOf(0));
    final b0 = await bob.send(ptOf(7), t0);
    alice.state = RatchetState.fromBytes(alice.state.toBytes());
    expect(await alice.receive(b0, t0), ptOf(7));
    // 처음 상태(체인 없음)도 왕복.
    final (_, fresh) = await makePair();
    final f = RatchetState.fromBytes(fresh.state.toBytes());
    expect(f.dhr, isNull);
    expect(f.cks, isNull);
    expect(f.toBytes(), fresh.state.toBytes());
    // toString 에 비밀이 없다.
    expect(bob.state.toString(), isNot(contains(toHex(bob.state.rk.bytes))));
  });

  test('ratchet_state_bad_bytes_rejected', () async {
    final (alice, bob) = await makePair();
    await bob.receive(await alice.send(ptOf(0), t0), t0);
    final m1 = await alice.send(ptOf(1), t0);
    final m3 = await alice.send(ptOf(3), t0);
    await bob.receive(m3, t0);
    expect(m1.pt, isNotEmpty);
    final good = bob.state.toBytes();
    final fails = throwsA(
      isA<CryptoFailure>().having((e) => e.code, 'code', 'bad_state'),
    );
    expect(() => RatchetState.fromBytes(const []), fails);
    expect(
      () => RatchetState.fromBytes(good.sublist(0, good.length - 1)),
      fails,
    );
    expect(() => RatchetState.fromBytes([...good, 0]), fails);
    expect(() => RatchetState.fromBytes([2, ...good.sublist(1)]), fails);
    expect(() => RatchetState.fromBytes([1, 0x08, ...good.sublist(2)]), fails);
    // 건너뛴 열쇠 개수가 1000을 넘음(개수 칸 = 저장 형식에서 skipped 앞 2바이트).
    final countAt = good.length - 2 - 76 * bob.state.skipped.length;
    final over = Uint8List.fromList(good)
      ..[countAt] = 0x03
      ..[countAt + 1] = 0xE9; // 1001
    expect(() => RatchetState.fromBytes(over), fails);
    // 같은 건너뛴 열쇠가 두 번.
    final entry = good.sublist(countAt + 2, countAt + 2 + 76);
    final dup = Uint8List.fromList([
      ...good.sublist(0, countAt),
      0,
      bob.state.skipped.length + 1,
      ...good.sublist(countAt + 2),
      ...entry,
    ]);
    expect(() => RatchetState.fromBytes(dup), fails);
    // 시각의 맨 위 비트가 1(음수).
    final neg = Uint8List.fromList(good)..[countAt + 2 + 68] = 0x80;
    expect(() => RatchetState.fromBytes(neg), fails);
    // 너무 긴 입력.
    expect(() => RatchetState.fromBytes(Uint8List(80000)), fails);
  });

  test('ratchet_forward_secrecy', () async {
    final (alice, bob) = await makePair();
    final m0 = await alice.send(ptOf(0), t0);
    await bob.receive(m0, t0);
    final oldBob = RatchetState.fromBytes(bob.state.toBytes());
    // 지금 상태는 이미 연 메시지를 다시 열 수 없고, 쓴 mk 는 상태 바이트에 남지 않는다.
    await expectLater(bob.receive(m0, t0), _failsWith());
    expect(bob.state.skipped, isEmpty);
    // 한 바퀴 DH 단계를 돈 뒤: Bob 의 지난 상태 복사본으로는 새 메시지를 열 수 없다.
    await alice.receive(await bob.send(ptOf(1), t0), t0);
    final a1 = await alice.send(ptOf(2), t0);
    await bob.receive(a1, t0);
    await alice.receive(await bob.send(ptOf(3), t0), t0);
    final a2 = await alice.send(ptOf(4), t0);
    await expectLater(
      ratchetDecrypt(oldBob, a2.header, a2.ct, bob.ad, t0),
      _failsWith(),
    );
    expect(await bob.receive(a2, t0), ptOf(4));
    // 지난 상태를 지우면(destroy) 비밀 값이 0이 된다.
    oldBob.destroy();
    expect(isAllZero(oldBob.rk.bytes), isTrue);
    expect(isAllZero(oldBob.dhs.privateKey.bytes), isTrue);
  });

  test('ratchet_old_chain_abandoned_when_pn_gap_over_1000', () async {
    for (final (gap, abandoned) in [(1001, true), (1000, false)]) {
      final (alice, bob) = await makePair();
      await bob.receive(await alice.send(ptOf(0), t0), t0); // Bob nr = 1
      final lost = <Msg>[];
      for (var i = 0; i < gap; i++) {
        lost.add(await alice.send(ptOf(i), t0)); // Bob 은 받지 못함
      }
      await alice.receive(await bob.send(ptOf(1), t0), t0);
      final next = await alice.send(ptOf(2), t0); // pn = 1 + gap
      expect(next.header.pn, 1 + gap);
      expect(await bob.receive(next, t0), ptOf(2));
      if (abandoned) {
        // 옛 체인 열쇠를 만들지 않고 진행: 저장된 것 없음, 옛 메시지는 못 엶.
        expect(bob.state.skipped, isEmpty);
        await expectLater(bob.receive(lost.first, t0), _failsWith());
      } else {
        expect(bob.state.skipped.length, 1000);
        expect(await bob.receive(lost.first, t0), ptOf(0));
      }
      // 그 뒤 새 메시지는 열림.
      expect(await bob.receive(await alice.send(ptOf(3), t0), t0), ptOf(3));
      expect(await alice.receive(await bob.send(ptOf(4), t0), t0), ptOf(4));
    }
  });

  test('ratchet_skipped_total_evicts_oldest', () async {
    final (alice, bob) = await makePair();
    final chain1 = <Msg>[];
    for (var i = 0; i <= 600; i++) {
      chain1.add(await alice.send(ptOf(i), t0));
    }
    await bob.receive(chain1[600], t0); // 0..599 저장(600개)
    expect(bob.state.skipped.length, 600);
    await alice.receive(await bob.send(ptOf(9), t0), t0);
    final chain2 = <Msg>[];
    for (var i = 0; i <= 600; i++) {
      chain2.add(await alice.send(ptOf(1000 + i), t0 + 1));
    }
    await bob.receive(chain2[600], t0 + 1); // 600개 더 → 1200 → 오래된 200개 지움
    expect(bob.state.skipped.length, 1000);
    await expectLater(bob.receive(chain1[0], t0), _failsWith());
    await expectLater(bob.receive(chain1[199], t0), _failsWith());
    expect(await bob.receive(chain1[200], t0), ptOf(200));
    expect(await bob.receive(chain2[0], t0), ptOf(1000));
    expect(await bob.receive(chain2[599], t0), ptOf(1599));
  });

  test('ratchet_bad_tag_does_not_abandon_or_evict', () async {
    final (alice, bob) = await makePair();
    final chain1 = <Msg>[];
    for (var i = 0; i <= 600; i++) {
      chain1.add(await alice.send(ptOf(i), t0));
    }
    await bob.receive(chain1[600], t0);
    await alice.receive(await bob.send(ptOf(9), t0), t0);
    final before = bob.state.toBytes();
    // 새 DH 단계 + 건너뛰기 600개(합계 1200 → 밀어내기 대상)인데 태그가 틀림.
    final chain2 = <Msg>[];
    for (var i = 0; i <= 600; i++) {
      chain2.add(await alice.send(ptOf(i), t0));
    }
    final forged = Uint8List.fromList(chain2[600].ct)..[0] ^= 1;
    await expectLater(
      ratchetDecrypt(bob.state, chain2[600].header, forged, bob.ad, t0),
      _failsWith('bad_tag'),
    );
    // pn 이 아주 커서 옛 체인을 버리게 하는 가짜 메시지(태그 틀림).
    await expectLater(
      ratchetDecrypt(
        bob.state,
        RatchetHeader(dhPub: chain2[0].header.dhPub, pn: 5000, n: 0),
        chain2[0].ct,
        bob.ad,
        t0,
      ),
      _failsWith('bad_tag'),
    );
    // 아무것도 버려지거나 밀려나지 않았다.
    expect(bob.state.toBytes(), before);
    expect(bob.state.skipped.length, 600);
    expect(await bob.receive(chain1[0], t0), ptOf(0));
    expect(await bob.receive(chain2[600], t0), ptOf(600));
  });

  test('ratchet_encrypt_does_not_mutate_input', () async {
    final (alice, bob) = await makePair();
    final input = alice.state;
    final before = input.toBytes();
    final r1 = await ratchetEncrypt(input, ptOf(1), alice.ad, t0);
    expect(input.toBytes(), before);
    expect(input.ns, 0);
    expect(r1.state.ns, 1);
    expect(identical(r1.state, input), isFalse);
    // 같은 입력으로 다시 부르면 같은 번호(=같은 mk)가 나온다 — 그래서 부르는 쪽은 새 상태를
    // 저장한 뒤에만 보내야 한다(PROTOCOL 6.3). 여기서는 입력이 그대로임을 확인할 뿐.
    final r2 = await ratchetEncrypt(input, ptOf(1), alice.ad, t0);
    expect(r2.header.n, r1.header.n);
    // 상태가 가진 열쇠는 밖에서 고칠 수 없다.
    expect(() => input.rk.bytes[0] = 1, throwsUnsupportedError);
    expect(() => input.dhs.publicKey[0] = 1, throwsUnsupportedError);
    expect(input.skipped.clear, throwsUnsupportedError);
    // 새 상태를 지워도(destroy) 입력은 그대로(비밀 값을 나눠 쓰지 않음).
    r1.state.destroy();
    expect(input.toBytes(), before);
    expect(
      await bob.receive(Msg(r2.header, r2.ciphertext, ptOf(1)), t0),
      ptOf(1),
    );
    // R 은 첫 메시지를 받기 전에는 보낼 수 없다.
    final (_, b2) = await makePair();
    await expectLater(
      ratchetEncrypt(b2.state, ptOf(1), b2.ad, t0),
      _failsWith('cannot_send'),
    );
  });

  test('ratchet_message_keys_unique', () async {
    final (alice, bob) = await makePair();
    final keys = <String>{};
    final nonces = <String>{};
    final pairs = [(alice, bob), (bob, alice)];
    for (var i = 0; i < 1000; i++) {
      // 방향을 가끔 바꿔 여러 체인을 거친다(첫 메시지는 시작자).
      final (s, r) = pairs[(i ~/ 97) % 2];
      final cks = s.state.cks!;
      final (mk, _) = await kdfCk(cks);
      final (key, nonce) = await messageKeyAndNonce(mk);
      keys.add(toHex(key.bytes));
      nonces.add(toHex(nonce));
      final m = await s.send(ptOf(i), t0);
      // 암호화가 실제로 이 key·nonce 를 썼는지 확인.
      final pt = await xchachaDecrypt(
        key: key.bytes,
        nonce: nonce,
        ciphertext: m.ct,
        aad: [...s.ad, ...m.header.encode()],
      );
      expect(pt, ptOf(i));
      expect(await r.receive(m, t0), ptOf(i));
    }
    expect(keys.length, 1000);
    expect(nonces.length, 1000);
  });

  test('ratchet_prune_skipped_7d', () async {
    final (alice, bob) = await makePair();
    final m0 = await alice.send(ptOf(0), t0);
    await alice.send(ptOf(1), t0);
    final m2 = await alice.send(ptOf(2), t0);
    await bob.receive(m2, t0);
    final state = bob.state;
    final before = state.toBytes();
    expect(pruneSkipped(state, t0 + 7 * _day - 1).skipped.length, 2);
    final pruned = pruneSkipped(state, t0 + 7 * _day);
    expect(pruned.skipped, isEmpty);
    expect(state.toBytes(), before); // 입력은 그대로
    await expectLater(
      ratchetDecrypt(pruned, m0.header, m0.ct, bob.ad, t0),
      _failsWith(),
    );
    // 다른 값은 그대로.
    expect(pruned.nr, state.nr);
    expect(pruned.rk.bytes, state.rk.bytes);
  });
}
