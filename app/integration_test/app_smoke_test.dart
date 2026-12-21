// 실제 기기(또는 시뮬레이터)에서 앱이 뜨는지 확인한다. CI에서는 돌리지 않는다.
// 실행: flutter test integration_test -d <기기>
// 실제 저장소(Keychain/Keystore·SQLite)로 부팅해 이름 화면이나 대화 목록까지 가는지 본다.
import 'package:contact/src/app.dart';
import 'package:contact/src/core/clock.dart';
import 'package:contact/src/features/chats/chats_screen.dart';
import 'package:contact/src/features/onboarding/name_screen.dart';
import 'package:contact/src/wiring.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('앱이 뜨고 부팅 뒤 이름 화면 또는 대화 목록이 보인다', (tester) async {
    const clock = SystemClock();
    await tester.pumpWidget(
      ContactApp(controller: productionController(clock), clock: clock),
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));
    final name = find.byType(NameScreen).evaluate().isNotEmpty;
    final chats = find.byType(ChatsScreen).evaluate().isNotEmpty;
    expect(name || chats, isTrue);
  });
}
