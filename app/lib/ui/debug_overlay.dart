// 디버그 오버레이 (M3 B3, plan.md 165줄). 현재 정확도, 속도, 마지막 위치 뒤 지난 시간, '신호 약함', 추적 모드,
// 켠 코스 지점별 거리·실효 진입 반경·이탈 반경·판정 상태(확인 수, 쿨다운 남은 시간).
//
// 값은 판정하는 헤드리스가 위치마다 넘긴 DebugFrame(Judge.snapshot)이다 (lib/background/ui_bridge.dart).
// 화면은 받은 값을 그리기만 한다. 판정하거나 반경을 따로 계산하지 않는다 (km/h 바꾸기와 반올림만 한다).
// 저장하지 않는다: 켜기/끄기와 받은 값은 메모리에만 있어 앱을 다시 켜면 꺼진 상태다. 좌표는 받지도 그리지도 않는다.
//
// 자리: 앱 루트(SpotDisplayHost)에서 화면 위쪽에 그린다. 손가락 입력을 막지 않고(IgnorePointer),
// 토스트는 오버레이 위에 그린다. 지점 카드(바텀시트, 화면 높이의 85%까지)가 열려 있으면 그 위쪽 15% 안에서
// 요약 세 줄만 보여 카드를 가리지 않는다.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../background/speech.dart' show SpeechStatus;
import '../background/ui_bridge.dart';
import '../data/bundle.dart';
import '../judge/judge.dart' show SpotSnapshot;
import '../judge/models.dart';

class DebugOverlayController extends ChangeNotifier {
  DebugOverlayController({Duration Function()? clock}) : clock = clock ?? _monotonic;

  static final _sw = Stopwatch()..start();
  static Duration _monotonic() => _sw.elapsed;

  /// 지난 시간을 재는 시계 (단조 시계, 테스트에서 바꾼다).
  final Duration Function() clock;

  /// 켜져 있는지. 저장하지 않는다.
  bool enabled = false;

  /// 마지막으로 받은 한 장과 받은 시각(clock 기준). 꺼져 있으면 null.
  DebugFrame? frame;
  Duration? receivedAt;

  /// 꺼져 있어 버린 장 수 (테스트·디버그용).
  int dropped = 0;

  void setEnabled(bool v) {
    if (enabled == v) return;
    enabled = v;
    if (!v) {
      frame = null;
      receivedAt = null;
    }
    notifyListeners();
  }

  /// 헤드리스가 넘긴 한 장. 꺼져 있으면 버린다.
  void onFrame(DebugFrame f) {
    if (!enabled) {
      dropped++;
      return;
    }
    frame = f;
    receivedAt = clock();
    notifyListeners();
  }

  /// 마지막 위치를 받은 뒤 지난 시간. 받은 적 없으면 null.
  Duration? get sinceLast {
    final r = receivedAt;
    return r == null ? null : clock() - r;
  }
}

/// 디버그 화면에서 켜고 끄도록 오버레이 상태를 내려 준다.
class DebugOverlayScope extends InheritedNotifier<DebugOverlayController> {
  const DebugOverlayScope({super.key, required DebugOverlayController controller, required super.child})
      : super(notifier: controller);

  static DebugOverlayController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DebugOverlayScope>()?.notifier;
}

/// 오버레이에 쓰는 문구. 위젯과 따로 두어 테스트에서 확인한다. 좌표는 넣지 않는다.
class DebugOverlayText {
  const DebugOverlayText._();

  static String mode(DebugFrame? f) => switch (f?.mode) {
        TrackingMode.high => '추적: 고정밀 (구역 안)',
        TrackingMode.stopped => '추적: 구역 밖 (정밀 추적 꺼짐)',
        null => '추적: 정보 없음 (구역 밖이거나 정밀 추적이 아직 켜지지 않음)',
      };

  static String since(Duration? d) => d == null ? '받은 위치 없음' : '마지막 위치 ${d.inSeconds}초 전';

  static String accuracy(DebugFrame f) {
    final cut = f.judge?.accuracyCutM;
    final acc = f.accuracyM == null ? '정확도 모름' : '정확도 ${f.accuracyM!.round()}m';
    final cutText = cut == null || cut.isNaN ? '' : ' (컷 ${cut.round()}m)';
    final note = !f.precise
        ? ' · 대략적 위치 (판정 멈춤)'
        : switch (f.skipped) {
            SkipReason.poorAccuracy => ' · 신호 약함 (이 위치는 판정에 안 씀)',
            SkipReason.afterSignalGap => ' · 신호 끊김 뒤 제외',
            null => '',
          };
    return '$acc$cutText$note';
  }

  static String speed(DebugFrame f) {
    final sensor = f.sensorSpeedMps;
    if (sensor != null && sensor >= 0) return '속도 ${kmh(sensor)}km/h (센서)';
    final used = f.judge?.speedMps;
    if (used != null) return '속도 ${kmh(used)}km/h (추정)';
    return '속도 모름';
  }

  /// 음성을 쓸 수 없을 때의 한 줄. 쓸 수 있거나 아직 모르면 null.
  static String? speech(SpeechStatus s) => switch (s) {
        SpeechStatus.idle || SpeechStatus.ready => null,
        SpeechStatus.noKorean => '음성: 한국어 음성 없음 (알림만)',
        SpeechStatus.failed => '음성: TTS 엔진 실패 (알림만)',
      };

  static String kmh(double mps) => (mps * 3.6).round().toString();

  static String state(SpotSnapshot s, int confirmCount) => switch (s.state) {
        ZoneState.outside => 'OUTSIDE',
        ZoneState.entering => 'ENTERING ${s.confirm}/$confirmCount',
        ZoneState.inside => 'INSIDE',
      };

  static String cooldown(double s) {
    final total = s.ceil();
    return '${total ~/ 60}:${(total % 60).toString().padLeft(2, '0')}';
  }

  static String spot(SpotSnapshot s, String label, int confirmCount) {
    final d = s.distanceM == null ? '거리 모름' : '${s.distanceM!.round()}m';
    final cd = s.cooldownLeftS == null ? '' : ' · 쿨다운 ${cooldown(s.cooldownLeftS!)}';
    return '$label ${state(s, confirmCount)} · $d / 진입 ${s.enterRadiusM.round()}m · 이탈 ${s.exitRadiusM.round()}m$cd';
  }
}

/// 앱 루트에 두는 오버레이. 꺼져 있으면 아무것도 그리지 않는다.
class DebugOverlayView extends StatefulWidget {
  const DebugOverlayView({
    super.key,
    required this.controller,
    required this.bundle,
    required this.activeCourseId,
    required this.cardOpen,
  });

  final DebugOverlayController controller;

  /// 지점 이름표(코드)를 찾을 bundle과 켠 코스. 표시용으로만 쓴다.
  final Bundle? Function() bundle;
  final String? Function() activeCourseId;

  /// 지점 카드가 열려 있는지. 열려 있으면 요약만 보여 카드를 가리지 않는다.
  final bool cardOpen;

  @override
  State<DebugOverlayView> createState() => _DebugOverlayViewState();
}

class _DebugOverlayViewState extends State<DebugOverlayView> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChange);
    _syncTicker();
  }

  @override
  void didUpdateWidget(DebugOverlayView old) {
    super.didUpdateWidget(old);
    if (!identical(old.controller, widget.controller)) {
      old.controller.removeListener(_onChange);
      widget.controller.addListener(_onChange);
      _syncTicker();
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChange);
    _tick?.cancel();
    super.dispose();
  }

  void _onChange() {
    _syncTicker();
    if (mounted) setState(() {});
  }

  // '마지막 위치 N초 전'을 갱신한다. 켜져 있을 때만 돈다.
  void _syncTicker() {
    if (widget.controller.enabled) {
      _tick ??= Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    } else {
      _tick?.cancel();
      _tick = null;
    }
  }

  String _label(String spotId) {
    final b = widget.bundle();
    final g = b?.group(widget.activeCourseId());
    for (final s in [...?g?.spots, for (final g2 in b?.groups ?? const <BundleGroup>[]) ...g2.spots]) {
      if (s.id == spotId) return s.code;
    }
    return '?';
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    if (!c.enabled) return const SizedBox.shrink();
    final f = c.frame;
    final lines = <String>[
      '${DebugOverlayText.mode(f)} · ${DebugOverlayText.since(c.sinceLast)}',
      if (f != null) DebugOverlayText.accuracy(f),
      if (f != null) DebugOverlayText.speed(f),
      // 음성은 쓸 수 없을 때만 한 줄 (한국어 음성 없음, 엔진 실패). 평소에는 줄을 늘리지 않는다 (카드가 열렸을 때 높이 제한).
      if (f != null && DebugOverlayText.speech(f.speech) != null) DebugOverlayText.speech(f.speech)!,
    ];
    final j = f?.judge;
    if (!widget.cardOpen && j != null) {
      for (final s in j.spots) {
        lines.add(DebugOverlayText.spot(s, _label(s.spotId), j.enterConfirmCount));
      }
    }
    final size = MediaQuery.sizeOf(context);
    final top = MediaQuery.paddingOf(context).top;
    // 카드는 화면 높이의 85%까지 올라온다 (SpotCard). 그 위쪽만 쓴다.
    // 위쪽 여백(top + 4)을 빼야 카드 위쪽 15% 안에 들어간다.
    final maxHeight = widget.cardOpen ? (size.height * 0.15 - top - 4).clamp(0.0, size.height) : size.height * 0.5;
    final style = Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.white, fontSize: 11, height: 1.3);
    return IgnorePointer(
      child: Align(
        alignment: Alignment.topLeft,
        child: Padding(
          padding: EdgeInsets.only(top: top + 4, left: 4, right: 4),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight.toDouble(), maxWidth: size.width - 8),
            child: ClipRect(
              child: DecoratedBox(
                key: const ValueKey('debug-overlay'),
                decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(6)),
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [for (final l in lines) Text(l, style: style, softWrap: false, overflow: TextOverflow.fade)],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
