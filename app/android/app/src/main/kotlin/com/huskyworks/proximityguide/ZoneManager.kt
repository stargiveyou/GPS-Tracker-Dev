package com.huskyworks.proximityguide

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import android.util.Log
import com.google.android.gms.common.api.ApiException
import com.google.android.gms.location.Geofence
import com.google.android.gms.location.GeofenceStatusCodes
import com.google.android.gms.location.GeofencingRequest
import com.google.android.gms.location.LocationServices

/**
 * 투어 구역 지오펜스 하나를 등록·해제한다. 중심과 반경은 Dart가 rules.json 규칙으로 계산해 넘긴다.
 *
 * - 요청 id는 하나(REQUEST_ID)라 새로 등록하면 이전 구역을 바꾼다. 한 번에 한 코스만 켠다.
 * - INITIAL_TRIGGER_ENTER: 이미 구역 안에서 등록하면 바로 진입 이벤트가 온다 (디버그 시험 구역, 코스를 켠 곳이 구역 안).
 * - Play 서비스는 재부팅·앱 데이터 삭제·위치 끔 등으로 지오펜스를 지운다. 재부팅은 BootReceiver가, 그 밖에는 앱을
 *   켤 때(AppState.init) 다시 등록한다.
 */
object ZoneManager {
    const val REQUEST_ID = "tour_zone"
    private const val TAG = "ZoneManager"

    private fun pendingIntent(ctx: Context): PendingIntent {
        val intent = Intent(ctx, GeofenceReceiver::class.java).setAction(GeofenceReceiver.ACTION)
        // Android 12+: Play 서비스가 이벤트 내용을 채워 넣으므로 MUTABLE이어야 한다.
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0)
        return PendingIntent.getBroadcast(ctx, 0, intent, flags)
    }

    /**
     * 구역 등록. restart면 돌고 있는 위치 서비스를 멈춘다(코스를 바꿨을 때. 새 구역 안이면 INITIAL_TRIGGER_ENTER로 다시 시작).
     * onDone(null) 성공, onDone(code, message) 실패. code: permission, unavailable, error.
     */
    @SuppressLint("MissingPermission") // 바로 위에서 권한을 확인한다.
    fun register(
        ctx: Context, lat: Double, lng: Double, radiusM: Double, restart: Boolean,
        onDone: (code: String?, message: String?) -> Unit,
    ) {
        if (!Permissions.hasForeground(ctx)) return onDone("permission", "location")
        // Android 10+는 지오펜스에 백그라운드 위치 권한이 필요하다.
        if (!Permissions.hasBackground(ctx)) return onDone("permission", "background_location")
        if (restart) TourLocationService.stop(ctx)

        val client = LocationServices.getGeofencingClient(ctx)
        val geofence = Geofence.Builder()
            .setRequestId(REQUEST_ID)
            .setCircularRegion(lat, lng, radiusM.toFloat())
            .setExpirationDuration(Geofence.NEVER_EXPIRE)
            .setTransitionTypes(Geofence.GEOFENCE_TRANSITION_ENTER or Geofence.GEOFENCE_TRANSITION_EXIT)
            .build()
        val request = GeofencingRequest.Builder()
            .setInitialTrigger(GeofencingRequest.INITIAL_TRIGGER_ENTER)
            .addGeofence(geofence)
            .build()
        client.removeGeofences(listOf(REQUEST_ID))
            .continueWithTask { client.addGeofences(request, pendingIntent(ctx)) }
            .addOnSuccessListener {
                Log.i(TAG, "구역 등록 (반경 ${radiusM.toInt()}m)")
                onDone(null, null)
            }
            .addOnFailureListener { e ->
                val (code, msg) = describe(e)
                Log.w(TAG, "구역 등록 실패: $msg")
                onDone(code, msg)
            }
    }

    fun unregister(ctx: Context, onDone: (code: String?, message: String?) -> Unit) {
        TourLocationService.stop(ctx)
        LocationServices.getGeofencingClient(ctx).removeGeofences(listOf(REQUEST_ID))
            .addOnSuccessListener { onDone(null, null) }
            .addOnFailureListener { e -> val (c, m) = describe(e); onDone(c, m) }
    }

    private fun describe(e: Exception): Pair<String, String> {
        if (e is ApiException) {
            val name = GeofenceStatusCodes.getStatusCodeString(e.statusCode)
            return when (e.statusCode) {
                GeofenceStatusCodes.GEOFENCE_INSUFFICIENT_LOCATION_PERMISSION -> "permission" to name
                GeofenceStatusCodes.GEOFENCE_NOT_AVAILABLE -> "unavailable" to name // 위치 끔, Google 위치 정확도 끔 등
                else -> "error" to name
            }
        }
        return "error" to (e.message ?: e.javaClass.simpleName)
    }
}
