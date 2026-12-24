package com.huskyworks.proximityguide

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log

/**
 * 재부팅(BOOT_COMPLETED)·앱 업데이트(MY_PACKAGE_REPLACED) 뒤 켠 코스의 투어 구역 재등록을 예약한다 (기술 보완 4번).
 * Play 서비스는 재부팅하면 지오펜스를 지운다. 등록은 ZoneReregisterJob이 헤드리스 Dart(bootMain)로 한다.
 *
 * 네이티브가 저장소를 직접 읽지 않는 이유:
 *  - 구역 계산(지점 범위 중앙, 가장 먼 지점 + tour_zone_margin_m)을 Dart 한 곳에만 두기 위해. 네이티브에 두면
 *    rules.json 해석과 bundle JSON 파싱을 Kotlin·Swift에 또 짜야 한다.
 *  - 구역 좌표를 따로 저장하지 않기 위해 (기기 저장 범위, lib/data/local_store.dart allowedKeys).
 *  - SharedPreferencesAsync(Android)는 DataStore에 저장해 네이티브에서 SharedPreferences로 바로 읽을 수 없다.
 * 켠 코스가 없으면 Dart가 아무것도 하지 않고 끝낸다. 앱 데이터를 지운 경우도 같다 (켠 코스가 함께 지워진다).
 *
 * LOCKED_BOOT_COMPLETED는 받지 않는다: Direct Boot 전(첫 잠금 해제 전)에는 기본 저장소(credential encrypted)를 읽을 수 없고,
 * 이 앱의 저장소(SharedPreferencesAsync/DataStore)도 그 안에 있다. 켠 코스를 모르니 할 수 있는 일이 없다.
 * BOOT_COMPLETED는 잠금 해제 뒤에 온다.
 *
 * 여기서는 포그라운드 서비스를 시작하지 않는다 (Android 15 BOOT_COMPLETED 제한, plan.md 697줄 '부팅 직후에는 구역 등록만').
 * 디버그 시험 구역(디버그 화면 버튼)은 좌표를 저장하지 않으므로 재부팅하면 사라진다.
 */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val cause = when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED -> Channels.CAUSE_BOOT
            Intent.ACTION_MY_PACKAGE_REPLACED -> Channels.CAUSE_APP_UPDATED
            else -> return
        }
        Log.i("BootReceiver", "구역 재등록 예약: $cause")
        ZoneReregisterJob.schedule(context.applicationContext, cause, attempt = 0, delayMs = 0)
    }
}
