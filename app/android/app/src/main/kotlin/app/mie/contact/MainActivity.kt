package app.mie.contact

import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity

// 앱의 유일한 화면(Activity).
//
// 캡처 막기(PLAN 2.7, S9a): 화면에 "보안(FLAG_SECURE)" 표시를 단다. 그러면 Android 가
// 이 앱 화면을 캡처·화면 녹화·최근 앱 미리보기·화면 전송(Cast)에서 모두 검게 만든다.
// - 앱 전체·항상 켠다. 끄는 코드 경로는 일부러 만들지 않았다(Dart 에서 끌 방법 없음).
// - super.onCreate 보다 먼저 건다: 첫 화면이 그려지기 전에 걸려야 첫 프레임부터 막힌다.
// - Android 에는 캡처 알림 채널이 없다: 캡처 자체가 막히므로 알릴 일이 없다
//   (Dart 의 ScreenGuard 는 Android 에서 빈 이벤트·"녹화 아님"을 돌려준다).
//
// 주의: S11 에서 앱 잠금(local_auth) 때문에 FlutterFragmentActivity 로 바꾸더라도
// 이 onCreate(특히 setFlags 를 super.onCreate 앞에 두는 것)를 그대로 옮길 것.
class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        window.setFlags(
            WindowManager.LayoutParams.FLAG_SECURE,
            WindowManager.LayoutParams.FLAG_SECURE,
        )
        super.onCreate(savedInstanceState)
    }
}
