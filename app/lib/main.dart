// 앱 시작점.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'src/app.dart';
import 'src/ui/orientation.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  // 글꼴 Inter 의 라이선스(SIL OFL)를 앱의 라이선스 목록에 올린다.
  LicenseRegistry.addLicense(() async* {
    final text = await rootBundle.loadString('assets/fonts/OFL.txt');
    yield LicenseEntryWithLineBreaks(['Inter'], text);
  });

  // (제안) 디자인이 세로 화면뿐이라 세로로만 쓴다(S0 검정 9번). iPhone 은 Info.plist 에서도
  // 세로만 허용한다. iPad 는 화면 나누기(멀티태스킹) 때문에 OS 가 이 요청을 무시할 수 있다.
  SystemChrome.setPreferredOrientations(appOrientations);

  runApp(const ContactApp());
}
