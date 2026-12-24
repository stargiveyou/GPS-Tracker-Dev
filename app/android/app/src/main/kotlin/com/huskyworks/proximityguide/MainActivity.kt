package com.huskyworks.proximityguide

import android.Manifest
import android.annotation.SuppressLint
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.net.Uri
import android.os.Build
import android.provider.Settings
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import com.google.android.gms.tasks.CancellationTokenSource
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * 화면 엔진. 화면 채널(Channels.LOCATION)로 권한 요청과 구역 등록·해제를 받는다.
 * 설명 본문 재생(M6 D1)의 오디오 포커스 채널(Channels.AUDIO_FOCUS, 주인 BODY)도 붙인다.
 * 권한을 어떤 순서로 물을지는 Dart 권한 화면이 정한다. 여기서는 요청하고 결과를 돌려줄 뿐이다.
 */
class MainActivity : FlutterActivity() {
    companion object {
        private const val RC_FOREGROUND = 7101
        private const val RC_BACKGROUND = 7102
    }

    private var pendingPermission: MethodChannel.Result? = null

    /** 설명 본문 재생의 오디오 포커스 채널 (M6 D1, SpeechAudioFocus 주인 BODY). */
    private var bodyFocusChannel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, Channels.LOCATION)
            .setMethodCallHandler(::onMethodCall)
        bodyFocusChannel = SpeechAudioFocus.attach(
            flutterEngine.dartExecutor.binaryMessenger, applicationContext, SpeechAudioFocus.Owner.BODY,
        )
    }

    /** 화면 엔진을 정리할 때: 본문 재생 채널을 떼고, 재생 도중 사라졌으면 본문 몫의 포커스를 돌려준다 (멱등). */
    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        SpeechAudioFocus.detach(SpeechAudioFocus.Owner.BODY, bodyFocusChannel)
        bodyFocusChannel = null
        SpeechAudioFocus.release(applicationContext, SpeechAudioFocus.Owner.BODY)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getPermissionStatus" -> result.success(Permissions.status(this))
            // Android 12+: 대략적 위치만 준 상태에서 FINE을 다시 요청하면 '정확한 위치로 변경' 창이 뜬다.
            "requestWhenInUse", "requestPrecise" -> requestPermissions(
                arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION),
                RC_FOREGROUND, result,
            )
            "requestAlways" -> when {
                Build.VERSION.SDK_INT < Build.VERSION_CODES.Q -> result.success(Permissions.status(this))
                !Permissions.hasForeground(this) -> result.error("order", "앱 사용 중 위치를 먼저 허용해야 합니다", null)
                // Android 10: 대화상자. Android 11+: 시스템이 앱 위치 권한 설정 화면을 연다('항상 허용'을 직접 고른다).
                else -> requestPermissions(arrayOf(Manifest.permission.ACCESS_BACKGROUND_LOCATION), RC_BACKGROUND, result)
            }
            "openAppSettings" -> {
                startActivity(
                    Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null))
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                )
                result.success(null)
            }
            "openBatteryOptimizationSettings" -> {
                // 앱이 직접 예외를 요청하지 않고 목록 화면을 연다 (REQUEST_IGNORE_BATTERY_OPTIMIZATIONS 권한을 쓰지 않음).
                val ok = try {
                    startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)); true
                } catch (e: Exception) {
                    false
                }
                result.success(ok)
            }
            "registerZone" -> {
                val lat = call.argument<Double>("lat")
                val lng = call.argument<Double>("lng")
                val r = call.argument<Double>("radiusM")
                val restart = call.argument<Boolean>("restart") ?: false
                if (lat == null || lng == null || r == null) return result.error("args", "lat, lng, radiusM", null)
                ZoneManager.register(applicationContext, lat, lng, r, restart) { code, msg ->
                    if (code == null) result.success(null) else result.error(code, msg, null)
                }
            }
            "unregisterZone" -> ZoneManager.unregister(applicationContext) { code, msg ->
                if (code == null) result.success(null) else result.error(code, msg, null)
            }
            "getCurrentPosition" -> getCurrentPosition(result)
            else -> result.notImplemented()
        }
    }

    private fun requestPermissions(perms: Array<String>, code: Int, result: MethodChannel.Result) {
        if (pendingPermission != null) return result.error("busy", "권한 요청 중입니다", null)
        pendingPermission = result
        requestPermissions(perms, code)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == RC_FOREGROUND || requestCode == RC_BACKGROUND) {
            pendingPermission?.success(Permissions.status(this))
            pendingPermission = null
        }
    }

    /** 디버그 빌드 전용: 시험 구역 등록용 지금 위치 한 번. 릴리스(debuggable 아님)에서는 동작하지 않는다. */
    @SuppressLint("MissingPermission")
    private fun getCurrentPosition(result: MethodChannel.Result) {
        val debuggable = (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0
        if (!debuggable) return result.notImplemented()
        if (!Permissions.hasForeground(this)) return result.error("permission", "location", null)
        LocationServices.getFusedLocationProviderClient(this)
            .getCurrentLocation(Priority.PRIORITY_HIGH_ACCURACY, CancellationTokenSource().token)
            .addOnSuccessListener { loc ->
                if (loc == null) result.success(null)
                else result.success(mapOf("lat" to loc.latitude, "lng" to loc.longitude, "accuracy" to loc.accuracy.toDouble()))
            }
            .addOnFailureListener { e -> result.error("error", e.message, null) }
    }
}
