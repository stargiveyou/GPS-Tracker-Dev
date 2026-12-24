// 음성 안내(TTS, M4 C4, docs/plan.md 기술 보완 9번, 리더 결정 2026-12-13).
//
// 무엇을 읽을지·읽을지 말지는 헤드리스 판정(BackgroundRunner)이 정한다 (display_rules.dart shouldSpeakSpot).
// 여기서는 받은 문구를 차례로 읽기만 한다:
//   - 앞 문구를 끊지 않는다. 읽는 동안 온 문구는 뒤에 줄을 선다. 줄의 상한은 켠 코스 지점 수 (B1 토스트 줄과 같은 기준).
//     상한을 넘으면 새 문구를 버린다 (이미 줄을 선 문구와 읽는 문구는 그대로).
//   - 판정을 막지 않는다: speak는 줄에 넣고 바로 돌아온다.
//   - 엔진 초기화가 실패하거나 한국어 음성이 없으면 음성 없이 간다 (알림은 그대로). 상태는 [status]로 디버그 화면에 보인다.
//
// 소리 줄이기(덕킹):
//   - Android: 일시 오디오 포커스 AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK(카카오내비 소리가 줄어든다)를 우리 채널
//     (SpeechAudioFocus.kt, [ChannelSpeechFocus])로 잡고 돌려준다. 요청에도 TTS 출력에도 오디오 속성
//     USAGE_ASSISTANCE_NAVIGATION_GUIDANCE를 쓴다 (setAudioAttributesForNavigation). flutter_tts의 speak(focus: true)는
//     쓰지 않는다: onError 뒤 포커스를 돌려주지 않고 요청에 속성이 없다 (리더 승인 2026-12-14).
//     잡는 단위는 줄 한 묶음이다: 줄이 빌 때 한 번 돌려준다. 문장마다 놓았다 잡으면 문장 사이에 내비 소리가 커졌다
//     작아졌다 한다. 거절되면(통화 중 등) 그 문장은 읽지 않고 버린다. 오류·시간 초과·멈춤에서도 반드시 돌려준다.
//   - iOS: 공유 오디오 세션을 playback + voicePrompt 모드 + duckOthers로 쓰고, 끝나면 notifyOthersOnDeactivation으로
//     세션을 내려 다른 앱 소리를 되돌린다 (flutter_tts setIosAudioCategory, autoStopSharedSession).
//
// 화면의 설명 본문 재생과 함께 (M6 D1, lib/ui/body_reader.dart):
//   - 같은 프로세스의 두 엔진(헤드리스 = 근접 안내, 화면 = 본문)이 소리를 낸다. 누가 소리를 내도 되는지는 네이티브 한
//     곳(Android SpeechAudioFocus.kt, iOS AppDelegate.swift SpeechAudioSession)이 '주인'별로 정한다. 두 엔진 모두
//     같은 이름의 채널(audio_focus)을 쓰고, 네이티브가 어느 엔진에서 왔는지로 주인을 가른다.
//   - 근접 안내가 이긴다: 헤드리스가 잡으면 본문 쪽을 먼저 돌려받고 화면에 onFocusLost를 보낸다(화면은 재생을 멈추고
//     이어 읽지 않는다). 헤드리스가 잡고 있는 동안 화면의 요청은 거절된다.
//   - 그래서 iOS도 헤드리스가 SpeechFocus 채널을 쓴다 (M6 전에는 NoSpeechFocus). iOS의 요청은 거절되지 않는다.
//   - 두 엔진 모두 init에서 iOS 세션을 올리지 않는다(종류만 정한다). 포커스를 잡은 뒤 읽기 직전에 올린다
//     (검수 R1, 2026-12-17). 그래야 읽지 않고 끝난 경우에 세션이 올라간 채 남지 않는다.
//   - [stop]은 읽는 중일 때만 엔진을 멈춘다. 쉬고 있는 헤드리스가 멈출 때(구역 이탈) iOS 엔진 stop()이 공유 세션을
//     내리면 화면이 읽는 본문이 끊기기 때문이다 (쉬는 동안에는 세션이 이미 내려가 있다).
//
// 엔진이 멈췄을 때 (M4 C4 후속, reviewer 권고):
//   - 문구 하나가 시간을 넘기거나, 읽기 오류 콜백이 오거나, 플러그인이 읽지 않았다고 답하면 엔진의 stop()을 부른다.
//     flutter_tts Android는 끝 신호가 오지 않으면 speaking이 true로 남아 다음 speak가 바로 0을 돌려준다 (소리 없이
//     '읽은 것'이 된다). stop()이 그 상태를 풀고 기다리던 speak를 끝낸다. 오디오 포커스는 줄이 빌
//     때(finally) 돌려준다.
//   - 헤드리스가 멈출 때(구역 이탈, 위치 서비스 중지 요청) BackgroundRunner가 [SpeechOutput.stop]을 부른다 (엔진 stop과
//     포커스 돌려주기). 엔진이 없어질 때(네이티브 onDestroy → engine.destroy)는 플러그인 onDetachedFromEngine이 stop()을
//     부르고, TourLocationService.onDestroy가 포커스를 한 번 더 돌려준다 (멱등).
//   - 엔진 초기화가 failed면 [SpeechPolicy.initRetryDelay] 뒤 처음 오는 문구에서 한 번만 다시 준비한다 (부팅 직후 TTS
//     서비스 연결이 늦는 경우). noKorean은 다시 하지 않는다. 기다리는 동안 온 문구는 버린다 (늦게 읽으면 엉뚱한 곳에서 들린다).
import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../config/speech_policy.dart';
import 'channels.dart' show audioFocusChannelName;

/// TTS 상태 (디버그 화면·오버레이에 보인다).
enum SpeechStatus {
  /// 아직 읽어 본 적이 없다 (엔진은 처음 읽을 때 준비한다).
  idle,

  /// 준비됐다.
  ready,

  /// 기기에 한국어 음성이 없다. 음성 없이 알림만.
  noKorean,

  /// 엔진 초기화가 실패했거나 시간 안에 끝나지 않았다. 음성 없이 알림만.
  failed,
}

/// 음성의 오디오 포커스 (Android). iOS는 오디오 세션으로 덕킹하므로 [NoSpeechFocus].
abstract class SpeechFocus {
  /// 잡는다. true = 받음, false = 거절 (예: 통화 중). 던지면 모름.
  Future<bool> acquire();

  /// 돌려준다. 여러 번 불러도 된다.
  Future<void> release();

  /// 잡은 포커스를 잃었을 때(통화 등: AUDIOFOCUS_LOSS, LOSS_TRANSIENT) 부를 함수. 알릴 때는 네이티브가 이미 돌려준
  /// 뒤다. LOSS_TRANSIENT_CAN_DUCK(다른 앱이 잠깐 소리를 냄)는 알리지 않는다 (계속 읽는다).
  void listen(void Function() onLost);
}

class NoSpeechFocus implements SpeechFocus {
  const NoSpeechFocus();
  @override
  Future<bool> acquire() async => true;
  @override
  Future<void> release() async {}
  @override
  void listen(void Function() onLost) {}
}

/// 네이티브 오디오 포커스 채널 (Android SpeechAudioFocus.kt, iOS AppDelegate.swift SpeechAudioSession).
/// 판정 엔진(근접 안내)과 화면 엔진(본문 재생, M6 D1)에 같은 이름으로 붙는다. 네이티브는 엔진으로 주인을 가린다.
/// onFocusLost 인자: loss·loss_transient(통화 등, Android), preempted(근접 안내가 본문을 끊음, 화면 엔진만).
class ChannelSpeechFocus implements SpeechFocus {
  const ChannelSpeechFocus([this.channel = const MethodChannel(audioFocusChannelName)]);
  final MethodChannel channel;
  @override
  Future<bool> acquire() async => await channel.invokeMethod<bool>('request') == true;
  @override
  Future<void> release() => channel.invokeMethod<void>('abandon');
  @override
  void listen(void Function() onLost) => channel.setMethodCallHandler((call) async {
        if (call.method == 'onFocusLost') onLost();
      });
}

abstract class SpeechOutput {
  /// [text]를 읽을 줄에 넣는다. 바로 돌아온다 (읽기가 끝날 때까지 기다리지 않는다).
  /// [maxQueued]: 줄의 상한 (읽는 중인 문구 제외). null이면 상한 없음.
  Future<void> speak(String text, {int? maxQueued});

  /// 헤드리스가 멈춘다. 줄을 비우고, 읽는 중이면 멈춰 오디오 포커스·세션을 돌려준다. 이후 문구는 받지 않는다.
  /// 던지지 않고, [SpeechPolicy.stopTimeout] 안에 돌아온다.
  Future<void> stop();

  SpeechStatus get status;
}

class NoSpeech implements SpeechOutput {
  const NoSpeech();
  @override
  Future<void> speak(String text, {int? maxQueued}) async {}
  @override
  Future<void> stop() async {}
  @override
  SpeechStatus get status => SpeechStatus.idle;
}

/// 엔진이 읽지 못했다 (오류 콜백, 또는 플러그인이 읽지 않았다고 답했다). 문구는 담지 않는다.
class SpeechNotSpoken implements Exception {
  const SpeechNotSpoken(this.reason);
  final String reason;
  @override
  String toString() => 'SpeechNotSpoken($reason)';
}

/// 실제로 소리를 내는 쪽. 테스트는 가짜를 넣는다.
abstract class SpeechEngine {
  /// 준비. 쓸 수 있으면 ready, 아니면 noKorean·failed. 던지지 않아도 되고, 던지면 failed로 본다.
  /// failed 뒤 한 번 더 불릴 수 있다 (다시 시도). 소리 낼 준비(iOS 세션 올리기)는 하지 않는다: 포커스를 잡기 전이다.
  Future<SpeechStatus> init();

  /// 하나를 끝까지 읽는다 (끝나면 돌아온다). 읽지 못했으면 던진다 ([SpeechNotSpoken] 등).
  Future<void> speakOne(String text);

  /// 읽기를 멈추고 엔진 상태를 푼다 (Android speaking 플래그와 기다리던 speak; iOS 오디오 세션). Android 오디오 포커스는
  /// [SpeechQueue]가 [SpeechFocus]로 따로 돌려준다.
  Future<void> stop();
}

/// 차례로 읽는 줄.
class SpeechQueue implements SpeechOutput {
  SpeechQueue({
    required this.engine,
    this.focus = const NoSpeechFocus(),
    this.onFocusIssue,
    this.initTimeout = SpeechPolicy.initTimeout,
    this.utteranceTimeout = SpeechPolicy.utteranceTimeout,
    this.initRetryDelay = SpeechPolicy.initRetryDelay,
    this.stopTimeout = SpeechPolicy.stopTimeout,
    this.onStatus,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now {
    focus.listen(_onFocusLost);
  }

  final SpeechEngine engine;
  final SpeechFocus focus;

  /// 포커스 문제 (focus_denied: 거절돼 문장을 버림, focus_error: 채널 오류라 포커스 없이 읽음, focus_lost: 읽는 중
  /// 포커스를 잃어 지금 문장을 멈추고 줄을 버림). 디버그 기록용, 좌표 없음.
  final void Function(String note)? onFocusIssue;
  final Duration initTimeout;
  final Duration utteranceTimeout;
  final Duration initRetryDelay;
  final Duration stopTimeout;
  final DateTime Function() _now;

  /// 상태가 바뀔 때 (헤드리스가 디버그 기록에 남긴다. 좌표 없음).
  final void Function(SpeechStatus status)? onStatus;

  final _queue = Queue<String>();
  var _running = false;
  var _stopped = false;
  Future<SpeechStatus>? _init;
  var _status = SpeechStatus.idle;
  DateTime? _failedAt;
  var _retried = false;
  var _focusHeld = false;

  /// 포커스가 거절돼 버린 문장 수.
  int focusDenied = 0;

  /// 읽는 중 포커스를 잃은 횟수.
  int focusLost = 0;

  /// 읽은 문구 (테스트·디버그용, 메모리에만).
  final spoken = <String>[];

  /// 상한을 넘어 버린 문구 수.
  int dropped = 0;

  /// 엔진 stop()을 부른 횟수 (테스트·디버그용).
  int engineStops = 0;

  @override
  SpeechStatus get status => _status;

  /// 줄에 선 문구 수 (읽는 중인 문구 제외).
  int get pending => _queue.length;

  @override
  Future<void> speak(String text, {int? maxQueued}) async {
    if (_stopped || text.trim().isEmpty) return;
    if (_status == SpeechStatus.noKorean) return;
    // failed 뒤 다시 준비하는 동안(최대 initTimeout)에도 상태는 failed라 이 줄에서 버린다. 다시 준비를 시작하게 한
    // 문장 하나만 줄에 서고, 준비가 끝나면 그 문장부터 읽는다 (리더 확인 2026-12-14: 그 사이 문장을 버려도 된다).
    if (_status == SpeechStatus.failed && !_retryDue()) return;
    if (maxQueued != null && _queue.length >= maxQueued) {
      dropped++;
      return;
    }
    _queue.add(text);
    if (!_running) unawaited(_drain());
  }

  /// failed 뒤 한 번만, 정한 시간이 지났으면 다시 준비한다.
  bool _retryDue() {
    final at = _failedAt;
    if (_retried || at == null || _now().difference(at) < initRetryDelay) return false;
    _retried = true;
    _init = null;
    return true;
  }

  @override
  Future<void> stop() async {
    _stopped = true;
    _queue.clear();
    // 읽는 중(줄을 비우는 중)일 때만 엔진을 멈춘다. 쉬고 있으면 멈출 것이 없다: 엔진을 한 번도 건드리지 않았거나,
    // 마지막 문구 뒤 세션은 이미 내려갔다(iOS autoStopSharedSession). 쉬는 동안 iOS 엔진 stop()의 세션 내리기는
    // 화면이 읽는 설명 본문(M6 D1)을 끊는다.
    if (_running) await _stopEngine();
    await _releaseFocus();
  }

  /// 줄이 빌 때까지 (테스트용).
  @visibleForTesting
  Future<void> get idle async {
    while (_running) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }

  /// 줄을 비운다. 한 묶음(포커스 한 번 잡고 돌려주기)을 끝낸 뒤, 돌려주는 동안 새 문장이 줄에 섰으면 다음 묶음을 바로
  /// 읽는다. _running은 마지막 묶음까지 참이라 그 사이 speak()는 줄에 넣기만 하고, 여기서 놓치지 않는다.
  /// (돌려주기가 끝난 뒤 잡으므로 포커스는 한 번에 하나만 잡혀 있다.)
  Future<void> _drain() async {
    _running = true;
    try {
      do {
        await _drainBatch();
      } while (_queue.isNotEmpty && !_stopped);
    } finally {
      _running = false;
    }
  }

  Future<void> _drainBatch() async {
    try {
      if (await _ensureInit() != SpeechStatus.ready) {
        _queue.clear();
        return;
      }
      while (_queue.isNotEmpty && !_stopped) {
        final text = _queue.removeFirst();
        // 포커스는 줄 한 묶음에 한 번 잡는다 (돌려주기는 아래 finally, 줄이 빌 때).
        if (!_focusHeld && !await _acquireFocus()) {
          focusDenied++;
          continue; // 거절(통화 중 등): 이 문장은 읽지 않고 버린다. 다음 문장은 다시 요청한다.
        }
        if (_stopped) break;
        try {
          await engine.speakOne(text).timeout(utteranceTimeout);
          spoken.add(text);
        } on Object catch (e) {
          // 시간 초과·오류 콜백·읽지 않음: 엔진 상태를 풀어야 다음 문구가 소리 없이 넘어가지 않는다.
          // 문구 하나가 실패해도 다음 문구는 읽는다. 문구는 남기지 않는다.
          debugPrint('음성 읽기 실패: ${e.runtimeType}');
          if (!_stopped) await _stopEngine();
        }
      }
    } finally {
      await _releaseFocus();
    }
  }

  /// 읽는 중 포커스를 잃었다 (통화 등, 리더 결정 2026-12-14). 네이티브가 이미 돌려줬으므로 돌려준 것으로 정리하고,
  /// 지금 문장을 멈추고 남은 줄을 버린다 (늦게 읽으면 엉뚱한 곳에서 들린다. 알림은 이미 나갔다). 통화가 끝나도 버린
  /// 문장은 다시 읽지 않는다. 다음 지점 문장은 새로 포커스를 요청한다.
  Future<void> _onFocusLost() async {
    if (!_focusHeld) return;
    _focusHeld = false;
    focusLost++;
    _queue.clear();
    onFocusIssue?.call('focus_lost');
    await _stopEngine();
  }

  Future<bool> _acquireFocus() async {
    try {
      if (await focus.acquire().timeout(stopTimeout)) {
        _focusHeld = true;
        return true;
      }
      onFocusIssue?.call('focus_denied');
      return false;
    } on Object catch (e) {
      // 채널 오류·시간 초과: 잡혔는지 모르므로 끝에 돌려주고(멱등), 음성은 포커스 없이 읽는다.
      debugPrint('오디오 포커스 요청 실패: ${e.runtimeType}');
      onFocusIssue?.call('focus_error');
      _focusHeld = true;
      return true;
    }
  }

  Future<void> _releaseFocus() async {
    if (!_focusHeld) return;
    _focusHeld = false;
    try {
      await focus.release().timeout(stopTimeout);
    } on Object catch (e) {
      debugPrint('오디오 포커스 돌려주기 실패: ${e.runtimeType}');
    }
  }

  Future<void> _stopEngine() async {
    engineStops++;
    try {
      await engine.stop().timeout(stopTimeout);
    } on Object catch (e) {
      debugPrint('음성 멈춤 실패: ${e.runtimeType}');
    }
  }

  Future<SpeechStatus> _ensureInit() => _init ??= () async {
        SpeechStatus s;
        try {
          s = await engine.init().timeout(initTimeout);
        } on Object catch (e) {
          debugPrint('TTS 초기화 실패: ${e.runtimeType}');
          s = SpeechStatus.failed;
        }
        _status = s;
        if (s == SpeechStatus.failed) _failedAt = _now();
        onStatus?.call(s);
        return s;
      }();
}

/// 화면에서 설명 본문을 읽는 엔진 (M6 D1, lib/ui/body_reader.dart). 세션·포커스는 네이티브 채널이 주인별로 정한다.
abstract class BodySpeechEngine {
  /// [SpeechEngine.init]과 같다. 세션은 올리지 않는다 ([activateSession]에서 올린다).
  Future<SpeechStatus> init();

  /// 재생을 시작하기 전에 오디오 세션을 올린다 (iOS. 다른 플랫폼은 할 일 없음). 코스 끄기 등으로 네이티브가 세션을
  /// 내렸을 수 있어 재생마다 부른다.
  Future<void> activateSession();

  /// 한 덩어리를 끝까지 읽는다. 읽지 못했으면 던진다.
  Future<void> speakOne(String text);

  /// 읽기만 멈춘다. 세션은 건드리지 않는다: 근접 안내가 끊었을 때 세션을 내리면 근접 안내 소리가 끊긴다. 세션은
  /// 네이티브가 포커스를 돌려받을 때 다른 주인이 없으면 내린다.
  Future<void> stopSpeaking();
}

/// flutter_tts로 읽는다 (Android TextToSpeech, iOS AVSpeechSynthesizer). 헤드리스 엔진에 플러그인을 직접 등록한다
/// (Android Channels.kt HeadlessPlugins, iOS AppDelegate.swift HeadlessPlugins). 화면 엔진에서는 설명 본문을 읽는다
/// ([BodySpeechEngine], autoStopSession: false).
class FlutterTtsEngine implements SpeechEngine, BodySpeechEngine {
  /// [autoStopSession]: iOS에서 문구 하나를 다 읽을 때마다 플러그인이 세션을 내린다 (헤드리스: 켬). 본문은 덩어리
  /// 사이마다 다른 앱 소리가 커졌다 작아지지 않게 끄고, 다 읽은 뒤 네이티브가 내린다.
  FlutterTtsEngine([FlutterTts? tts]) : this._(tts, autoStopSession: true);

  /// 화면의 설명 본문용 (autoStopSession: false).
  FlutterTtsEngine.forBody([FlutterTts? tts]) : this._(tts, autoStopSession: false);

  FlutterTtsEngine._(FlutterTts? tts, {required this.autoStopSession}) : _tts = tts ?? FlutterTts();
  final FlutterTts _tts;
  final bool autoStopSession;

  /// 읽는 중인 문구의 오류 콜백 대기.
  Completer<void>? _error;

  /// iOS: 이 엔진이 오디오 세션을 올리지 않았거나 stop()에서 내렸다. 다음 문구 전에(포커스를 잡은 뒤) 올린다.
  /// 처음에는 참이다: init은 세션을 올리지 않는다 (아래 init 주석).
  var _sessionDown = true;

  static bool get _android => defaultTargetPlatform == TargetPlatform.android;
  static bool get _ios => defaultTargetPlatform == TargetPlatform.iOS;

  @override
  Future<SpeechStatus> init() async {
    final available = await _tts.isLanguageAvailable(SpeechPolicy.language);
    if (available != true) return SpeechStatus.noKorean;
    await _tts.setLanguage(SpeechPolicy.language);
    await _tts.setSpeechRate(SpeechPolicy.speechRate);
    await _tts.setVolume(SpeechPolicy.volume);
    // speak가 읽기가 끝날 때 돌아오게 한다 (차례로 읽기).
    await _tts.awaitSpeakCompletion(true);
    // Android onError(id, code)는 기다리던 speak를 끝내지 않는다. 오류 콜백을 받아 speakOne을 실패로 끝낸다
    // (그러면 SpeechQueue가 stop()을 부른다). 오류 문구는 남기지 않는다.
    _tts.setErrorHandler((_) {
      final c = _error;
      if (c != null && !c.isCompleted) c.completeError(const SpeechNotSpoken('error_callback'));
    });
    if (_android) {
      await _tts.setAudioAttributesForNavigation();
    } else if (_ios) {
      // 종류(playback, duckOthers)만 정하고 세션은 올리지 않는다 (검수 R1·권고 4, 2026-12-17).
      // - 세션은 포커스를 잡은 뒤에만 올린다: 헤드리스는 speakOne 첫머리(_sessionDown), 본문은 activateSession.
      //   init에서 올리면, init 중 취소·시간 초과·포커스 거절로 읽지 않고 끝날 때 아무도 내리지 않아(네이티브는
      //   잡지 않은 주인의 abandon을 무시) 다른 앱 소리가 줄어든 채 남는다.
      // - 종류를 먼저 정해야 처음 올릴 때 기본 종류(soloAmbient)로 올라가 음악이 멈추는 일이 없다.
      await _tts.autoStopSharedSession(autoStopSession);
      await _tts.setIosAudioCategory(
        IosTextToSpeechAudioCategory.playback,
        [IosTextToSpeechAudioCategoryOptions.duckOthers],
        IosTextToSpeechAudioMode.voicePrompt,
      );
    }
    return SpeechStatus.ready;
  }

  @override
  Future<void> speakOne(String text) async {
    if (_ios && _sessionDown) {
      await _tts.setSharedInstance(true);
      _sessionDown = false;
    }
    final error = _error = Completer<void>();
    try {
      // focus: false. Android 오디오 포커스는 SpeechQueue가 SpeechAudioFocus 채널로 잡고 돌려준다.
      // awaitSpeakCompletion이면 다 읽었을 때 1. 0은 '이미 읽는 중이라 버림' 또는 stop()으로 끝남 → 읽지 않았다.
      final result = await Future.any<Object?>([_tts.speak(text, focus: false), error.future.then((_) => null)]);
      if (result != 1) throw SpeechNotSpoken('result_$result');
    } finally {
      if (identical(_error, error)) _error = null;
    }
  }

  @override
  Future<void> activateSession() async {
    if (!_ios) return;
    await _tts.setSharedInstance(true);
    _sessionDown = false;
  }

  @override
  Future<void> stopSpeaking() => _tts.stop();

  @override
  Future<void> stop() async {
    // Android: speaking=false, 기다리던 speak에 0, TextToSpeech.stop(). 오디오 포커스는 SpeechQueue가 돌려준다.
    // iOS: stopSpeaking만 하고 세션은 내리지 않으므로(didCancel) 세션을 직접 내려 덕킹을 푼다.
    await _tts.stop();
    if (_ios) {
      await _tts.setSharedInstance(false);
      _sessionDown = true;
    }
  }
}
