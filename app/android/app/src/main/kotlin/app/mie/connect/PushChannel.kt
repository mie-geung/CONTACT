package app.mie.connect

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.provider.Settings
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.google.firebase.FirebaseApp
import com.google.firebase.installations.FirebaseInstallations
import com.google.firebase.messaging.FirebaseMessaging
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

// 알림 메서드 채널 — Android 쪽(S10b). Dart 쪽은 lib/src/platform/push.dart 의 MethodChannelPush.
//
// 메서드(이름은 Dart 와 같아야 함):
// - permissionStatus → Boolean: 지금 알림이 켜져 있는지(묻지 않음).
// - requestPermission → "granted" | "denied" | "unavailable": Android 13+ 는 OS 권한 창을 띄운다.
//   12 이하는 권한 창이 없으므로 지금 상태만 돌려준다. 화면이 없거나 이미 묻는 중이면 "unavailable"(창 못 띄움).
// - token → {"kind":"fcm","token":…} 또는 null: Firebase 설정 값이 없거나(앱을 Firebase 속성 없이 빌드),
//   Google Play 서비스가 없거나, 실패·10초 초과면 null. 예외를 Dart 로 던지지 않는다.
//   매니페스트에서 자동 시작을 꺼 두었으므로, 여기서 처음 토큰을 달라고 할 때(Dart 는 권한 허락·첫 친구 연결 뒤 묻기를 거친 뒤에만 부름) 비로소
//   Google 에 기기를 등록한다. 직접 getToken 을 부르면 자동 시작이 꺼져 있어도 토큰을 만든다.
// - clearAll: 이 앱이 띄운 알림을 모두 지운다.
// - deleteToken: FCM 토큰을 지우고 Firebase 설치 ID 도 지운다("모두 지우기", S11a·S12). 다음에 토큰을 달라고 하면 새 토큰이 나온다.
//   Firebase 가 없거나 실패·10초 초과여도 null 로 끝낸다(예외를 Dart 로 던지지 않음).
// - openSettings → Boolean: 휴대폰 설정의 이 앱 알림 화면을 연다(S11b, 알림 안내 화면의 "설정 열기").
//   Android 8(API 26)+ 는 앱 알림 설정(ACTION_APP_NOTIFICATION_SETTINGS), 7.x 나 그 화면이 없는 기기는 앱 정보 화면.
//   둘 다 못 열면 false.
//
// 지키는 것: 모든 일은 메인 스레드에서. 결과(Result)는 정확히 한 번만 부른다(두 번 부르면 앱이 죽는다).
// 토큰·결과 값은 로그에 찍지 않는다(Log 를 쓰지 않음).
class PushChannel(private val activity: Activity) : MethodChannel.MethodCallHandler {
    companion object {
        /// Dart 의 MethodChannelPush.channelName 과 같아야 한다.
        const val CHANNEL_NAME = "app.mie.connect/push"

        /// 알림 권한 요청 번호(MainActivity.onRequestPermissionsResult 에서 이 번호만 받는다).
        const val PERMISSION_REQUEST_CODE = 4610

        /// 토큰 기다리는 최대 시간.
        const val TOKEN_TIMEOUT_MS = 10_000L
    }

    private val context = activity.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null

    /// 지금 진행 중인 권한 요청의 결과 자리(없으면 null). 한 번에 하나만.
    private var pendingPermission: MethodChannel.Result? = null

    fun register(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, CHANNEL_NAME).also { it.setMethodCallHandler(this) }
    }

    fun unregister() {
        channel?.setMethodCallHandler(null)
        channel = null
        // 답을 받지 못한 권한 요청은 "창 못 띄움"으로 끝낸다(다음에 다시 묻게).
        val pending = pendingPermission
        pendingPermission = null
        pending?.success("unavailable")
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "permissionStatus" -> result.success(notificationsEnabled())
            "requestPermission" -> requestPermission(result)
            "token" -> token(result)
            "clearAll" -> {
                NotificationManagerCompat.from(context).cancelAll()
                result.success(null)
            }
            "deleteToken" -> deleteToken(result)
            "openSettings" -> result.success(openSettings())
            else -> result.notImplemented()
        }
    }

    private fun openSettings(): Boolean {
        if (activity.isFinishing || activity.isDestroyed) return false
        val pkg = context.packageName
        // 앱 정보 화면(어느 판이든 있음). 알림 설정 화면이 없는 기기에서도 여기서 알림으로 갈 수 있다.
        val details = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", pkg, null))
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val notif = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, pkg)
            if (start(notif)) return true
        }
        return start(details)
    }

    /// 화면을 연다. 열 화면이 없거나 막히면 false(예외를 Dart 로 던지지 않음).
    private fun start(intent: Intent): Boolean = try {
        activity.startActivity(intent)
        true
    } catch (e: ActivityNotFoundException) {
        false
    } catch (e: SecurityException) {
        false
    }

    private fun notificationsEnabled(): Boolean =
        NotificationManagerCompat.from(context).areNotificationsEnabled()

    private fun requestPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            // Android 12 이하: 실행 중 권한이 없다(기본 허락, 사용자가 설정에서 끌 수 있음).
            result.success(if (notificationsEnabled()) "granted" else "denied")
            return
        }
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            result.success("granted")
            return
        }
        if (pendingPermission != null || activity.isFinishing || activity.isDestroyed) {
            result.success("unavailable")
            return
        }
        pendingPermission = result
        ActivityCompat.requestPermissions(
            activity,
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            PERMISSION_REQUEST_CODE,
        )
    }

    /// MainActivity 가 넘겨준다. 우리 요청 번호면 결과를 Dart 로 돌려준다.
    fun onRequestPermissionsResult(requestCode: Int, grantResults: IntArray) {
        if (requestCode != PERMISSION_REQUEST_CODE) return
        val pending = pendingPermission ?: return
        pendingPermission = null
        val answer = when {
            // 빈 결과 = 사용자와의 대화가 끊김(창이 제대로 뜨지 않음) → 다음에 다시.
            grantResults.isEmpty() -> "unavailable"
            grantResults[0] == PackageManager.PERMISSION_GRANTED -> "granted"
            else -> "denied"
        }
        pending.success(answer)
    }

    // firebase-messaging 25.1 부터 getToken 이 "권장 안 함(deprecated)"으로 표시됐다. 새 방식(FID 등록)은
    // 서버 발송 필드(fid)도 바꿔야 해서 v1 에서는 아직 쓰지 않는다(docs/USER_TODO.md). 경고만 끈다.
    @Suppress("DEPRECATION")
    private fun token(result: MethodChannel.Result) {
        val reply = OnceReply(result)
        if (!notificationsEnabled()) {
            reply.send(null)
            return
        }
        val messaging: FirebaseMessaging? = try {
            // Firebase 값(문자열 자원)이 없으면 Firebase 가 시작하지 않아 앱 목록이 비어 있다 → 알림 꺼짐.
            if (FirebaseApp.getApps(context).isEmpty()) null else FirebaseMessaging.getInstance()
        } catch (e: Exception) {
            null
        }
        if (messaging == null) {
            reply.send(null)
            return
        }
        val timeout = Runnable { reply.send(null) }
        main.postDelayed(timeout, TOKEN_TIMEOUT_MS)
        try {
            // 끝나면 메인 스레드에서 불린다(Task 기본 동작).
            messaging.token.addOnCompleteListener { task ->
                main.removeCallbacks(timeout)
                val value: String? = if (task.isSuccessful) task.result else null
                if (value.isNullOrEmpty()) {
                    reply.send(null)
                } else {
                    reply.send(mapOf("kind" to "fcm", "token" to value))
                }
            }
        } catch (e: Exception) {
            main.removeCallbacks(timeout)
            reply.send(null)
        }
    }

    private fun deleteToken(result: MethodChannel.Result) {
        val reply = OnceReply(result)
        val messaging: FirebaseMessaging? = try {
            if (FirebaseApp.getApps(context).isEmpty()) null else FirebaseMessaging.getInstance()
        } catch (e: Exception) {
            null
        }
        if (messaging == null) {
            reply.send(null)
            return
        }
        val timeout = Runnable { reply.send(null) }
        main.postDelayed(timeout, TOKEN_TIMEOUT_MS)
        try {
            messaging.deleteToken().addOnCompleteListener {
                // S12 넓은 검정 10번: 토큰만 지우면 Firebase 설치 ID(FID)가 남아 Google 이 "지우기 전과 뒤가
                // 같은 설치"임을 안다. 설치 ID 도 지운다(다음 시작에 새 ID). 실패해도 조용히 넘어간다(THREAT_MODEL 3절).
                deleteInstallation {
                    main.removeCallbacks(timeout)
                    reply.send(null)
                }
            }
        } catch (e: Exception) {
            main.removeCallbacks(timeout)
            reply.send(null)
        }
    }

    /// Firebase 설치 ID 를 지우고 끝나면(성공·실패 모두) done 을 부른다.
    private fun deleteInstallation(done: () -> Unit) {
        try {
            FirebaseInstallations.getInstance().delete().addOnCompleteListener { done() }
        } catch (e: Exception) {
            done()
        }
    }

    /// 결과를 한 번만 보내는 작은 덮개(시간 초과와 Task 완료가 둘 다 와도 한 번). 메인 스레드에서만 쓴다.
    private class OnceReply(private val result: MethodChannel.Result) {
        private var sent = false

        fun send(value: Any?) {
            if (sent) return
            sent = true
            result.success(value)
        }
    }
}
