package com.huskyworks.proximityguide

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.PersistableBundle
import android.util.Log

/**
 * 재부팅·앱 업데이트 뒤 켠 코스의 투어 구역을 다시 등록하는 작업 (기술 보완 4번). BootReceiver가 예약한다.
 *
 * BroadcastReceiver(goAsync, 약 10초) 대신 JobScheduler 작업으로 돌리는 이유:
 *  - 부팅 직후에는 엔진 시작(AOT 로드)과 Play 서비스 준비가 느려 10초 안에 못 끝날 수 있다. 작업은 더 오래 돌 수 있다.
 *  - 부팅 직후 Play 서비스가 아직 준비되지 않아 등록이 실패하면(GEOFENCE_NOT_AVAILABLE 등) 조금 뒤 다시 시도한다.
 *    재시도 여부는 Dart가 정한다 (bootDone{retry}): 켠 코스 없음·권한 없음은 다시 하지 않는다.
 *    시도 횟수는 작업 extras에만 둔다 (기기 저장 키를 만들지 않는다). 다시 부팅하면 BootReceiver가 처음부터 예약한다.
 *
 * 위치 추적(포그라운드 서비스)은 시작하지 않는다 (plan.md 697줄. Android 15 BOOT_COMPLETED 포그라운드 서비스 제한과도 무관).
 * 이미 구역 안이면 INITIAL_TRIGGER_ENTER로 지오펜스 진입 이벤트가 와서, 그 이벤트(백그라운드 시작 제한 예외)에서 시작한다.
 * 구역 계산은 Dart(tourZoneForCourse) 한 곳에서 한다. 저장된 bundle과 켠 코스 id로 다시 계산하고 구역 좌표는 저장하지 않는다.
 */
class ZoneReregisterJob : JobService() {
    companion object {
        private const val TAG = "ZoneReregisterJob"
        private const val JOB_ID = 7101
        private const val EXTRA_CAUSE = "cause"
        private const val EXTRA_ATTEMPT = "attempt"

        /** Dart 작업 한 번에 주는 시간(ms). 실행 안전장치이고 판정 상수가 아니다. */
        private const val TASK_TIMEOUT_MS = 60_000L

        /** 다시 시도 간격(ms): 첫 재시도 30초, 그 뒤 두 배씩. 실행 정책이고 판정 상수가 아니다. */
        private const val RETRY_BASE_MS = 30_000L

        /** 처음 시도를 포함한 최대 시도 횟수. 그 뒤에는 앱을 켤 때(AppState.init) 다시 등록한다. */
        const val MAX_ATTEMPTS = 5

        /** [attempt]번째(0부터) 시도가 실패했을 때 다음 시도까지 기다릴 시간. 더 시도하지 않으면 null. */
        fun retryDelayMs(attempt: Int): Long? =
            if (attempt + 1 >= MAX_ATTEMPTS) null else RETRY_BASE_MS shl attempt

        /** 예약한다. 같은 JOB_ID라 부팅과 앱 업데이트가 겹쳐도 하나만 돈다(나중 것이 바꾼다). */
        fun schedule(ctx: Context, cause: String, attempt: Int, delayMs: Long) {
            val extras = PersistableBundle().apply {
                putString(EXTRA_CAUSE, cause)
                putInt(EXTRA_ATTEMPT, attempt)
            }
            // 조건이 하나는 있어야 해서 최소 지연(1초 이상)과 마감 시간을 둔다. 네트워크는 필요 없다.
            val latency = maxOf(delayMs, 1_000L)
            val job = JobInfo.Builder(JOB_ID, ComponentName(ctx, ZoneReregisterJob::class.java))
                .setMinimumLatency(latency)
                .setOverrideDeadline(latency + 60_000L)
                .setExtras(extras)
                .build()
            try {
                val scheduler = ctx.getSystemService(JobScheduler::class.java)
                val r = scheduler.schedule(job)
                Log.i(TAG, "재등록 예약: $cause 시도 ${attempt + 1} (${if (r == JobScheduler.RESULT_SUCCESS) "ok" else "fail"})")
            } catch (e: Exception) {
                Log.e(TAG, "재등록 예약 실패: ${e.javaClass.simpleName}")
            }
        }
    }

    private var task: HeadlessTask? = null

    override fun onStartJob(params: JobParameters): Boolean {
        val cause = params.extras.getString(EXTRA_CAUSE) ?: Channels.CAUSE_BOOT
        val attempt = params.extras.getInt(EXTRA_ATTEMPT, 0)
        // 위치 서비스가 이미 돌고 있으면 구역이 살아 있다 (그 서비스가 지오펜스 진입으로 시작됐다).
        if (TourLocationService.isRunning) return false
        val t = HeadlessTask(this, Channels.ENTRY_BOOT, cause, TASK_TIMEOUT_MS) { retry, reason ->
            task = null
            // 지금 작업을 먼저 끝낸 뒤 다음 시도를 예약한다. 같은 JOB_ID라 먼저 예약하면 돌고 있는 이 작업이 취소되며
            // onStopJob이 끼어든다.
            jobFinished(params, false)
            if (retry) retryLater(cause, attempt, reason)
        }
        task = t
        t.start()
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        // 시스템이 멈췄다 (기한 초과, 기기 상태 등). 시스템 backoff로 같은 extras를 다시 돌리면(true) 시도 횟수가 오르지 않아
        // 상한이 없다. 그래서 false를 돌려주고 직접 시도 횟수를 올려 예약한다 (상한 MAX_ATTEMPTS).
        task?.cancel()
        task = null
        val cause = params.extras.getString(EXTRA_CAUSE) ?: Channels.CAUSE_BOOT
        retryLater(cause, params.extras.getInt(EXTRA_ATTEMPT, 0), "stopped")
        return false
    }

    /** [attempt]번째 시도가 실패했다. 상한 안이면 시도 횟수를 올려 다시 예약한다. */
    private fun retryLater(cause: String, attempt: Int, reason: String) {
        val delay = retryDelayMs(attempt)
        if (delay != null) {
            schedule(applicationContext, cause, attempt + 1, delay)
        } else {
            Log.w(TAG, "재등록 그만: $reason (앱을 켜면 다시 등록한다)")
        }
    }
}
