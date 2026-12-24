package com.huskyworks.proximityguide

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.pm.ApplicationInfo
import android.os.Build
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat

/**
 * 위치 포그라운드 서비스를 시작하지 못할 때 (기술 보완 5번).
 *
 * 시작 조건 (developer.android.com/develop/background-work/services/fgs/service-types#location):
 *  - 매니페스트: foregroundServiceType="location", FOREGROUND_SERVICE_LOCATION (Android 14+).
 *  - "The user must have enabled location services and the app must be granted at least one of" COARSE/FINE.
 *  - "you cannot create a location foreground service while your app is in the background, unless you've been granted
 *    the ACCESS_BACKGROUND_LOCATION runtime permission". 지키지 않으면 SecurityException.
 *  - Android 12+ 백그라운드 시작 제한은 지오펜스 이벤트가 예외다 ("Your app receives an event that's related to geofencing
 *    or activity recognition transition", .../fgs/restrictions-bg-start). 예외가 아니면 ForegroundServiceStartNotAllowedException.
 *
 * startForegroundService()가 성공한 뒤 서비스가 startForeground()를 부르지 못하면 시스템이 앱을 멈춘다
 * ("Context.startForegroundService() did not then call Service.startForeground()", .../fgs/troubleshooting).
 * 그래서 시작하기 전에 [preflight]로 조건을 먼저 본다. 조건이 안 맞으면 서비스를 시작하지 않는다.
 *
 * 실패하면: 크래시하지 않고, 사용자에게 알림으로 알리고([report]), 판정 없이 끝낸다. 디버그 빌드는 깨우기 기록에
 * 원인을 남긴다 (헤드리스 Dart recordWakeMain. 좌표 없음). 앱을 열면 AppState.init이 구역을 다시 등록하고,
 * 구역 안이면 INITIAL_TRIGGER_ENTER로 다시 시작한다.
 */
object StartFailure {
    private const val TAG = "StartFailure"
    private const val CHANNEL_ID = "tour_status"
    private const val NOTIFICATION_ID = 7002

    /** 디버그 기록 작업에 주는 시간(ms). 실행 안전장치. */
    private const val RECORD_TIMEOUT_MS = 20_000L

    const val NO_LOCATION_PERMISSION = "no_location_permission"
    const val NO_BACKGROUND_LOCATION = "no_background_location"
    const val LOCATION_OFF = "location_off"

    /** 위치 포그라운드 서비스를 백그라운드에서 시작할 수 있는지. 안 되면 원인, 되면 null. */
    fun preflight(ctx: Context): String? = preflightReason(
        hasForeground = Permissions.hasForeground(ctx),
        hasBackground = Permissions.hasBackground(ctx),
        locationEnabled = Permissions.locationEnabled(ctx),
    )

    /** [preflight]의 판단 (안드로이드 객체 없이). */
    fun preflightReason(hasForeground: Boolean, hasBackground: Boolean, locationEnabled: Boolean): String? = when {
        !hasForeground -> NO_LOCATION_PERMISSION
        !hasBackground -> NO_BACKGROUND_LOCATION
        !locationEnabled -> LOCATION_OFF
        else -> null
    }

    /** 사용자에게 보일 문구 (제목, 본문). 좌표·예외 메시지는 넣지 않는다. */
    fun message(reason: String): Pair<String, String> = when (reason) {
        NO_LOCATION_PERMISSION, NO_BACKGROUND_LOCATION, "SecurityException" ->
            "근접 안내를 시작하지 못했습니다" to "위치 권한이 '항상 허용'이 아니어서 투어 구역 안내를 할 수 없습니다. 앱을 열어 권한을 확인해 주세요."
        LOCATION_OFF ->
            "근접 안내를 시작하지 못했습니다" to "기기 위치가 꺼져 있습니다. 위치를 켠 뒤 앱을 한 번 열어 주세요."
        else ->
            "근접 안내를 시작하지 못했습니다" to "시스템이 백그라운드 시작을 막았습니다. 앱을 한 번 열면 다시 시작합니다."
    }

    /**
     * 실패를 알린다. [cause]는 깨운 원인(Channels.CAUSE_*), [reason]은 preflight 원인이나 예외 클래스 이름.
     * [onDone]은 디버그 기록까지 끝난 뒤 부른다 (BroadcastReceiver.goAsync를 끝낼 때).
     */
    fun report(ctx: Context, cause: String, reason: String, onDone: () -> Unit = {}) {
        val app = ctx.applicationContext
        Log.w(TAG, "위치 서비스 시작 안 함: $cause $reason")
        notifyUser(app, reason)
        if ((app.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) == 0) return onDone()
        try {
            HeadlessTask(app, Channels.ENTRY_RECORD, mapOf("cause" to cause, "note" to "fgs_start_failed:$reason"),
                RECORD_TIMEOUT_MS) { _, _ -> onDone() }.start()
        } catch (e: Exception) {
            Log.e(TAG, "디버그 기록 실패: ${e.javaClass.simpleName}")
            onDone()
        }
    }

    private fun notifyUser(ctx: Context, reason: String) {
        try {
            val nm = NotificationManagerCompat.from(ctx)
            if (!nm.areNotificationsEnabled()) return
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val ch = NotificationChannel(CHANNEL_ID, "안내 상태", NotificationManager.IMPORTANCE_DEFAULT)
                ch.description = "근접 안내를 시작하지 못했을 때 알리는 알림"
                ctx.getSystemService(NotificationManager::class.java).createNotificationChannel(ch)
            }
            val launch = ctx.packageManager.getLaunchIntentForPackage(ctx.packageName)
            val content = launch?.let {
                PendingIntent.getActivity(ctx, 1, it, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            }
            val (title, body) = message(reason)
            val n = NotificationCompat.Builder(ctx, CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_stat_spot)
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(NotificationCompat.BigTextStyle().bigText(body))
                .setPriority(NotificationCompat.PRIORITY_DEFAULT)
                .setCategory(NotificationCompat.CATEGORY_STATUS)
                .setAutoCancel(true)
                .setContentIntent(content)
                .build()
            nm.notify(NOTIFICATION_ID, n)
        } catch (e: Exception) {
            // 알림 권한 없음(SecurityException) 등. 알리지 못해도 크래시하지 않는다.
            Log.e(TAG, "실패 알림을 띄우지 못함: ${e.javaClass.simpleName}")
        }
    }
}
