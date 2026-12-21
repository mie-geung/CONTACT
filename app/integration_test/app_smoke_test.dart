// 실제 기기(또는 시뮬레이터)에서 앱이 뜨는지 확인한다. CI에서는 돌리지 않는다.
// 실행: flutter test integration_test -d <기기>
import 'package:contact/src/app.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('앱이 뜨고 시작 화면이 보인다', (tester) async {
    await tester.pumpWidget(const ContactApp());
    await tester.pumpAndSettle();
    expect(find.text('CONTACT'), findsOneWidget);
    expect(find.text('Make talk easy'), findsOneWidget);
  });
}
