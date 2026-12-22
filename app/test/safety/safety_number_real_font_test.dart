// 안전 번호 화면을 **실제 글꼴(Inter)**로 그려 본다(S11a 최종 검정).
//
// 화면은 한 묶음(5자리)의 폭을 재서 한 줄에 몇 묶음을 놓을지 정한다. 시험 기본 글꼴은 모든 글자 폭이 같아
// "재는 글꼴"과 "그리는 글꼴"이 달라도 드러나지 않는다. 실제 앱은 테마 글꼴 Inter 로 그리므로, 여기서는 Inter 를
// 불러와 360dp(흔한 Android 폭)·375dp(iPhone) 보통 글자 크기에서 넘치지 않고 12묶음이 모두 화면 안에 있는지 본다.
// 400dp 에서는 Inter 로 재야 나오는 "한 줄 4묶음"을 확인해, 재는 글꼴이 그리는 글꼴과 같은지 본다.
// 글꼴을 불러오면 같은 파일의 다른 시험에도 영향을 주므로 이 파일에 따로 둔다.

import 'dart:io';

import 'package:contact/src/features/safety/safety_number_screen.dart';
import 'package:contact/src/features/safety/safety_service.dart';
import 'package:contact/src/l10n/app_localizations.dart';
import 'package:contact/src/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'safety_fakes.dart';

void main() {
  setUpAll(() async {
    final loader = FontLoader('Inter');
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      final bytes = File('assets/fonts/Inter-$w.ttf').readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  });

  for (final size in const [
    Size(360, 740),
    Size(375, 812),
    Size(320, 640),
    Size(400, 800),
  ]) {
    testWidgets('safety_number_real_font_fits ${size.width.toInt()}dp x1.0', (
      tester,
    ) async {
      final safety = FakeSafety()
        ..groups = [for (var i = 0; i < 12; i++) '${i % 10}' * 5]
        ..peers['r'] = const PeerInfo(roomId: 'r', contactId: 'c', name: 'Mia');
      tester.view.physicalSize = size * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: buildAppTheme(),
          locale: const Locale('en'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SafetyNumberScreen(
            safety: safety,
            roomId: 'r',
            peerName: 'Mia',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '넘침 없음');
      // 묶음 폭은 실제로 그리는 글꼴(Inter)로 잰다: 400dp(쓸 수 있는 폭 352)에서는 Inter 4묶음(약 327)이
      // 들어가므로 한 줄 4묶음. 다른 글꼴로 재면 여기서 3묶음이 되거나, 기기에서 더 좁은 글꼴로 재 넘친다.
      if (size.width == 400) {
        expect(find.byKey(const Key('safety.grid.4')), findsOneWidget);
      }
      for (var i = 0; i < 12; i++) {
        final f = find.byKey(Key('safety.group.$i'));
        await tester.ensureVisible(f);
        final r = tester.getRect(f);
        expect(r.left, greaterThanOrEqualTo(0), reason: '묶음 $i 왼쪽');
        expect(r.right, lessThanOrEqualTo(size.width), reason: '묶음 $i 오른쪽');
      }
    });
  }
}
