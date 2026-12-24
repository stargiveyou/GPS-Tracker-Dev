package com.huskyworks.proximityguide

import android.content.Context
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/**
 * 짧게 끝나는 헤드리스 Dart 작업 하나 (부팅·앱 업데이트 재등록 bootMain, 디버그 깨우기 기록 recordWakeMain).
 *
 * 저장소 플러그인만 붙인 엔진(HeadlessPlugins.registerForBoot)을 띄워 [entrypoint]를 실행한다.
 *  - Dart의 ready → [readyPayload]를 돌려준다 (깨운 원인 등. 좌표는 넣지 않는다).
 *  - Dart의 registerZone → ZoneManager.register (재등록. 위치 서비스는 시작하지 않는다).
 *  - Dart의 bootDone{retry} → 끝. retry는 Dart가 정한다 (일시적 실패면 true).
 *  - [timeoutMs] 안에 bootDone이 없으면 끝내고 retry=true로 본다.
 * 판정·구역 계산은 Dart가 한다. 여기서는 좌표를 로그에 남기지 않는다. 메인 스레드에서 부른다.
 */
class HeadlessTask(
    private val context: Context,
    private val entrypoint: String,
    private val readyPayload: Any?,
    private val timeoutMs: Long,
    private val onDone: (retry: Boolean, reason: String) -> Unit,
) {
    companion object {
        private const val TAG = "HeadlessTask"
    }

    private val handler = Handler(Looper.getMainLooper())
    private var engine: FlutterEngine? = null
    private var finished = false
    private val timeout = Runnable { finish(true, "timeout") }

    fun start() {
        val app = context.applicationContext
        try {
            val loader = FlutterInjector.instance().flutterLoader()
            loader.startInitialization(app)
            loader.ensureInitializationComplete(app, null)
            // 자동 등록을 끄고 저장소 플러그인만 붙인다 (HeadlessPlugins).
            val e = FlutterEngine(app, null, false)
            engine = e
            HeadlessPlugins.registerForBoot(e)
            MethodChannel(e.dartExecutor.binaryMessenger, Channels.BACKGROUND).setMethodCallHandler { call, result ->
                when (call.method) {
                    "ready" -> result.success(readyPayload)
                    "registerZone" -> {
                        val lat = call.argument<Double>("lat")
                        val lng = call.argument<Double>("lng")
                        val r = call.argument<Double>("radiusM")
                        if (lat == null || lng == null || r == null) {
                            result.error("args", "lat, lng, radiusM", null)
                        } else {
                            ZoneManager.register(app, lat, lng, r, restart = false) { code, msg ->
                                if (code == null) result.success(null) else result.error(code, msg, null)
                            }
                        }
                    }
                    "bootDone" -> {
                        val retry = call.argument<Boolean>("retry") ?: false
                        result.success(null)
                        handler.post { finish(retry, "done") }
                    }
                    else -> result.notImplemented()
                }
            }
            e.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint(loader.findAppBundlePath(), Channels.ENTRY_LIBRARY, entrypoint)
            )
            handler.postDelayed(timeout, timeoutMs)
        } catch (ex: Exception) {
            Log.e(TAG, "헤드리스 엔진 시작 실패($entrypoint): ${ex.javaClass.simpleName}")
            finish(true, "error")
        }
    }

    /** 시스템이 작업을 멈출 때 (JobService.onStopJob). onDone은 부르지 않는다. */
    fun cancel() {
        if (finished) return
        finished = true
        handler.removeCallbacks(timeout)
        engine?.destroy()
        engine = null
    }

    private fun finish(retry: Boolean, reason: String) {
        if (finished) return
        finished = true
        handler.removeCallbacks(timeout)
        engine?.destroy()
        engine = null
        Log.i(TAG, "$entrypoint 끝: $reason retry=$retry")
        onDone(retry, reason)
    }
}
