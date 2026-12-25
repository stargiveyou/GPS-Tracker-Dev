// 헤드리스 Dart에서 도는 백그라운드 판정 (docs/plan.md '백그라운드 실행 구조').
//
//   start(): 기기 저장소에서 켠 코스와 bundle, 지점별 마지막 표시 시각, 길 안내 목적지, 코스를 켠 시각을 읽어 Judge를 만든다.
//   onWake(cause, zone): 네이티브가 깨운 원인과 OS 구역(중심·반경)을 알려 준다.
//   onLocation(sample): Judge.update → SpotShown이면 표시(화면이 앞이면 인앱 토스트, 아니면 알림. ui_bridge.dart)(+음성 자리), DestinationChanged면 목적지 저장,
//                       표시가 있으면 spot_last_shown 저장, 투어 구역을 벗어났으면 위치 서비스 중지 요청.
//
// 설정(M3 B4): 표시할 때마다 저장소의 앱 설정을 읽어 알림 끔·진동 끔을 따른다 (화면과 같은 저장소 한 곳).
// 투어 상태를 쓰는 쪽은 하나(M3 B4 후속): 안내 중 길 안내 목적지와 지점별 마지막 표시 시각은 이 runner의 메모리(Judge)가
//   기준이고 이 runner만 저장소에 쓴다. 화면은 직접 쓰지 않고 요청을 보낸다 (ui_bridge 'setDestination', 'reset', 'sync').
//   요청은 위치 처리와 같은 줄(_serial)에서 처리하므로, 위치 하나를 판정하는 도중에 끼어들지 않는다.
//     setDestinationFromUser: 사용자가 고른 목적지를 Judge에 넣고 저장한다. 그 뒤 처리하는 위치부터 이 목적지 기준으로 넘긴다.
//     resetShownFromUser: 처리하는 순간까지의 표시 기록을 모두 지우고 Judge를 다시 만든다 (목적지는 메모리 값 유지).
//       '요청 전 표시'와 '요청 뒤 표시'는 같은 줄의 처리 순서로 갈린다 (기기 시계를 쓰지 않는다).
//     syncToStore: 메모리의 목적지와 표시 시각을 저장소에 다시 쓴다 (화면이 답을 못 받고 직접 쓴 값을 바로잡는다).
//   위치를 처리할 때 저장소의 목적지·표시 시각을 다시 읽지 않는다 (읽고-쓰기 사이에 화면 값이 묻히거나 사용자 선택을
//   잃는 경합을 없앤다). 헤드리스가 다시 뜨면 start()가 저장소에서 읽는다.
// 투어 상태 알림(M3 B4): 목적지나 표시 시각을 저장한 뒤 onTourChanged로 화면에 알린다 (ui_bridge 'tour').
// 하지 않는 일: 동기화(네트워크), 위치 저장, 페이지 자동 열기. 판정은 lib/judge/의 Judge만 한다.
// 이 파일은 플러그인을 직접 부르지 않는다 (BackgroundHost, SpotNotifier, KeyValueStore를 통해서만). 그래서
// 채널을 모킹한 테스트로 그대로 돌릴 수 있다.
import 'dart:async';

import 'package:flutter/services.dart' show PlatformException;

import '../config/debug_log_policy.dart';
import '../data/bundle.dart';
import '../data/local_store.dart';
import '../judge/from_bundle.dart';
import '../judge/judge.dart';
import '../judge/models.dart';
import '../judge/rules.dart';
import 'channels.dart';
import 'display_rules.dart';
import 'notifications.dart';
import 'speech.dart';
import 'tour_zone.dart';
import 'ui_bridge.dart' show DebugFrame, HeadlessRequestReceiver, TrackingMode;
import 'wake_log.dart';

class BackgroundRunner {
  BackgroundRunner({
    required this.store,
    required this.rules,
    required this.host,
    required this.notifier,
    this.speech = const NoSpeech(),
    this.wakeLog,
    this.onDebugFrame,
    this.onTourChanged,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final LocalStore store;
  final Rules rules;
  final BackgroundHost host;
  final SpotNotifier notifier;
  final SpeechOutput speech;

  /// 디버그 빌드에서만 있다 (debugWakeLog). 릴리스는 null.
  final WakeLog? wakeLog;

  /// 디버그 오버레이용 판정기 상태 (M3 B3). 위치를 판정할 때마다, 그리고 위치 서비스 중지를 요청할 때 부른다.
  /// 값은 Judge.snapshot()을 그대로 넘긴다 (여기서 계산하지 않는다). 좌표는 담지 않는다. 저장하지 않는다.
  final void Function(DebugFrame frame)? onDebugFrame;

  /// 저장소의 투어 상태(길 안내 목적지, 지점별 마지막 표시 시각)를 바꾼 뒤 부른다 (화면이 다시 읽는다).
  final void Function()? onTourChanged;
  final DateTime Function() _now;

  /// 화면 요청을 받는 포트 (startBackground가 붙인다). 엔진이 끝날 때까지 산다.
  HeadlessRequestReceiver? requests;
  LocationSample? _lastSample;
  List<JudgeEvent> _lastEvents = const [];

  /// 디버그 기록에서 위치 항목을 남기는 최소 간격(초). 이벤트가 있는 위치는 항상 남긴다. 디버그 분량 값이다.
  static const debugLocationLogEveryS = 30.0;

  BundleGroup? _course;
  Judge? _judge;
  TourZone? _zone;
  bool _zoneFromOs = false;

  /// 이번 깨우기에서 정확한 위치로 구역 안을 본 적이 있는지 / 마지막 판단.
  bool _seenInside = false;
  bool? _lastInside;

  /// 시스템이 서비스를 다시 만들어 깨어났다 (WakeCause.serviceRestart). 이때는 지오펜스가 일찍 울린 경우가 아니므로
  /// 구역 안을 보기 전이라도 정확한 위치가 구역 밖이면 멈춘다 (서비스가 죽어 있는 동안 구역을 벗어났을 수 있다).
  bool _restarted = false;
  bool _stopRequested = false;
  double? _lastLoggedT;
  bool _loggedFirstLocation = false;
  Future<void> _queue = Future.value();

  BundleGroup? get course => _course;
  TourZone? get zone => _zone;
  bool get stopRequested => _stopRequested;

  /// 저장소에서 켠 코스를 읽어 판정을 준비한다. 켠 코스가 없으면 Judge 없이(알림 없이) 깨우기 기록만 한다.
  /// 같은 줄(_serial)에서 돈다: 요청 포트를 먼저 열어도 요청은 준비가 끝난 뒤 처리된다.
  Future<void> start() => _serial(() async {
        final bundle = await store.loadBundle();
        final g = bundle?.group(await store.loadActiveCourseId());
        _course = g;
        if (g == null) return;
        final course = judgeCourseFromGroup(g);
        _judge = Judge(await judgeSetupFromStore(store, rules, course));
        _zone = tourZoneForCourse(course, rules);
      });

  /// 화면 요청: 사용자가 고른 길 안내 목적지. 저장하지 못하면 예외 (화면이 직접 써 본다). Judge에는 먼저 넣는다.
  Future<void> setDestinationFromUser(String? spotId) => _serial(() async {
        _judge?.destinationSpotId = spotId;
        await store.saveDestination(spotId);
        onTourChanged?.call();
      });

  /// 화면 요청: 본 지점 기록 초기화. 이 요청을 처리하는 순간까지 판정기에 있던 표시 기록을 모두 지운다.
  /// 같은 줄(_serial)에서 이 요청보다 먼저 처리한 위치의 표시는 지우고, 뒤에 처리하는 위치의 표시는 남는다.
  /// 기기 시계를 쓰지 않으므로 시계를 손으로 바꾼 기기에서도 같다. Judge는 다시 만들고 목적지는 메모리 값을 유지한다.
  Future<void> resetShownFromUser() => _serial(() async {
        final judge = _judge;
        final g = _course;
        if (judge == null || g == null) {
          await store.saveLastShown(const {});
          onTourChanged?.call();
          return;
        }
        await store.saveLastShown(const {});
        final startedAt = await store.loadCourseStartedAt();
        _judge = Judge(JudgeSetup(
          rules: rules,
          course: judgeCourseFromGroup(g),
          lastShownAt: const {},
          destinationSpotId: judge.destinationSpotId,
          sessionStartT: startedAt == null ? null : startedAt.millisecondsSinceEpoch / 1000,
        ));
        onTourChanged?.call();
      });

  /// 화면 요청: 메모리의 목적지와 표시 시각을 저장소에 다시 쓴다. 화면이 ack를 기다리다 직접 쓴 값이
  /// 그 사이 이 runner가 저장한 값을 덮었을 수 있어서 보낸다. 켠 코스가 없으면 할 일이 없다.
  Future<void> syncToStore() => _serial(() async {
        final judge = _judge;
        if (judge == null) return;
        await store.saveDestination(judge.destinationSpotId);
        await store.saveLastShown({for (final e in judge.lastShownAt.entries) e.key: _at(e.value)});
        onTourChanged?.call();
      });

  /// 네이티브가 깨운 원인. zone은 OS가 가진 구역(지오펜스·영역)의 중심과 반경이다.
  Future<void> onWake(WakeCause cause, {TourZone? zone}) => _serial(() async {
        if (zone != null) {
          _zone = zone;
          _zoneFromOs = true;
        }
        _loggedFirstLocation = false;
        await _addLog(WakeLogEntry(at: _now(), cause: cause, note: _zone == null ? 'zone_unknown' : null));
        switch (cause) {
          // OS가 구역 이탈을 알렸다. 마지막 정확한 위치가 구역 안이라고 본 경우만 무시한다.
          case WakeCause.geofenceExit when _lastInside != true:
            await _requestStop('os_exit', cause: cause);
          // 서비스가 다시 만들어졌는데 켠 코스가 없다 (그 사이 꺼졌거나 디버그 시험 구역이었다). 할 일이 없다.
          case WakeCause.serviceRestart when _course == null:
            await _requestStop('restart_no_course', cause: cause);
          case WakeCause.serviceRestart:
            _restarted = true;
          default:
            break;
        }
      });

  /// 네이티브가 넘긴 위치 하나. 순서대로 하나씩 처리한다.
  Future<void> onLocation(LocationSample s) => _serial(() => _onLocation(s));

  Future<void> _serial(Future<void> Function() f) {
    final next = _queue.then((_) => f());
    _queue = next.catchError((Object _) {});
    return next;
  }

  Future<void> _onLocation(LocationSample s) async {
    if (_stopRequested) return;
    // 목적지와 표시 시각은 메모리(Judge)가 기준이다. 화면이 바꾸려면 요청을 보내고, 요청은 이 줄에서 처리된다.
    final events = _judge?.update(s) ?? const <JudgeEvent>[];
    final shownEvents = <SpotShown>[];
    var tourChanged = false;
    for (final (i, e) in events.indexed) {
      switch (e) {
        case SpotShown():
          shownEvents.add(e);
          // 이 표시로 길 안내 목적지가 넘어가면 판정은 바로 뒤에 DestinationChanged를 낸다 (Judge 근접_표시).
          final next = i + 1 < events.length ? events[i + 1] : null;
          final advanced = next is DestinationChanged && e.spotIds.contains(next.fromSpotId) ? next : null;
          await _notify(e, s, nextDestinationId: advanced?.toSpotId);
        case DestinationChanged():
          await store.saveDestination(e.toSpotId);
          tourChanged = true;
        case PreciseLocationRequired():
          await notifier.showPreciseRequired();
        default:
          break;
      }
    }
    if (shownEvents.isNotEmpty) {
      // Judge의 표 = 시작할 때 읽은 값 + 요청으로 바뀐 값 + 표시한 지점. 그대로 덮어쓴다 (쓰는 쪽은 이 runner 하나).
      await store.saveLastShown({for (final e in _judge!.lastShownAt.entries) e.key: _at(e.value)});
      tourChanged = true;
    }
    if (tourChanged) onTourChanged?.call();

    _lastSample = s;
    _lastEvents = events;
    final dist = _zone?.distanceM(s.lat, s.lng);
    final stopNote = _checkZoneExit(s, dist);
    // 중지 요청 뒤에는 엔진이 바로 없어질 수 있어, 기록을 먼저 남긴다 (쓰는 중에 없어지면 잠금이 남는다).
    await _logLocation(s, dist, events, stopNote);
    if (stopNote != null) {
      await _requestStop(stopNote);
    } else {
      _sendDebugFrame();
    }
  }

  /// 지점 하나(묶음은 대표 하나)를 보여 주고, 필요하면 음성으로 읽는다.
  /// [nextDestinationId]: 이 표시로 넘어간 다음 길 안내 목적지 (마지막 지점이라 비었으면 null).
  Future<void> _notify(SpotShown e, LocationSample s, {String? nextDestinationId}) async {
    final spot = _spot(e.spotId);
    final nextName = nextDestinationId == null ? null : _spot(nextDestinationId)?.name;
    final title = spot == null
        ? '등록 지점'
        : (e.spotIds.length > 1 ? '${spot.name} 외 ${e.spotIds.length - 1}곳' : spot.name);
    final body = spot?.summary ?? '';
    AppSettings settings;
    try {
      settings = await store.loadSettings();
    } on Object {
      settings = const AppSettings(); // 읽지 못하면 기본값 (알림·진동 켜짐)
    }
    final shown = await notifier.showSpot(
      spotId: e.spotId,
      title: title,
      body: body,
      kind: e.kind,
      spotIds: e.spotIds,
      // 센서 속도만 넘긴다 (판정이 센서 속도가 없을 때 쓰는 필터 추정 속도는 넘기지 않는다). 화면은 null이면 주행 중으로 본다.
      sensorSpeedMps: s.speedMps,
      notify: settings.notifications,
      vibrate: settings.vibration,
      // '다음 지점 안내'(plan.md 278줄): 시스템 알림 본문 끝에만 붙는다. 화면이 맡으면(앞에 있으면) 길 안내 패널이 바뀐다.
      nextDestination: nextName,
    );
    // 음성: 읽을지는 여기 한 곳에서 한 표시에 한 번 정한다 (plan.md 268~279 else 분기. 토스트·알림 어느 쪽으로 나갔는지와 따로).
    final driving = isDrivingForDisplay(
      rules: rules,
      kind: e.kind,
      sensorSpeedMps: s.speedMps,
      passengerMode: settings.passengerMode,
    );
    if (shouldSpeakSpot(notificationsOn: settings.notifications, appForeground: shown.appForeground, driving: driving)) {
      unawaited(speech.speak(spokenText(spot, nextName), maxQueued: _course?.spots.length));
    }
  }

  /// 읽을 문구: 지점(묶음은 대표)의 등록 문구(토스트 문구). 설명 본문은 읽지 않는다 (plan.md 170줄).
  /// 등록 문구가 비어 있으면 지점 이름. 목적지가 넘어갔으면 '다음 목적지는 ○○입니다'를 한 번 붙인다 (한 문구로 읽어
  /// 다른 지점 문구가 사이에 끼지 않게).
  /// 앱이 앞에 있고 주행 중이라 토스트와 함께 읽을 때도 붙인다 (리더 결정 2026-12-14: 운전자는 길 안내 패널을 볼 수
  /// 없다). 시스템 알림 본문의 '다음 목적지' 줄은 토스트로 나가면 붙지 않는다 (위 showSpot nextDestination).
  static String spokenText(BundleSpot? spot, String? nextName) {
    final base = spot == null ? '등록 지점' : (spot.summary.trim().isNotEmpty ? spot.summary.trim() : spot.name);
    return nextName == null ? base : '$base. 다음 목적지는 $nextName입니다.';
  }

  BundleSpot? _spot(String id) {
    for (final s in _course?.spots ?? const <BundleSpot>[]) {
      if (s.id == id) return s;
    }
    return null;
  }

  static DateTime _at(double t) => DateTime.fromMillisecondsSinceEpoch((t * 1000).round(), isUtc: true);

  void _sendDebugFrame() {
    final f = onDebugFrame;
    if (f == null) return;
    final s = _lastSample;
    SkipReason? skipped;
    for (final e in _lastEvents) {
      if (e is SampleSkipped) skipped = e.reason;
    }
    try {
      f(DebugFrame(
        mode: _stopRequested ? TrackingMode.stopped : TrackingMode.high,
        accuracyM: s?.accuracyM,
        sensorSpeedMps: s?.speedMps,
        skipped: skipped,
        precise: s?.precise ?? true,
        judge: _judge?.snapshot(),
        speech: speech.status,
      ));
    } on Object {
      // 디버그 표시 실패가 판정을 막지 않게 한다. 남기지 않는다 (예외 문구에 값이 섞일 수 있다).
    }
  }

  /// 투어 구역 이탈 판단. 구역 안을 한 번 본 뒤 구역 밖 위치가 오면 중지한다.
  /// 지오펜스가 실제보다 일찍 울려 첫 위치가 구역 밖일 수 있어, 안을 보기 전에는 멈추지 않는다
  /// (그때는 OS의 구역 이탈 알림으로 멈춘다). 정확도 컷을 넘는 위치와 대략적 위치는 쓰지 않는다.
  String? _checkZoneExit(LocationSample s, double? dist) {
    final z = _zone;
    if (z == null || dist == null || !s.precise) return null;
    if (s.accuracyM > rules.profile(_course?.roadProfile).accuracyCutM) return null;
    final inside = dist <= z.radiusM;
    _lastInside = inside;
    if (inside) {
      _seenInside = true;
      return null;
    }
    if (_seenInside) return 'zone_exit';
    return _restarted ? 'restart_outside' : null;
  }

  /// 위치 서비스 중지 요청. cause가 있으면(onWake에서 정한 경우) 깨우기 기록에 따로 남긴다.
  /// 위치로 정한 경우는 _logLocation이 그 위치 항목에 남긴다.
  Future<void> _requestStop(String note, {WakeCause? cause}) async {
    if (_stopRequested) return;
    _stopRequested = true;
    // 이 엔진은 더 판정하지 않는다. 요청 포트를 닫아 화면이 바로 직접 쓰게 한다 (답 없는 포트에 기다리지 않게).
    requests?.stop();
    _sendDebugFrame();
    // 읽던 음성을 멈춰 오디오 포커스(Android)·세션(iOS)을 돌려준다. 위치 서비스를 멈추면 엔진이 바로 없어진다.
    // 던지지 않고 시간 제한 안에 돌아온다 (SpeechPolicy.stopTimeout).
    await speech.stop();
    // 중지 요청 전에 남긴다 (요청 뒤에는 엔진이 바로 없어질 수 있다).
    if (cause != null) await _addLog(WakeLogEntry(at: _now(), cause: cause, note: 'stop_requested:$note'));
    await host.stopLocationService();
  }

  /// 디버그 기록 한 줄. 기록 실패나 멈춤이 판정과 중지 요청을 막지 않게 한다.
  Future<void> _addLog(WakeLogEntry e) async {
    try {
      await wakeLog?.add(e).timeout(DebugLogPolicy.wakeLogAddTimeout);
    } on Object {
      // 남기지 않는다 (예외 문구에 값이 섞일 수 있다).
    }
  }

  Future<void> _logLocation(LocationSample s, double? dist, List<JudgeEvent> events, String? stopNote) async {
    if (wakeLog == null) return;
    final interesting = [
      for (final e in events)
        if (!e.isDiagnostic || e is ZoneStateChanged || e is SignalGap) _eventName(e),
    ];
    final due = _lastLoggedT == null || s.t - _lastLoggedT! >= debugLocationLogEveryS;
    if (_loggedFirstLocation && interesting.isEmpty && stopNote == null && !due) return;
    _loggedFirstLocation = true;
    _lastLoggedT = s.t;
    final logged = interesting.isEmpty ? events : [for (final e in events) if (!e.isDiagnostic || e is ZoneStateChanged || e is SignalGap) e];
    await _addLog(WakeLogEntry(
      at: _now(),
      cause: WakeCause.location,
      accuracyM: s.accuracyM,
      speedMps: s.speedMps,
      zoneDistanceM: dist,
      precise: s.precise,
      events: interesting.isEmpty ? [for (final e in events) _eventName(e)] : interesting,
      spots: [for (final e in logged) ?_spotEvent(e)],
      note: stopNote != null ? 'stop_requested:$stopNote' : (_zoneFromOs ? null : 'zone_from_course'),
    ));
  }

  /// 지점 이벤트의 지점 번호와 거리 (M6 D4, 디버그 기록 전용). 좌표는 넣지 않는다.
  WakeSpotEvent? _spotEvent(JudgeEvent e) {
    final (ids, dist) = switch (e) {
      SpotShown(:final spotIds, :final distanceM) => (spotIds, distanceM),
      ZoneStateChanged(:final spotIds, :final distanceM) => (spotIds, distanceM),
      ShowSuppressed(:final spotIds) => (spotIds, null),
      _ => (null, null),
    };
    if (ids == null) return null;
    final codes = {for (final sp in _course?.spots ?? const <BundleSpot>[]) sp.id: sp.code};
    return WakeSpotEvent(event: _eventName(e), codes: [for (final id in ids) codes[id] ?? '?'], distanceM: dist);
  }

  static String _eventName(JudgeEvent e) => switch (e) {
        SpotShown(:final kind) => 'SpotShown(${kind.name})',
        DestinationChanged() => 'DestinationChanged',
        PreciseLocationRequired() => 'PreciseLocationRequired',
        PreciseLocationRestored() => 'PreciseLocationRestored',
        SignalGap() => 'SignalGap',
        SampleSkipped(:final reason) => 'SampleSkipped(${reason.name})',
        ZoneStateChanged(:final to) => 'ZoneStateChanged(${to.name})',
        ShowSuppressed() => 'ShowSuppressed',
      };
}

/// 저장소 → JudgeSetup. 헤드리스 엔진이 몇 번 다시 떠도 같은 투어면 같은 기준으로 판정하게 한다.
///   lastShownAt: 지점별 마지막 표시 시각 (위치 입력 t와 같은 epoch 초)
///   destinationSpotId: 길 안내 목적지
///   sessionStartT: 코스를 켠 시각. 이 시각 뒤에 표시한 지점은 이번 투어에서 이미 표시한 것으로 보고 목적지 후보에서 뺀다.
///                  지난 투어(켠 시각 전)의 표시 시각은 재알림 대기에만 쓰이고 목적지 고르기에는 쓰이지 않는다.
Future<JudgeSetup> judgeSetupFromStore(LocalStore store, Rules rules, JudgeCourse course) async {
  final lastShown = await store.loadLastShown();
  final startedAt = await store.loadCourseStartedAt();
  return JudgeSetup(
    rules: rules,
    course: course,
    lastShownAt: {for (final e in lastShown.entries) e.key: e.value.millisecondsSinceEpoch / 1000},
    destinationSpotId: await store.loadDestination(),
    sessionStartT: startedAt == null ? null : startedAt.millisecondsSinceEpoch / 1000,
  );
}

/// 부팅·앱 업데이트 재등록 결과.
class BootReregistration {
  const BootReregistration({this.zone, required this.note, required this.retry});

  /// 등록한 구역. 등록하지 않았으면 null.
  final TourZone? zone;

  /// 깨우기 기록 메모 (zone_registered, no_active_course, zone_failed:<코드>, store_failed:<타입>). 좌표 없음.
  final String note;

  /// 일시적 실패라 네이티브가 조금 뒤 다시 시도해야 하는지.
  final bool retry;
}

/// 부팅 완료(Android BOOT_COMPLETED)·앱 업데이트(MY_PACKAGE_REPLACED) 뒤 켠 코스의 구역을 다시 등록한다.
/// 구역은 저장된 bundle과 켠 코스 id에서 앱과 같은 함수(tourZoneForCourse)와 같은 rules로 다시 계산한다
/// (구역 좌표를 따로 저장하지 않는다). 위치 추적은 시작하지 않는다.
///
/// 다시 시도(retry):
///   - 켠 코스가 없다(앱 데이터 삭제 포함): 할 일 없음. 다시 하지 않는다.
///   - 권한이 없다(registerZone 'permission'): 사용자가 고쳐야 한다. 다시 하지 않는다 (앱을 켜면 권한 화면이 안내한다).
///   - 그 밖의 등록 실패(Play 서비스 준비 전 GEOFENCE_NOT_AVAILABLE 등)와 저장소 읽기 실패: 다시 한다.
Future<BootReregistration> reregisterZoneAfterBoot({
  required LocalStore store,
  required Rules rules,
  required BackgroundHost host,
  WakeCause cause = WakeCause.boot,
  WakeLog? wakeLog,
  DateTime Function() now = DateTime.now,
}) async {
  BootReregistration r;
  try {
    final bundle = await store.loadBundle();
    final g = bundle?.group(await store.loadActiveCourseId());
    final zone = g == null ? null : tourZoneForCourse(judgeCourseFromGroup(g), rules);
    if (zone == null) {
      r = const BootReregistration(note: 'no_active_course', retry: false);
    } else {
      try {
        await host.registerZone(zone);
        r = BootReregistration(zone: zone, note: 'zone_registered', retry: false);
      } on PlatformException catch (e) {
        r = BootReregistration(note: 'zone_failed:${e.code}', retry: e.code != 'permission');
      } on Object catch (e) {
        r = BootReregistration(note: 'zone_failed:${e.runtimeType}', retry: true);
      }
    }
  } on Object catch (e) {
    // 예외 메시지에는 저장된 값이 섞일 수 있어 타입만 남긴다.
    r = BootReregistration(note: 'store_failed:${e.runtimeType}', retry: true);
  }
  try {
    await wakeLog?.add(WakeLogEntry(at: now(), cause: cause, note: r.note));
  } on Object {
    // 디버그 기록 실패가 재등록 결과를 바꾸지 않게 한다.
  }
  return r;
}
