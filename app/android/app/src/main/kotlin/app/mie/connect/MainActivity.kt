package app.mie.connect

import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine

// 앱의 유일한 화면(Activity).
//
// 캡처 막기(PLAN 2.7, S9a): 화면에 "보안(FLAG_SECURE)" 표시를 단다. 그러면 Android 가
// 이 앱 화면을 캡처·화면 녹화·최근 앱 미리보기·화면 전송(Cast)에서 모두 검게 만든다.
// - 앱 전체·항상 켠다. 끄는 코드 경로는 일부러 만들지 않았다(Dart 에서 끌 방법 없음).
// - super.onCreate 보다 먼저 건다: 첫 화면이 그려지기 전에 걸려야 첫 프레임부터 막힌다.
// - Android 에는 캡처 알림 채널이 없다: 캡처 자체가 막히므로 알릴 일이 없다
//   (Dart 의 ScreenGuard 는 Android 에서 빈 이벤트·"녹화 아님"을 돌려준다).
//
// 앱 잠금(S11b): local_auth(지문·얼굴·기기 암호 창 BiometricPrompt)는 FragmentActivity 가 있어야 해서
// FlutterActivity 대신 FlutterFragmentActivity 를 쓴다. 바꿀 때 아래 onCreate(setFlags 를 super.onCreate 앞에
// 두는 것), 알림 채널 붙이기·떼기, 권한 결과 넘기기를 그대로 옮겼다. FlutterFragmentActivity 도 이 세 메서드를
// 열어 두고 있다(configureFlutterEngine·cleanUpFlutterEngine·onRequestPermissionsResult).
// 테마: local_auth 안내대로 res/values/styles.xml 의 테마를 AppCompat 계열로 바꿨다(Android 8 이하 지문 창).
//
// 알림(S10b): 알림 채널(PushChannel.kt)을 엔진에 붙이고, Android 13+ 알림 권한 창의 결과를 넘겨준다
// (Flutter 알림 플러그인 없이 — PLAN 2.8).
class MainActivity : FlutterFragmentActivity() {
    private var push: PushChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        window.setFlags(
            WindowManager.LayoutParams.FLAG_SECURE,
            WindowManager.LayoutParams.FLAG_SECURE,
        )
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        push = PushChannel(this).also { it.register(flutterEngine.dartExecutor.binaryMessenger) }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        push?.unregister()
        push = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        push?.onRequestPermissionsResult(requestCode, grantResults)
    }
}
