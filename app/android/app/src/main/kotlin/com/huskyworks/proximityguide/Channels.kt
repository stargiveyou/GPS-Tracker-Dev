package com.huskyworks.proximityguide

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.location.LocationManager
import android.os.Build
import androidx.core.content.ContextCompat
import androidx.core.location.LocationManagerCompat
import com.dexterous.flutterlocalnotifications.FlutterLocalNotificationsPlugin
import com.eyedeadevelopment.fluttertts.FlutterTtsPlugin
import com.github.dart_lang.jni.JniPlugin
import com.github.dart_lang.jni_flutter.JniFlutterPlugin
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugins.sharedpreferences.SharedPreferencesPlugin

/**
 * Dart와 맞춘 채널 이름·진입점 (lib/background/channels.dart).
 *
 * 네이티브는 OS가 앱을 깨우는 일과 위치를 Dart로 넘기는 일만 한다.
 * 판정, 알림 여부, 투어 구역 계산·이탈 판단은 모두 Dart가 한다.
 * 로그(Log.*)에 좌표를 남기지 않는다.
 */
object Channels {
    const val LOCATION = "com.huskyworks.proximityguide/location"
    const val BACKGROUND = "com.huskyworks.proximityguide/background"

    /** 음성 오디오 포커스 (SpeechAudioFocus). 판정 엔진(근접 안내)과 화면 엔진(설명 본문, M6 D1)에 주인을 달리해 붙인다. */
    const val AUDIO_FOCUS = "com.huskyworks.proximityguide/audio_focus"
    const val ENTRY_LIBRARY = "package:proximity_guide/background/background_main.dart"
    const val ENTRY_BACKGROUND = "backgroundMain"
    const val ENTRY_BOOT = "bootMain"

    /** 디버그 빌드: 네이티브에서 생긴 일(위치 서비스 시작 실패)을 깨우기 기록에 남긴다. */
    const val ENTRY_RECORD = "recordWakeMain"

    // 깨운 원인 (WakeCause.wire)
    const val CAUSE_GEOFENCE_ENTER = "geofence_enter"
    const val CAUSE_GEOFENCE_EXIT = "geofence_exit"
    const val CAUSE_BOOT = "boot"
    const val CAUSE_APP_UPDATED = "app_updated"

    /** START_STICKY로 시스템이 서비스를 다시 만들었다 (intent 없음). 계속할지는 Dart가 정한다. */
    const val CAUSE_SERVICE_RESTART = "service_restart"
}

/**
 * 헤드리스 엔진에 직접 등록하는 플러그인 (app/README.md '헤드리스 엔진 플러그인'과 같게 고친다).
 *
 * 헤드리스 엔진은 FlutterEngine(context, null, false)로 자동 등록(GeneratedPluginRegistrant)을 끈다. 화면용 플러그인
 * (카카오맵 플랫폼 뷰, 카카오 SDK, url_launcher 등)이 Activity 없는 엔진에 붙어 초기화되거나 실패하지 않게 하려는 것이다.
 * 헤드리스 Dart(background_main.dart)가 실제로 쓰는 것만 여기 둔다.
 *
 * - shared_preferences_android: LocalStore(SharedPreferencesAsync). 2.5.x는 Dart가 JNI로 Kotlin API를 찾으므로
 *   jni(JniPlugin: 정적 초기화에서 JNI 클래스 로더를 앱 것으로 맞춘다)와 jni_flutter(엔진별 Context)도 함께 등록한다.
 *   지오펜스로 프로세스가 새로 떠서 화면 엔진이 한 번도 돌지 않은 경우에도 저장소를 읽게 하려는 것이다.
 * - flutter_local_notifications: 지점 알림 (판정 엔진만. 부팅 엔진은 알림을 띄우지 않는다).
 * - flutter_tts: 음성 안내 (판정 엔진만). 앱 Context로 TextToSpeech를 만든다. 오디오 포커스는 플러그인이 아니라
 *   SpeechAudioFocus 채널이 잡고 돌려준다 (Dart는 speak(focus: false)).
 *
 * [주의] 헤드리스 Dart가 쓰는 플러그인을 더하거나, 위 플러그인이 새 네이티브 의존(예: jni)을 갖게 되면 여기와
 * iOS AppDelegate.swift HeadlessPlugins, README 목록을 함께 고친다. 빠지면 헤드리스 쪽에서만 MissingPluginException이
 * 나고 화면에서는 멀쩡해 보인다 (startBackground가 실패를 잡아 위치 서비스를 멈춘다).
 * test/background/headless_plugins_test.dart가 이 목록과 GeneratedPluginRegistrant를 대조한다.
 */
object HeadlessPlugins {
    /** 판정 엔진 (backgroundMain): 저장소 + 알림 + 음성(TTS, M4 C4). */
    fun registerForJudge(engine: FlutterEngine) {
        registerStorage(engine)
        engine.plugins.add(FlutterLocalNotificationsPlugin())
        engine.plugins.add(FlutterTtsPlugin())
    }

    /** 부팅 엔진 (bootMain): 저장소만. */
    fun registerForBoot(engine: FlutterEngine) = registerStorage(engine)

    private fun registerStorage(engine: FlutterEngine) {
        // JniPlugin을 먼저: 클래스가 로드될 때 JNI 클래스 로더를 정한다.
        engine.plugins.add(JniPlugin())
        engine.plugins.add(JniFlutterPlugin())
        engine.plugins.add(SharedPreferencesPlugin())
    }
}

/** OS가 가진 투어 구역(지오펜스)의 중심과 반경. 앱이 저장하지 않고 이벤트에서 받아 메모리에만 둔다. */
data class Zone(val lat: Double, val lng: Double, val radiusM: Double) {
    fun toMap(): Map<String, Any> = mapOf("lat" to lat, "lng" to lng, "radiusM" to radiusM)
}

object Permissions {
    fun granted(ctx: Context, p: String) =
        ContextCompat.checkSelfPermission(ctx, p) == PackageManager.PERMISSION_GRANTED

    fun hasFine(ctx: Context) = granted(ctx, Manifest.permission.ACCESS_FINE_LOCATION)
    fun hasForeground(ctx: Context) = hasFine(ctx) || granted(ctx, Manifest.permission.ACCESS_COARSE_LOCATION)

    /** Android 10 미만은 위치 권한이 곧 백그라운드 권한이다. */
    fun hasBackground(ctx: Context) =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) granted(ctx, Manifest.permission.ACCESS_BACKGROUND_LOCATION)
        else hasForeground(ctx)

    fun locationEnabled(ctx: Context): Boolean {
        val lm = ctx.getSystemService(Context.LOCATION_SERVICE) as LocationManager
        return LocationManagerCompat.isLocationEnabled(lm)
    }

    /** Dart PermissionInfo.fromMap 형식. precise = 정확한 위치(FINE) 허용 (Android 12+는 대략적 위치만 줄 수 있다). */
    fun status(ctx: Context): Map<String, Any> {
        val location = when {
            !hasForeground(ctx) -> "denied"
            hasBackground(ctx) -> "always"
            else -> "whenInUse"
        }
        return mapOf("location" to location, "precise" to hasFine(ctx), "serviceEnabled" to locationEnabled(ctx))
    }
}
