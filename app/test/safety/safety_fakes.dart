// 설정·안전 화면 시험용 가짜(S11a): 메모리 SafetyService, 링크 열기, 앱 판.

import 'dart:async';

import 'package:contact/src/features/safety/app_lock.dart';
import 'package:contact/src/features/safety/safety_service.dart';
import 'package:contact/src/features/settings/default_timer_screen.dart';
import 'package:contact/src/features/settings/settings_scope.dart';

class MemoryDefaultTimer implements DefaultTimerStore {
  int ttl = 86400;

  @override
  Future<int> load() async => ttl;

  @override
  Future<void> save(int v) async => ttl = v;
}

class FakeSafety implements SafetyService {
  String name = 'Alex';
  final List<BlockedPerson> blockedPeople = [];
  final Map<String, PeerInfo> peers = {};
  List<String>? groups = [
    for (var i = 0; i < 12; i++) (10000 + i * 1111).toString(),
  ];
  NameChangeResult nameResult = NameChangeResult.saved;
  bool unblockOk = true;
  bool blockOk = true;
  final List<String> calls = [];

  final StreamController<void> _changes = StreamController<void>.broadcast();

  @override
  Stream<void> get changes => _changes.stream;

  @override
  final MemoryDefaultTimer defaultTimer = MemoryDefaultTimer();

  @override
  final MemoryAppLockStore appLock = MemoryAppLockStore();

  @override
  Future<String> myName() async => name;

  @override
  Future<NameChangeResult> changeName(String raw) async {
    calls.add('name:$raw');
    if (nameResult == NameChangeResult.saved) name = raw.trim();
    return nameResult;
  }

  @override
  Future<List<BlockedPerson>> blocked() async => List.of(blockedPeople);

  @override
  Future<bool> block(String roomId) async {
    calls.add('block:$roomId');
    if (!blockOk) return false;
    final p = peers.remove(roomId);
    if (p != null) {
      blockedPeople.add(BlockedPerson(contactId: p.contactId, name: p.name));
    }
    _changes.add(null);
    return true;
  }

  @override
  Future<bool> unblock(String contactId) async {
    calls.add('unblock:$contactId');
    if (!unblockOk) return false;
    blockedPeople.removeWhere((b) => b.contactId == contactId);
    _changes.add(null);
    return true;
  }

  @override
  Future<PeerInfo?> peer(String roomId) async => peers[roomId];

  @override
  Future<List<String>?> safetyNumber(String roomId) async =>
      peers.containsKey(roomId) ? groups : null;
}

class FakeLinks implements LinkOpener {
  final List<Uri> opened = [];
  bool ok = true;

  @override
  Future<bool> open(Uri uri) async {
    opened.add(uri);
    return ok;
  }
}

class FakeVersion implements AppVersion {
  FakeVersion(this.value);
  final String? value;

  @override
  Future<String?> read() async => value;
}
