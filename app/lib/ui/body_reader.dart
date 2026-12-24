// 설명 본문 재생 (M6 D1, plan.md 170줄: 설명 본문은 차가 멈춘 뒤 페이지에서 재생 버튼으로 듣는다).
// 리더 결정 2026-12-14 (docs/tasks/M6-polish.md 'D1 본문 재생'):
//   - 지점 설명 카드(다시 보기에서 연 카드 포함)에 버튼을 둔다. 본문만, 마크다운 기호를 뺀 글로 읽는다 (speech_text.dart).
//   - 시작은 차가 멈췄을 때만: 주행 판단은 isDrivingForDisplay와 같다 (SpotPresenter.bodyDriving, 동승자 모드면 주행
//     중에도 된다). 주행 중에는 버튼을 끄고 '차가 멈추면 들을 수 있어요'를 보여 준다. 누르는 순간에도 다시 본다.
//   - 듣는 중에 차가 움직여도 멈추지 않는다. 카드를 닫거나, 다른 지점 카드가 열리거나, 앱이 뒤로 가거나(resumed가
//     아님), 코스를 끄거나 바꾸면 멈춘다 (SpotPresenter가 부른다).
//   - 근접 안내가 우선이다: 새 지점 표시(offer)가 오면 멈추고 이어 읽지 않는다. 헤드리스 음성과 겹치지 않게
//     네이티브 오디오 포커스(주인별)가 헤드리스가 잡고 있는 동안의 요청을 거절하고, 헤드리스가 잡으면 이쪽을 끊는다
//     (onFocusLost 'preempted'). 통화 등으로 포커스를 잃어도 멈춘다 (speech.dart 머리말).
//   - 한국어 음성이 없거나 엔진 준비가 실패하면 버튼에 이유를 보여 주고 앱은 그대로 둔다.
//   - 새 저장 키는 없다. 상태는 메모리에만 있다. 좌표를 다루지 않는다. 기록은 남기지 않는다 (debugPrint에 이벤트 이름만).
//
// 세션·포커스 순서 (Android·iOS 같은 흐름):
//   준비(init) → 포커스 잡기(거절되면 끝) → 세션 올리기(iOS) → 덩어리를 차례로 읽기 → 멈춤이면 읽기 멈춤 → 포커스 돌려주기.
//   세션 내리기는 네이티브가 포커스를 돌려받을 때 다른 주인(근접 안내)이 없으면 한다 (AppDelegate.swift SpeechAudioSession).
//   이쪽은 세션을 직접 내리지 않는다 (근접 안내 소리를 끊지 않게).
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../background/speech.dart';
import '../config/speech_policy.dart';
import 'speech_text.dart';

/// 본문 재생이 멈춘 이유 (디버그·테스트용, 메모리에만).
enum BodyStopReason {
  /// 사용자가 멈춤을 눌렀다.
  user,

  /// 카드를 닫았다.
  cardClosed,

  /// 다른 지점 카드가 열렸다 (같은 카드의 묶음에서 다른 지점을 누른 경우 포함).
  otherCard,

  /// 앱이 뒤로 갔다 (resumed가 아님).
  background,

  /// 코스를 끄거나 바꿨다.
  courseOff,

  /// 새 지점이 표시됐다 (헤드리스 offer, 화면 grant).
  proximity,

  /// 오디오 포커스를 잃었다 (근접 안내가 끊음, 통화 등).
  focusLost,

  /// 끝까지 읽었다.
  finished,

  /// 읽기 오류·시간 초과.
  failed,
}

/// 버튼 상태.
enum BodyButtonState {
  /// 누르면 듣기 시작.
  ready,

  /// 이 지점을 들으려고 준비 중 (누르면 멈춤).
  starting,

  /// 이 지점을 듣는 중 (누르면 멈춤).
  playing,

  /// 주행 중이라 시작할 수 없다 (버튼 꺼짐).
  driving,

  /// 기기에 한국어 음성이 없다 (버튼 꺼짐).
  noKorean,

  /// 엔진을 준비하지 못했다 (누르면 다시 시도).
  failed,

  /// 지난번에 다른 음성(근접 안내·통화)이 나오는 중이라 시작하지 못했다 (누르면 다시 시도).
  busy,
}

class BodyReader extends ChangeNotifier {
  BodyReader({
    required this.engine,
    this.focus = const NoSpeechFocus(),
    required this.isDriving,
    required this.isForeground,
    this.maxChars = SpeechPolicy.bodyChunkMaxChars,
    this.initTimeout = SpeechPolicy.initTimeout,
    this.utteranceTimeout = SpeechPolicy.bodyUtteranceTimeout,
    this.stopTimeout = SpeechPolicy.stopTimeout,
  }) {
    focus.listen(_onFocusLost);
  }

  final BodySpeechEngine engine;

  /// 화면 엔진의 오디오 포커스 채널 (ChannelSpeechFocus). 네이티브가 근접 안내와 가린다.
  final SpeechFocus focus;

  /// 지금 주행 중인지 (SpotPresenter.bodyDriving: isDrivingForDisplay).
  final bool Function() isDriving;

  /// 앱이 앞(resumed)에 있는지.
  final bool Function() isForeground;
  final int maxChars;
  final Duration initTimeout;
  final Duration utteranceTimeout;
  final Duration stopTimeout;

  String? _spotId;
  var _speaking = false;
  var _focusHeld = false;
  var _gen = 0;
  Future<SpeechStatus>? _init;
  var _status = SpeechStatus.idle;
  String? _busySpotId;
  var _disposed = false;

  /// 마지막으로 멈춘 이유와 멈춘 횟수 (테스트·디버그용).
  BodyStopReason? lastStop;
  int stopCount = 0;

  /// 엔진에 넘긴 덩어리 (테스트·디버그용, 메모리에만).
  final spokenChunks = <String>[];

  /// 지금 듣는(또는 준비 중인) 지점. 없으면 null.
  String? get activeSpotId => _spotId;

  /// 소리를 내는 중인지 (포커스를 잡고 덩어리를 읽는 중).
  bool get speaking => _speaking;

  /// 엔진 상태 (noKorean·failed면 버튼에 이유를 보인다).
  SpeechStatus get engineStatus => _status;

  BodyButtonState buttonState(String spotId) {
    if (_spotId == spotId) return _speaking ? BodyButtonState.playing : BodyButtonState.starting;
    if (_status == SpeechStatus.noKorean) return BodyButtonState.noKorean;
    if (isDriving()) return BodyButtonState.driving;
    if (_status == SpeechStatus.failed) return BodyButtonState.failed;
    if (_busySpotId == spotId) return BodyButtonState.busy;
    return BodyButtonState.ready;
  }

  /// 버튼을 눌렀다: 이 지점을 듣는 중(준비 중)이면 멈추고, 아니면 시작한다.
  Future<void> toggle(String spotId, String markdownBody) async {
    if (_spotId == spotId) return stop(BodyStopReason.user);
    await play(spotId, markdownBody);
  }

  /// 듣기 시작. 끝까지 읽으면 true. 시작 조건이 안 되거나, 멈췄거나, 실패하면 false. 던지지 않는다.
  Future<bool> play(String spotId, String markdownBody) async {
    if (_disposed || _status == SpeechStatus.noKorean) return false;
    // 누르는 순간 다시 본다 (버튼이 그려진 뒤 주행으로 바뀌었거나 앱이 뒤로 갔을 수 있다).
    if (!isForeground() || isDriving()) {
      _notify();
      return false;
    }
    final chunks = splitForSpeech(markdownToSpeech(markdownBody), maxChars: maxChars);
    if (chunks.isEmpty) return false;
    if (_spotId != null) await stop(BodyStopReason.otherCard);
    final gen = ++_gen;
    _spotId = spotId;
    _busySpotId = null;
    _notify();

    if (_status == SpeechStatus.failed) _init = null; // 다시 시도
    final st = await _ensureInit();
    if (gen != _gen) return false;
    if (st != SpeechStatus.ready) {
      _end(gen);
      return false;
    }

    final granted = await _acquireFocus();
    if (gen != _gen) {
      // 잡는 동안 멈췄다. 잡혔으면 돌려준다 (stop()은 아직 잡힌 줄 몰랐다). 그 사이 다른 지점 재생이 시작됐으면
      // 돌려주지 않는다: 네이티브 포커스는 주인(화면) 하나에 하나라, 돌려주면 새 재생의 포커스까지 풀린다.
      // 새 재생이 끝날 때 돌려준다.
      if (granted && _spotId == null) await _releaseFocus(force: true);
      return false;
    }
    if (!granted) {
      // 근접 안내가 읽는 중이거나 통화 중. 이번에는 듣지 않는다.
      _busySpotId = spotId;
      _end(gen);
      return false;
    }
    _focusHeld = true;
    try {
      await engine.activateSession().timeout(stopTimeout);
    } on Object catch (e) {
      debugPrint('본문 재생 세션 올리기 실패: ${e.runtimeType}');
    }
    if (gen != _gen) return false;
    _speaking = true;
    _notify();

    for (final c in chunks) {
      if (gen != _gen) return false;
      try {
        await engine.speakOne(c).timeout(utteranceTimeout);
        if (gen != _gen) return false;
        spokenChunks.add(c);
      } on Object catch (e) {
        if (gen != _gen) return false; // 멈춰서 끝난 읽기
        debugPrint('본문 읽기 실패: ${e.runtimeType}');
        await stop(BodyStopReason.failed);
        return false;
      }
    }
    if (gen != _gen) return false;
    await stop(BodyStopReason.finished);
    return true;
  }

  /// 멈춘다. 듣고 있지 않으면 아무것도 하지 않는다. 이어 읽지 않는다. 던지지 않는다.
  Future<void> stop(BodyStopReason reason) async {
    if (_spotId == null) return;
    _gen++;
    final wasSpeaking = _speaking;
    _spotId = null;
    _speaking = false;
    lastStop = reason;
    stopCount++;
    debugPrint('본문 재생 멈춤: ${reason.name}');
    _notify();
    // 읽기를 먼저 멈추고 포커스를 돌려준다 (네이티브는 돌려받을 때 세션을 내린다).
    if (wasSpeaking && reason != BodyStopReason.finished) {
      try {
        await engine.stopSpeaking().timeout(stopTimeout);
      } on Object catch (e) {
        debugPrint('본문 읽기 멈춤 실패: ${e.runtimeType}');
      }
    }
    await _releaseFocus();
  }

  /// 준비·포커스 단계에서 끝났다 (읽지 않음).
  void _end(int gen) {
    if (gen != _gen) return;
    _spotId = null;
    _speaking = false;
    _notify();
  }

  /// 포커스를 잃었다: 근접 안내가 끊었거나(preempted) 통화 등. 네이티브가 이미 돌려받았다.
  void _onFocusLost() {
    if (!_focusHeld) return; // 잡고 있지 않을 때 온 늦은 알림
    _focusHeld = false;
    unawaited(stop(BodyStopReason.focusLost));
  }

  Future<bool> _acquireFocus() async {
    try {
      return await focus.acquire().timeout(stopTimeout);
    } on Object catch (e) {
      // 채널 오류·시간 초과: 잡혔는지 모르므로 끝에 돌려주고(멱등), 포커스 없이 읽는다 (SpeechQueue와 같다).
      // 근접 안내가 오면 offer로 멈춘다.
      debugPrint('본문 재생 포커스 요청 실패: ${e.runtimeType}');
      return true;
    }
  }

  Future<void> _releaseFocus({bool force = false}) async {
    if (!_focusHeld && !force) return;
    _focusHeld = false;
    try {
      await focus.release().timeout(stopTimeout);
    } on Object catch (e) {
      debugPrint('본문 재생 포커스 돌려주기 실패: ${e.runtimeType}');
    }
  }

  Future<SpeechStatus> _ensureInit() => _init ??= () async {
        SpeechStatus s;
        try {
          s = await engine.init().timeout(initTimeout);
        } on Object catch (e) {
          debugPrint('본문 재생 TTS 초기화 실패: ${e.runtimeType}');
          s = SpeechStatus.failed;
        }
        _status = s;
        _notify();
        return s;
      }();

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    unawaited(stop(BodyStopReason.cardClosed));
    _disposed = true;
    super.dispose();
  }
}

/// 버튼 아래(또는 옆)에 보일 안내. 없으면 null.
String? bodyButtonNotice(BodyButtonState s) => switch (s) {
      BodyButtonState.driving => BodyListenButton.drivingNotice,
      BodyButtonState.noKorean => '이 기기에 한국어 음성이 없어 들을 수 없어요. 기기 설정에서 한국어 음성을 내려받으면 들을 수 있어요',
      BodyButtonState.failed => '음성 엔진을 준비하지 못했어요. 다시 눌러 보세요',
      BodyButtonState.busy => '다른 음성(안내·통화)이 나오는 중이라 시작하지 못했어요. 잠시 뒤 다시 눌러 주세요',
      _ => null,
    };

/// 지점 설명 카드의 '본문 듣기' 버튼.
class BodyListenButton extends StatelessWidget {
  const BodyListenButton({super.key, required this.reader, required this.spotId, required this.body});

  static const drivingNotice = '차가 멈추면 들을 수 있어요';

  final BodyReader reader;
  final String spotId;
  final String body;

  @override
  Widget build(BuildContext context) {
    final s = reader.buttonState(spotId);
    final notice = bodyButtonNotice(s);
    final enabled = s != BodyButtonState.driving && s != BodyButtonState.noKorean;
    final (icon, label) = switch (s) {
      BodyButtonState.playing => (Icons.stop, '멈춤'),
      BodyButtonState.starting => (Icons.hourglass_empty, '준비 중 (누르면 취소)'),
      BodyButtonState.failed => (Icons.refresh, '다시 시도'),
      _ => (Icons.volume_up_outlined, '본문 듣기'),
    };
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        OutlinedButton.icon(
          key: ValueKey('body-listen-$spotId'),
          onPressed: enabled ? () => unawaited(reader.toggle(spotId, body)) : null,
          icon: Icon(icon),
          label: Text(label),
        ),
        if (notice != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(notice, key: ValueKey('body-notice-$spotId'), style: Theme.of(context).textTheme.bodySmall),
          ),
      ]),
    );
  }
}
