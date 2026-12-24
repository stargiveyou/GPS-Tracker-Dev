package com.huskyworks.proximityguide

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.location.Location
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import com.google.android.gms.location.FusedLocationProviderClient
import com.google.android.gms.location.LocationCallback
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.LocationResult
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/**
 * 투어 구역 안에서만 도는 위치 타입 포그라운드 서비스.
 *
 * 1. 고정 알림을 띄우고 startForeground(type=location).
 * 2. FusedLocation을 고정밀·1초 간격으로 받는다 (docs/plan.md 기술 보완 3번. 판정 상수가 아니라 센서 설정이다).
 * 3. 헤드리스 FlutterEngine을 띄워 Dart 진입점 backgroundMain을 실행하고, MethodChannel로 깨운 원인과 위치를 넘긴다.
 *    Dart가 ready를 부르기 전 메시지는 쌓아 두었다가 보낸다.
 * 4. Dart가 stopLocationService를 부르면(투어 구역 이탈) 위치 갱신·엔진·서비스를 모두 멈춘다.
 * 5. 안전장치: Dart가 READY_TIMEOUT_MS 안에 ready를 보내지 않거나, ready 전에 구역 이탈이 오면 스스로 멈춘다
 *    (판정 없이 위치만 받는 상태로 배터리를 쓰지 않게).
 *
 * 판정과 알림은 Dart가 한다. 여기서는 좌표를 로그에 남기지도 저장하지도 않는다.
 */
class TourLocationService : Service() {
    companion object {
        private const val TAG = "TourLocationService"
        private const val EXTRA_CAUSE = "cause"
        private const val EXTRA_LAT = "zone_lat"
        private const val EXTRA_LNG = "zone_lng"
        private const val EXTRA_RADIUS = "zone_radius"
        private const val CHANNEL_ID = "tour_service"
        private const val NOTIFICATION_ID = 7001

        /** 위치 갱신 간격(ms). 기술 보완 3번 '고정밀 1초 간격'. */
        private const val INTERVAL_MS = 1000L

        /** Dart가 준비되기 전 쌓아 둘 최대 메시지 수 (엔진 시작이 늦어져도 메모리가 끝없이 늘지 않게). */
        private const val MAX_PENDING = 600

        /**
         * 헤드리스 Dart가 ready를 보내야 하는 시간(ms). 판정 상수가 아니라 실행 안전장치라 rules.json에 두지 않는다.
         * 보통 엔진 시작(AOT 로드 + 플러그인 + 저장소 읽기)은 1~3초다. 저사양 기기·콜드 스타트를 넉넉히 보고 30초로 둔다.
         * 이 시간이 지나도 ready가 없으면 Dart가 시작에 실패한 것으로 보고 멈춘다(판정 없이 위치 서비스와 고정 알림만
         * 남아 배터리를 쓰는 것을 막는다). 다음 지오펜스 진입이나 앱 실행 때 다시 시작한다.
         */
        private const val READY_TIMEOUT_MS = 30_000L

        @Volatile
        private var instance: TourLocationService? = null

        val isRunning: Boolean get() = instance != null

        /**
         * 지오펜스 진입 → 서비스 시작 (이미 돌고 있으면 깨운 원인만 Dart에 넘긴다).
         * 시작하지 못하면 원인(StartFailure 원인 또는 예외 클래스 이름)을 돌려준다. 부르는 쪽이 StartFailure.report로 알린다.
         * 크래시하지 않는다.
         */
        fun start(ctx: Context, cause: String, zone: Zone?): String? {
            // 조건이 안 맞으면 시작하지 않는다: startForegroundService 뒤 startForeground를 못 부르면 시스템이 앱을 멈춘다.
            if (!isRunning) StartFailure.preflight(ctx)?.let { return it }
            val i = Intent(ctx, TourLocationService::class.java).putExtra(EXTRA_CAUSE, cause)
            if (zone != null) {
                i.putExtra(EXTRA_LAT, zone.lat).putExtra(EXTRA_LNG, zone.lng).putExtra(EXTRA_RADIUS, zone.radiusM)
            }
            return try {
                ContextCompat.startForegroundService(ctx, i)
                null
            } catch (e: IllegalStateException) {
                // ForegroundServiceStartNotAllowedException(Android 12+, IllegalStateException의 하위). 지오펜스 이벤트는
                // 백그라운드 시작 제한의 예외라 보통 오지 않는다 (제조사 변형, 앱 대기 버킷 등).
                Log.e(TAG, "포그라운드 서비스 시작 실패: ${e.javaClass.simpleName}")
                e.javaClass.simpleName
            } catch (e: SecurityException) {
                Log.e(TAG, "포그라운드 서비스 시작 실패: ${e.javaClass.simpleName}")
                e.javaClass.simpleName
            }
        }

        /**
         * 지오펜스 이탈 → 돌고 있으면 Dart에 알린다. 멈출지는 Dart가 정한다.
         * Dart가 아직 준비되지 않았으면(시작 중이거나 시작 실패) 판단해 줄 쪽이 없으므로 여기서 멈춘다.
         */
        fun notifyExit(zone: Zone) {
            val svc = instance ?: return
            if (!svc.dartReady) {
                Log.i(TAG, "Dart 준비 전 구역 이탈: 위치 서비스 중지")
                svc.stopSelf()
                return
            }
            svc.sendToDart("onWake", mapOf("cause" to Channels.CAUSE_GEOFENCE_EXIT, "zone" to zone.toMap()))
        }

        fun stop(ctx: Context) {
            if (isRunning) ctx.stopService(Intent(ctx, TourLocationService::class.java))
        }
    }

    private lateinit var fused: FusedLocationProviderClient
    private var engine: FlutterEngine? = null
    private var channel: MethodChannel? = null
    private var focusChannel: MethodChannel? = null
    @Volatile
    private var dartReady = false
    private val pending = ArrayDeque<Pair<String, Any?>>()
    private var updating = false
    private val handler = Handler(Looper.getMainLooper())
    private val readyTimeout = Runnable {
        if (!dartReady) {
            Log.w(TAG, "Dart가 ${READY_TIMEOUT_MS / 1000}초 안에 준비되지 않음: 위치 서비스 중지")
            stopSelf()
        }
    }

    private val callback = object : LocationCallback() {
        override fun onLocationResult(result: LocationResult) {
            for (loc in result.locations) sendToDart("onLocation", toMap(loc))
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
        fused = LocationServices.getFusedLocationProviderClient(this)
        createChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // startForegroundService 뒤 몇 초 안에 startForeground를 불러야 한다. 가장 먼저 한다.
        try {
            val type = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION else 0
            ServiceCompat.startForeground(this, NOTIFICATION_ID, buildNotification(), type)
        } catch (e: Exception) {
            // Android 14+: '항상 허용'이 없는데 백그라운드에서 만들면 SecurityException.
            // Android 12+: START_STICKY로 다시 만들어질 때 백그라운드 시작 제한(ForegroundServiceStartNotAllowedException)에
            // 걸릴 수 있다. 어느 쪽이든 위치 없이 돌 이유가 없으니 알림으로 알리고 멈춘다 (stopSelf한 서비스는 다시 만들어지지 않는다).
            // 지오펜스 진입 경로는 start()의 preflight가 먼저 막으므로 여기까지 오는 일은 드물다. startForegroundService로 시작된
            // 경우 여기서 멈추면 시스템이 앱을 멈출 수 있다 (troubleshooting 'did not then call startForeground'). START_STICKY
            // 재시작은 startForegroundService가 아니라 이 위험이 없다.
            Log.e(TAG, "startForeground 실패: ${e.javaClass.simpleName}")
            val cause = intent?.getStringExtra(EXTRA_CAUSE) ?: Channels.CAUSE_SERVICE_RESTART
            StartFailure.report(this, cause, e.javaClass.simpleName)
            stopSelf()
            return START_NOT_STICKY
        }
        if (engine == null && !startEngine()) {
            stopSelf()
            return START_NOT_STICKY
        }
        if (!updating) startLocationUpdates()

        val wake = mutableMapOf<String, Any>()
        if (intent == null) {
            // START_STICKY 재시작: intent가 없다. 네이티브는 켠 코스를 읽을 수 없으므로(SharedPreferencesAsync는 DataStore)
            // 헤드리스 Dart를 다시 띄우고 원인만 알린다. Dart가 켠 코스가 없으면 바로, 있으면 코스 구역 밖이면 멈춘다.
            Log.i(TAG, "시스템이 서비스를 다시 만듦 (START_STICKY)")
            wake["cause"] = Channels.CAUSE_SERVICE_RESTART
        } else {
            wake["cause"] = intent.getStringExtra(EXTRA_CAUSE) ?: Channels.CAUSE_GEOFENCE_ENTER
            if (intent.hasExtra(EXTRA_LAT)) {
                wake["zone"] = Zone(
                    intent.getDoubleExtra(EXTRA_LAT, 0.0),
                    intent.getDoubleExtra(EXTRA_LNG, 0.0),
                    intent.getDoubleExtra(EXTRA_RADIUS, 0.0),
                ).toMap()
            }
        }
        sendToDart("onWake", wake)
        // START_STICKY: 투어 중에 시스템이 메모리 부족 등으로 프로세스를 죽이면 다시 만들어 판정을 이어 갈 여지를 둔다.
        // Android 12+ 제한과의 관계:
        //  - 다시 만들 때 앱은 백그라운드라 startForeground가 백그라운드 시작 제한에 걸릴 수 있다. 그때는 위 catch가
        //    조용히 멈추고, 다음 지오펜스 이벤트(제한 예외)나 앱 실행(AppState.init 재등록)으로 다시 시작한다.
        //  - Android 14+ 위치 타입은 ACCESS_BACKGROUND_LOCATION이 있으면 백그라운드에서도 만들 수 있다(지오펜스 등록 조건과 같다).
        //  - Dart가 stopLocationService로 멈춘 경우(stopSelf)와 사용자가 강제 종료한 경우는 다시 만들어지지 않는다.
        return START_STICKY
    }

    override fun onDestroy() {
        handler.removeCallbacks(readyTimeout)
        if (updating) fused.removeLocationUpdates(callback)
        updating = false
        channel?.setMethodCallHandler(null)
        channel = null
        focusChannel?.setMethodCallHandler(null)
        SpeechAudioFocus.detach(SpeechAudioFocus.Owner.JUDGE, focusChannel)
        focusChannel = null
        engine?.destroy()
        engine = null
        // 엔진이 음성 도중 사라졌거나 Dart가 돌려주지 못했으면 여기서 돌려준다 (멱등). 근접 안내 몫만 돌려준다
        // (화면이 읽는 설명 본문은 그대로, M6 D1).
        SpeechAudioFocus.release(applicationContext, SpeechAudioFocus.Owner.JUDGE)
        dartReady = false
        pending.clear()
        instance = null
        super.onDestroy()
    }

    // ---- 헤드리스 Flutter 엔진 ----------------------------------------------------------------

    /** 헤드리스 엔진을 띄운다. 실패하면 false (부르는 쪽이 서비스를 멈춘다). */
    private fun startEngine(): Boolean {
        var created: FlutterEngine? = null
        try {
            val loader = FlutterInjector.instance().flutterLoader()
            loader.startInitialization(applicationContext)
            loader.ensureInitializationComplete(applicationContext, null)
            // 자동 등록(GeneratedPluginRegistrant)을 끄고 판정에 필요한 플러그인만 붙인다 (Channels.kt HeadlessPlugins).
            val e = FlutterEngine(applicationContext, null, false)
            created = e
            HeadlessPlugins.registerForJudge(e)
            // 음성 안내 오디오 포커스 채널 (판정 엔진 = 근접 안내 주인. 화면 엔진은 MainActivity가 본문 재생 주인으로 붙인다).
            val focus = SpeechAudioFocus.attach(e.dartExecutor.binaryMessenger, applicationContext, SpeechAudioFocus.Owner.JUDGE)
            val ch = MethodChannel(e.dartExecutor.binaryMessenger, Channels.BACKGROUND)
            ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    "ready" -> {
                        result.success(null)
                        handler.removeCallbacks(readyTimeout)
                        dartReady = true
                        flush()
                    }
                    "stopLocationService" -> {
                        result.success(null)
                        // 투어 구역 이탈, 또는 Dart 시작 실패(startBackground). ready 전에도 올 수 있다.
                        Log.i(TAG, "Dart 요청으로 위치 서비스 중지")
                        stopSelf()
                    }
                    else -> result.notImplemented()
                }
            }
            engine = e
            channel = ch
            focusChannel = focus
            e.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint(loader.findAppBundlePath(), Channels.ENTRY_LIBRARY, Channels.ENTRY_BACKGROUND)
            )
        } catch (ex: Exception) {
            Log.e(TAG, "헤드리스 엔진 시작 실패: ${ex.javaClass.simpleName}")
            // engine에 넣기 전에 실패했으면 여기서 정리한다 (넣은 뒤면 onDestroy가 정리한다).
            if (engine == null) created?.destroy()
            return false
        }
        handler.postDelayed(readyTimeout, READY_TIMEOUT_MS)
        return true
    }

    private fun sendToDart(method: String, args: Any?) {
        val ch = channel
        if (ch == null || !dartReady) {
            if (pending.size >= MAX_PENDING) pending.removeFirst()
            pending.addLast(method to args)
            return
        }
        ch.invokeMethod(method, args)
    }

    private fun flush() {
        val ch = channel ?: return
        while (pending.isNotEmpty()) {
            val (m, a) = pending.removeFirst()
            ch.invokeMethod(m, a)
        }
    }

    // ---- 위치 ----------------------------------------------------------------------------------

    @SuppressLint("MissingPermission") // startForeground(type=location)가 성공했으면 위치 권한이 있다.
    private fun startLocationUpdates() {
        val request = LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, INTERVAL_MS)
            .setMinUpdateIntervalMillis(INTERVAL_MS)
            .setWaitForAccurateLocation(false)
            .build()
        try {
            fused.requestLocationUpdates(request, callback, Looper.getMainLooper())
            updating = true
        } catch (e: SecurityException) {
            Log.e(TAG, "위치 권한 없음")
            stopSelf()
        }
    }

    /** Dart locationFromMap 형식. t는 epoch 초. 정확한 위치 여부는 지금 FINE 권한으로 정한다 (Android 12+ 대략적 위치). */
    private fun toMap(loc: Location): Map<String, Any?> = mapOf(
        "t" to loc.time / 1000.0,
        "lat" to loc.latitude,
        "lng" to loc.longitude,
        "accuracy" to if (loc.hasAccuracy()) loc.accuracy.toDouble() else null,
        "speed" to if (loc.hasSpeed()) loc.speed.toDouble() else null,
        "heading" to if (loc.hasBearing()) loc.bearing.toDouble() else null,
        "precise" to Permissions.hasFine(this),
    )

    // ---- 고정 알림 -------------------------------------------------------------------------------

    private fun createChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = getSystemService(NotificationManager::class.java)
        val ch = NotificationChannel(CHANNEL_ID, "투어 구역 안내 중", NotificationManager.IMPORTANCE_LOW)
        ch.description = "투어 구역 안에서 등록 지점을 확인하는 동안 보이는 알림"
        ch.setShowBadge(false)
        nm.createNotificationChannel(ch)
    }

    private fun buildNotification(): Notification {
        val launch = packageManager.getLaunchIntentForPackage(packageName)
        val content = launch?.let {
            PendingIntent.getActivity(this, 0, it, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        }
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_spot)
            .setContentTitle("근접 안내 중")
            .setContentText("투어 구역 안에서 등록 지점을 확인하고 있습니다")
            .setOngoing(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_NAVIGATION)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .setContentIntent(content)
            .build()
    }
}
