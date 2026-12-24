package com.huskyworks.proximityguide

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.os.Build
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * 음성의 일시 오디오 포커스 (M4 C4 후속, 리더 승인 2026-12-14. M6 D1에서 주인 둘로 나눔).
 *
 * flutter_tts의 speak(focus: true)는 onError(id, code) 뒤 포커스를 돌려주지 않고, 요청에 오디오 속성도 없다. 그래서
 * Dart(speech.dart SpeechQueue, ui/body_reader.dart BodyReader)는 speak(focus: false)로 읽고, 포커스는 이 채널로 잡고 돌려준다.
 *   - request: AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK + USAGE_ASSISTANCE_NAVIGATION_GUIDANCE/CONTENT_TYPE_SPEECH.
 *     true = 받음, false = 거절(AUDIOFOCUS_REQUEST_FAILED, 예: 통화 중). 거절되면 Dart가 그 문장(재생)을 버린다.
 *   - abandon: 돌려준다. 여러 번 불러도 된다 (잡은 것이 없으면 아무것도 하지 않는다).
 *   - onFocusLost (네이티브 → Dart): 읽는 중 포커스를 잃었다 (AUDIOFOCUS_LOSS, LOSS_TRANSIENT: 전화 등). 여기서 먼저
 *     돌려주고(통화가 끝나도 다시 받지 않게) 알린다. Dart는 지금 문장을 멈추고 남은 줄을 버린다 (리더 결정 2026-12-14).
 *     LOSS_TRANSIENT_CAN_DUCK(다른 앱이 잠깐 소리를 냄)는 알리지 않고 계속 읽는다.
 *
 * 주인 (M6 D1): 같은 프로세스의 두 엔진이 같은 이름의 채널을 쓴다. 붙인 엔진으로 주인을 가른다.
 *   - JUDGE: 판정 엔진(TourLocationService)의 근접 안내 음성. 부팅 엔진(HeadlessTask)에는 붙이지 않는다 (음성이 없다).
 *   - BODY: 화면 엔진(MainActivity)의 설명 본문 재생.
 *   주인마다 리스너와 요청을 따로 둔다 (Android 포커스 스택은 리스너 단위라 둘이 서로 빼앗을 수 있다). 그래서 둘 사이는
 *   시스템에 맡기지 않고 여기서 정한다. 근접 안내가 이긴다:
 *     - JUDGE가 잡을 때 BODY가 잡고 있으면 BODY를 먼저 돌려받고 화면에 onFocusLost("preempted")를 보낸 뒤 JUDGE를 요청한다.
 *       (그냥 요청하면 BODY 리스너에는 LOSS_TRANSIENT_CAN_DUCK이 와 본문이 계속 읽힌다.)
 *     - JUDGE가 잡고 있는 동안 BODY의 요청은 거절한다 (근접 안내 문장 사이에 본문이 끼지 않게).
 * 엔진이 먼저 사라진 경우를 위해 TourLocationService.onDestroy와 MainActivity.cleanUpFlutterEngine이 자기 주인의
 * [release]를 한 번 더 부른다. 무엇을 읽을지, 언제 읽을지는 Dart가 정한다. 여기서는 포커스만 다룬다.
 * 채널 콜백과 포커스 변화는 모두 메인 스레드로 온다.
 */
object SpeechAudioFocus {
    private const val TAG = "SpeechAudioFocus"

    enum class Owner { JUDGE, BODY }

    /** 주인 하나의 포커스 상태. 리스너는 주인마다 따로 (포커스 스택의 항목이 리스너 단위). */
    private class Slot(val owner: Owner) {
        var held = false
        var request: AudioFocusRequest? = null
        var channel: MethodChannel? = null

        val listener = AudioManager.OnAudioFocusChangeListener { change ->
            when (change) {
                AudioManager.AUDIOFOCUS_LOSS, AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> SpeechAudioFocus.onLost(this, change)
                else -> Unit // LOSS_TRANSIENT_CAN_DUCK: 계속 읽는다. GAIN: 할 일 없음.
            }
        }
    }

    private val judge = Slot(Owner.JUDGE)
    private val body = Slot(Owner.BODY)
    private var appContext: Context? = null

    private fun slot(owner: Owner) = if (owner == Owner.JUDGE) judge else body

    private fun onLost(s: Slot, change: Int) {
        val ctx = appContext ?: return
        if (!release(ctx, s.owner)) return // 잡고 있지 않았다 (이미 돌려줌)
        Log.i(TAG, "오디오 포커스 잃음 (${s.owner}): $change")
        s.channel?.invokeMethod("onFocusLost", if (change == AudioManager.AUDIOFOCUS_LOSS) "loss" else "loss_transient")
    }

    /** [owner] 엔진의 메신저에 채널을 붙인다. 돌려준 채널은 엔진을 정리할 때 [detach]에 넘긴다. */
    fun attach(messenger: BinaryMessenger, context: Context, owner: Owner): MethodChannel {
        val app = context.applicationContext
        appContext = app
        val ch = MethodChannel(messenger, Channels.AUDIO_FOCUS)
        slot(owner).channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "request" -> result.success(request(app, owner))
                "abandon" -> {
                    release(app, owner)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        return ch
    }

    /**
     * 엔진을 정리할 때. 사라진 엔진에 onFocusLost를 보내지 않게 한다. [ch]가 지금 붙어 있는 채널일 때만 뗀다
     * (화면 엔진이 다시 만들어지며 새 채널이 먼저 붙은 경우 그것을 떼지 않게).
     */
    fun detach(owner: Owner, ch: MethodChannel?) {
        ch?.setMethodCallHandler(null)
        val s = slot(owner)
        if (ch == null || s.channel === ch) s.channel = null
    }

    @Synchronized
    fun request(context: Context, owner: Owner): Boolean {
        val am = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return false
        val s = slot(owner)
        if (owner == Owner.BODY && judge.held) {
            Log.i(TAG, "근접 안내 음성 중이라 본문 재생 포커스 거절")
            return false
        }
        if (owner == Owner.JUDGE && body.held) {
            // 근접 안내가 이긴다: 본문을 먼저 돌려받고 화면에 알린다 (화면은 재생을 멈추고 이어 읽지 않는다).
            release(context, Owner.BODY)
            Log.i(TAG, "근접 안내가 본문 재생을 끊음")
            body.channel?.invokeMethod("onFocusLost", "preempted")
        }
        val granted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val r = s.request ?: AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build()
                )
                .setOnAudioFocusChangeListener(s.listener)
                .build()
                .also { s.request = it }
            am.requestAudioFocus(r)
        } else {
            @Suppress("DEPRECATION")
            am.requestAudioFocus(s.listener, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
        } == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
        if (granted) s.held = true
        else Log.i(TAG, "오디오 포커스 거절 ($owner)")
        return granted
    }

    /** [owner]가 잡은 포커스를 돌려준다. 멱등: 잡은 것이 없으면 아무것도 하지 않는다. 돌려줬으면 true. */
    @Synchronized
    fun release(context: Context, owner: Owner): Boolean {
        val s = slot(owner)
        if (!s.held) return false
        s.held = false
        val am = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager ?: return true
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            s.request?.let { am.abandonAudioFocusRequest(it) }
        } else {
            @Suppress("DEPRECATION")
            am.abandonAudioFocus(s.listener)
        }
        return true
    }
}
