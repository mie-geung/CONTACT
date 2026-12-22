package app.mie.connect

import android.Manifest
import android.app.ActivityManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.google.firebase.messaging.FirebaseMessagingService
import com.google.firebase.messaging.RemoteMessage

// 알림 받기(S10b, docs/stages/S10.md, PROTOCOL 3.5).
//
// 서버는 Firebase Cloud Messaging 으로 "데이터 메시지" {"k":"n"} 만 보낸다(보낸 사람·내용·ID 없음).
// 이 서비스가 그것을 받아 고정 문구 "새 메시지" 알림 하나를 띄운다. 앱(Flutter)이 꺼져 있어도 Android 가
// 이 서비스만 깨워 부른다.
//
// 지키는 것
// - 데이터가 정확히 {"k":"n"} 일 때만(키 하나, 값 "n"). 그 밖은 버린다.
// - 앱이 앞에 있으면 띄우지 않는다(실시간 연결로 이미 받음. 서버도 연결이 있으면 안 보내지만 막 끊긴 순간 등 경쟁이 있음).
// - 알림은 tag "new", id 1 하나로 덮어쓴다(여러 개 쌓이지 않음). 제목 없음, 글은 strings.xml 의 new_message.
// - 봉투가 만료되면 Android 가 알림을 스스로 지운다: setTimeoutAfter(남은 ms), 남은 ms = min(ttl, 보낸 시각 + ttl − 지금).
//   Android 8(API 26) 이상에서만 된다. 7.x(API 24·25)는 다음에 앱을 열 때 지운다(Dart 가 앞으로 올 때 clearAll).
//   같은 tag·id 로 덮으므로 나중 알림의 남은 시간이 이긴다: 더 짧으면 앞 메시지가 아직 살아 있어도 알림이 일찍
//   사라진다(늦게 남는 쪽이 아니라 받아들임).
// - 알림 권한이 없으면 아무것도 하지 않는다.
// - 토큰을 기억하지 않는다(onNewToken). 앱이 다음에 열릴 때 Dart 가 토큰을 다시 받아 바뀌었으면 서버에 넣는다.
// - 로그(Log.*)를 찍지 않는다(데이터·토큰 모두).
class PushService : FirebaseMessagingService() {
    companion object {
        /// 알림 채널 ID(Android 8+). 사용자가 설정에서 보는 이름은 strings.xml 의 channel_messages.
        const val CHANNEL_ID = "messages"
        const val NOTIFICATION_TAG = "new"
        const val NOTIFICATION_ID = 1

        /// 남은 시간 상한: 우리 메시지 최대 수명 7일(기기 시계가 틀린 경우 자름).
        const val MAX_LEFT_MS = 7L * 24 * 60 * 60 * 1000
    }

    override fun onMessageReceived(message: RemoteMessage) {
        val data = message.data
        if (data.size != 1 || data["k"] != "n") return
        if (isAppInForeground()) return
        // 보낸 시각(ms, 1970 기준)과 TTL(초)은 FCM 이 채워 주는 공개 값이다(RemoteMessage 판 문서 확인).
        // 남은 시간 = min(ttl, 보낸 시각 + ttl − 지금). 받은 때부터 ttl 을 넘지 않게 자른다:
        // 기기 시계가 늦으면 "보낸 시각 + ttl − 지금" 이 실제보다 길어져 알림이 만료 뒤에도 남을 수 있다.
        // ttl 로 자르면 늦게 남는 것은 배달 지연만큼뿐이다. (시계가 빠르면 일찍 사라짐 — 안전한 쪽.)
        val ttlMs = message.ttl * 1000L
        var leftMs = minOf(ttlMs, message.sentTime + ttlMs - System.currentTimeMillis())
        if (leftMs <= 0L) return
        if (leftMs > MAX_LEFT_MS) leftMs = MAX_LEFT_MS
        show(leftMs)
    }

    // firebase-messaging 25.1 부터 토큰 API 가 "권장 안 함(deprecated)"으로 표시됐다(새 방식 FID 는 서버 쪽도 바꿔야
    // 해서 아직 쓰지 않음 — docs/USER_TODO.md). 경고만 끈다.
    @Suppress("OVERRIDE_DEPRECATION", "DEPRECATION")
    override fun onNewToken(token: String) {
        // 일부러 아무것도 하지 않는다(파일·SharedPreferences 에 쓰지 않음). 위 설명 참고.
    }

    private fun isAppInForeground(): Boolean {
        val info = ActivityManager.RunningAppProcessInfo()
        ActivityManager.getMyMemoryState(info)
        return info.importance <= ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND
    }

    private fun show(leftMs: Long) {
        val manager = NotificationManagerCompat.from(this)
        if (!manager.areNotificationsEnabled()) return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            return
        }
        ensureChannel()
        // 누르면 앱을 연다(런처에서 여는 것과 같은 의도). 다른 앱이 바꿀 수 없게 IMMUTABLE.
        val open = Intent(this, MainActivity::class.java).apply {
            action = Intent.ACTION_MAIN
            addCategory(Intent.CATEGORY_LAUNCHER)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED)
        }
        val pending = PendingIntent.getActivity(
            this,
            0,
            open,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val builder = NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_message)
            .setContentText(getString(R.string.new_message))
            .setPriority(NotificationCompat.PRIORITY_HIGH) // Android 7.x 용(8+ 는 채널 중요도)
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setAutoCancel(true)
            .setContentIntent(pending)
            // 잠금 화면에도 그대로 보여도 된다: 글이 고정 문구뿐이다.
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            // 봉투 만료 때 Android 가 알림을 지운다(API 26+).
            builder.setTimeoutAfter(leftMs)
        }
        try {
            manager.notify(NOTIFICATION_TAG, NOTIFICATION_ID, builder.build())
        } catch (e: SecurityException) {
            // 확인과 알림 사이에 권한이 꺼진 경우: 띄우지 않는다.
        }
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val channel = NotificationChannel(
            CHANNEL_ID,
            getString(R.string.channel_messages),
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            setShowBadge(false)
            lockscreenVisibility = android.app.Notification.VISIBILITY_PUBLIC
        }
        // 이미 있으면 이름만 고쳐진다(여러 번 불러도 됨).
        getSystemService(NotificationManager::class.java)?.createNotificationChannel(channel)
    }
}
