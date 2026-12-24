package com.huskyworks.proximityguide

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import com.google.android.gms.location.Geofence
import com.google.android.gms.location.GeofenceStatusCodes
import com.google.android.gms.location.GeofencingEvent

/**
 * 투어 구역 지오펜스 진입·이탈 이벤트.
 *
 * 진입: 위치 타입 포그라운드 서비스를 시작한다. 이 앱이 백그라운드여도 된다:
 *  - Android 12+ 백그라운드 포그라운드 서비스 시작 제한의 예외 목록에 "Your app receives an event that's related to
 *    geofencing or activity recognition transition"이 있다.
 *    (developer.android.com/develop/background-work/services/fgs/restrictions-bg-start#background-start-restriction-exemptions)
 *  - Android 14+ 위치 타입 서비스는 while-in-use 제한을 받는데, ACCESS_BACKGROUND_LOCATION이 있으면 백그라운드에서도
 *    만들 수 있다 ("you cannot create a location foreground service while your app is in the background, unless you've
 *    been granted the ACCESS_BACKGROUND_LOCATION runtime permission", .../fgs/service-types#location).
 *    Android 10+ 지오펜스 등록 자체가 ACCESS_BACKGROUND_LOCATION을 요구하므로, 이벤트가 왔다면 이 조건도 맞는다
 *    (단, 그 사이 사용자가 '항상 허용'을 거뒀으면 StartFailure.preflight가 시작 전에 막고 알림으로 알린다).
 *
 * 이탈: 서비스가 돌고 있으면 Dart에 알린다. 멈출지는 Dart가 정한다(마지막 정확한 위치가 구역 안이면 무시).
 *
 * 구역 중심·반경은 이벤트의 Geofence에서 읽는다 (play-services-location 21+). 앱은 구역 좌표를 저장하지 않는다.
 */
class GeofenceReceiver : BroadcastReceiver() {
    companion object {
        const val ACTION = "com.huskyworks.proximityguide.GEOFENCE_EVENT"
        private const val TAG = "GeofenceReceiver"
    }

    override fun onReceive(context: Context, intent: Intent) {
        val event = GeofencingEvent.fromIntent(intent) ?: return
        if (event.hasError()) {
            Log.w(TAG, "지오펜스 오류: ${GeofenceStatusCodes.getStatusCodeString(event.errorCode)}")
            return
        }
        val g = event.triggeringGeofences?.firstOrNull { it.requestId == ZoneManager.REQUEST_ID } ?: return
        val zone = Zone(g.latitude, g.longitude, g.radius.toDouble())
        when (event.geofenceTransition) {
            Geofence.GEOFENCE_TRANSITION_ENTER -> {
                Log.i(TAG, "구역 진입")
                val failed = TourLocationService.start(context, Channels.CAUSE_GEOFENCE_ENTER, zone)
                if (failed != null) {
                    // 크래시하지 않고 알림으로 알린 뒤 판정 없이 끝낸다. 디버그 기록이 끝날 때까지 수신을 붙잡는다.
                    val pending = goAsync()
                    StartFailure.report(context, Channels.CAUSE_GEOFENCE_ENTER, failed) { pending.finish() }
                }
            }
            Geofence.GEOFENCE_TRANSITION_EXIT -> {
                Log.i(TAG, "구역 이탈")
                TourLocationService.notifyExit(zone)
            }
        }
    }
}
