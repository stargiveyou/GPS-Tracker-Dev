// 근접 판정. contracts/rules.md '판정 흐름'을 그대로 따른다. 순수 Dart.
//
//   위치 갱신(pos):
//       정확한 위치 권한이 아님 → 판정 중지, PreciseLocationRequired
//       마지막 위치 이후 signal_gap_s 넘게 끊김 → 상태 유지, 이번 위치 포함 signal_gap_skip_count개 제외
//       pos.accuracy > 코스 프리셋 정확도 컷 → 무시
//       p = 필터.갱신(pos)
//       각 지점(또는 묶음) 상태 전이 OUTSIDE → ENTERING → INSIDE(enter_confirm_count회 연속) → OUTSIDE(이탈 반경 밖)
//       INSIDE가 되고 재알림 대기가 지났으면 근접_표시
//   근접_표시: 속도 ≥ driving_speed_kmh면 headsUp, 아니면 toastAndPage.
//             표시한 지점이 길 안내 목적지면 다음 순서 중 아직 표시하지 않은 지점으로 넘긴다.
//
// 사용:
//   - 재생·테스트: runJudge(setup, samples) → 이벤트 목록
//   - 실제 앱(헤드리스 Dart): Judge(setup)를 만들고 위치가 올 때마다 update(sample)
//   - 디버그 오버레이(M3 B3): snapshot()은 지금 상태를 읽기만 한다. 판정 결과에 영향을 주지 않는다.
import 'dart:math' as math;

import 'geo.dart';
import 'models.dart';
import 'position_filter.dart';
import 'rules.dart';

class JudgeSetup {
  const JudgeSetup({
    required this.rules,
    required this.course,
    this.lastShownAt = const {},
    this.destinationSpotId,
    this.sessionStartT,
    this.filterParams = const FilterParams(),
  });

  final Rules rules;

  /// 켠 코스. null이면 켠 코스가 없는 것이고 이벤트를 내지 않는다.
  final JudgeCourse? course;

  /// 기기에 저장된 지점별 마지막 표시 시각 (spotId → t, 위치 입력과 같은 시간 기준).
  final Map<String, double> lastShownAt;

  /// 기기에 저장된 길 안내 목적지 (spotId). null이면 목적지 없음.
  final String? destinationSpotId;

  /// 이번 안내를 켠 시각. 목적지를 넘길 때 '이미 표시한 지점'을 고르는 기준이다.
  /// lastShownAt이 이 시각 이후인 지점은 이미 표시한 것으로 본다.
  /// null이면 이 Judge가 직접 표시한 지점만 이미 표시한 것으로 본다.
  final double? sessionStartT;

  final FilterParams filterParams;
}

/// 디버그 오버레이용 판정기 상태 (읽기 전용). 좌표는 담지 않는다 (거리와 반경만).
class JudgeSnapshot {
  const JudgeSnapshot({
    required this.t,
    required this.speedMps,
    required this.accuracyCutM,
    required this.enterConfirmCount,
    required this.renotifyWaitS,
    required this.precisePaused,
    required this.spots,
  });

  /// 마지막으로 받은 위치의 시각 (정확도 컷 등으로 판정에 쓰지 않은 위치 포함). 위치를 받은 적 없으면 null.
  final double? t;

  /// 마지막으로 판정에 쓴 위치의 속도(m/s, 센서 값이 없으면 필터 추정). 판정에 쓴 위치가 없으면 null.
  final double? speedMps;

  /// 켠 코스 도로 유형의 정확도 컷(m), 진입 확인 횟수, 재알림 대기(초). 판정기가 쓰는 rules 값 그대로.
  final double accuracyCutM;
  final int enterConfirmCount;
  final double renotifyWaitS;

  /// 정확한 위치 권한이 아니어서 판정을 멈춘 상태.
  final bool precisePaused;

  /// 켠 코스 지점별 (코스 순서).
  final List<SpotSnapshot> spots;
}

class SpotSnapshot {
  const SpotSnapshot({
    required this.spotId,
    required this.clusterKey,
    required this.distanceM,
    required this.enterRadiusM,
    required this.exitRadiusM,
    required this.state,
    required this.confirm,
    required this.cooldownLeftS,
  });

  final String spotId;
  final String? clusterKey;

  /// 마지막으로 판정에 쓴 (필터) 위치에서의 거리(m). 판정에 쓴 위치가 없으면 null.
  final double? distanceM;

  /// 마지막 판정 속도로 계산한 실효 진입 반경, 이탈 반경(m). 판정과 같은 식 (_radii).
  final double enterRadiusM;
  final double exitRadiusM;

  /// 이 지점이 속한 판정 단위(지점 또는 cluster_key 묶음)의 상태와 확인 수.
  final ZoneState state;
  final int confirm;

  /// 재알림 대기 남은 시간(초). 대기 중이 아니면 null.
  final double? cooldownLeftS;
}

class _Zone {
  _Zone(this.spots);
  final List<JudgeSpot> spots; // 코스 순서
  ZoneState state = ZoneState.outside;
  int confirm = 0;

  List<String> get ids => [for (final s in spots) s.id];
  String? get clusterKey => spots.first.clusterKey;
}

class Judge {
  Judge(JudgeSetup setup)
      : rules = setup.rules,
        course = setup.course,
        _lastShown = Map.of(setup.lastShownAt),
        destinationSpotId = setup.destinationSpotId,
        _sessionStartT = setup.sessionStartT {
    final c = course;
    if (c != null && c.spots.isNotEmpty) {
      _profile = rules.profile(c.roadProfile);
      _filter = PositionFilter(LocalFrame(c.spots.first.lat, c.spots.first.lng), setup.filterParams);
      final byCluster = <String, _Zone>{};
      for (final s in c.spots) {
        final key = s.clusterKey;
        if (key == null || key.isEmpty) {
          _zones.add(_Zone([s]));
        } else {
          final z = byCluster[key];
          if (z == null) {
            final nz = _Zone([s]);
            byCluster[key] = nz;
            _zones.add(nz);
          } else {
            z.spots.add(s);
          }
        }
      }
    }
  }

  final Rules rules;
  final JudgeCourse? course;
  late final RoadProfile _profile;
  PositionFilter? _filter;
  final List<_Zone> _zones = [];
  final Map<String, double> _lastShown;
  final Set<String> _shownInRun = {};
  final double? _sessionStartT;
  /// 지금 길 안내 목적지 (저장용). 사용자가 지점 목록에서 직접 고르면 바꿔 넣는다.
  String? destinationSpotId;

  double? _lastT;
  int _skipLeft = 0;
  bool _paused = false;

  // snapshot()용: 마지막으로 판정에 쓴 필터 위치와 속도. 판정은 이 값을 읽지 않는다.
  FilteredPosition? _lastP;
  double? _lastSpeed;

  /// 지점별 마지막 표시 시각 (저장용).
  Map<String, double> get lastShownAt => Map.unmodifiable(_lastShown);

  bool get _active => _filter != null;

  List<JudgeEvent> update(LocationSample pos) {
    final out = <JudgeEvent>[];
    if (!_active) return out; // 켠 코스가 없거나 지점이 없다.

    // 1. 정확한 위치 권한
    if (!pos.precise) {
      if (!_paused) {
        _paused = true;
        out.add(PreciseLocationRequired(pos.t));
      }
      return out;
    }
    if (_paused) {
      _paused = false;
      out.add(PreciseLocationRestored(pos.t));
    }

    // 2. 신호 끊김: 상태는 그대로 두고(이탈로 보지 않음) 돌아온 위치 몇 개를 뺀다.
    final last = _lastT;
    _lastT = pos.t;
    if (last != null && pos.t - last > rules.signalGapS) {
      out.add(SignalGap(t: pos.t, gapS: pos.t - last));
      _skipLeft = rules.signalGapSkipCount;
      _filter!.reset(); // 끊기기 전 추정은 믿을 수 없다. 제외 구간 뒤 첫 위치로 다시 시작한다.
    }
    if (_skipLeft > 0) {
      _skipLeft--;
      out.add(SampleSkipped(t: pos.t, reason: SkipReason.afterSignalGap));
      return out;
    }

    // 3. 정확도 컷
    if (pos.accuracyM > _profile.accuracyCutM) {
      out.add(SampleSkipped(t: pos.t, reason: SkipReason.poorAccuracy));
      return out;
    }

    // 4. 필터
    final p = _filter!.update(
      t: pos.t,
      lat: pos.lat,
      lng: pos.lng,
      accuracyM: pos.accuracyM,
      speedMps: pos.speedMps,
      headingDeg: pos.headingDeg,
    );
    final speed = (pos.speedMps != null && pos.speedMps! >= 0) ? pos.speedMps! : p.speedMps;
    _lastP = p;
    _lastSpeed = speed;

    // 5. 지점·묶음 상태 전이
    final entered = <(_Zone, double)>[];
    for (final z in _zones) {
      var inEnter = false;
      var inExit = false;
      var nearest = double.infinity;
      for (final s in z.spots) {
        final d = haversineM(p.lat, p.lng, s.lat, s.lng);
        nearest = math.min(nearest, d);
        final (rEnter, rExit) = _radii(s, speed);
        if (d < rEnter) inEnter = true;
        if (d <= rExit) inExit = true;
      }
      final from = z.state;
      switch (z.state) {
        case ZoneState.outside:
          if (inEnter) {
            z.confirm = 1;
            z.state = z.confirm >= rules.enterConfirmCount ? ZoneState.inside : ZoneState.entering;
          }
        case ZoneState.entering:
          if (inEnter) {
            z.confirm++;
            if (z.confirm >= rules.enterConfirmCount) z.state = ZoneState.inside;
          } else {
            z.state = ZoneState.outside;
            z.confirm = 0;
          }
        case ZoneState.inside:
          if (!inExit) {
            z.state = ZoneState.outside;
            z.confirm = 0;
          }
      }
      if (from != z.state) {
        out.add(ZoneStateChanged(t: pos.t, spotIds: z.ids, from: from, to: z.state, distanceM: nearest));
        if (z.state == ZoneState.inside) entered.add((z, nearest));
      }
    }

    // 6. 근접 표시 (같은 위치에서 여러 곳이 동시에 들어오면 가까운 곳부터)
    entered.sort((a, b) => a.$2.compareTo(b.$2));
    for (final (z, _) in entered) {
      _show(z, pos.t, p, speed, out);
    }
    return out;
  }

  /// 지점의 실효 진입 반경과 이탈 반경 (m). 판정과 snapshot()이 같은 식을 쓴다.
  (double, double) _radii(JudgeSpot s, double speed) {
    final rEnter = math.max(s.enterRadiusM ?? _profile.enterRadiusM, speed * _profile.speedFactorS);
    // 지점 이탈 반경이 속도로 늘어난 진입 반경보다 작으면 경계에서 반복될 수 있어 진입 반경 아래로는 내리지 않는다.
    final rExit = math.max(s.exitRadiusM ?? rEnter * rules.exitRadiusRatio, rEnter);
    return (rEnter, rExit);
  }

  /// 지금 판정기 상태 (디버그 오버레이용). 읽기만 하고 아무것도 바꾸지 않는다. 켠 코스가 없으면 null.
  JudgeSnapshot? snapshot() {
    if (!_active) return null;
    final p = _lastP, t = _lastT;
    final speed = _lastSpeed ?? 0;
    return JudgeSnapshot(
      t: t,
      speedMps: _lastSpeed,
      accuracyCutM: _profile.accuracyCutM,
      enterConfirmCount: rules.enterConfirmCount,
      renotifyWaitS: rules.renotifyWaitS,
      precisePaused: _paused,
      spots: [
        for (final z in _zones)
          for (final s in z.spots)
            () {
              final (rEnter, rExit) = _radii(s, speed);
              double? last;
              for (final id in z.ids) {
                final v = _lastShown[id];
                if (v != null && (last == null || v > last)) last = v;
              }
              final left = (t == null || last == null) ? null : rules.renotifyWaitS - (t - last);
              return SpotSnapshot(
                spotId: s.id,
                clusterKey: z.clusterKey,
                distanceM: p == null ? null : haversineM(p.lat, p.lng, s.lat, s.lng),
                enterRadiusM: rEnter,
                exitRadiusM: rExit,
                state: z.state,
                confirm: z.confirm,
                cooldownLeftS: left != null && left > 0 ? left : null,
              );
            }(),
      ]..sort((a, b) => _order[a.spotId]!.compareTo(_order[b.spotId]!)),
    );
  }

  late final Map<String, int> _order = {for (final (i, s) in course!.spots.indexed) s.id: i};

  void _show(_Zone z, double t, FilteredPosition p, double speed, List<JudgeEvent> out) {
    double? last;
    for (final id in z.ids) {
      final v = _lastShown[id];
      if (v != null && (last == null || v > last)) last = v;
    }
    if (last != null && t - last < rules.renotifyWaitS) {
      out.add(ShowSuppressed(t: t, spotIds: z.ids, waitLeftS: rules.renotifyWaitS - (t - last)));
      return;
    }

    // 묶음 안에서는 지금 더 가까운 지점을 먼저 보여 준다.
    final withDist = [
      for (final s in z.spots) (s, haversineM(p.lat, p.lng, s.lat, s.lng)),
    ]..sort((a, b) => a.$2.compareTo(b.$2));
    final kind = speed >= rules.drivingSpeedMps ? ShowKind.headsUp : ShowKind.toastAndPage;
    out.add(SpotShown(
      t: t,
      spotIds: [for (final e in withDist) e.$1.id],
      kind: kind,
      speedMps: speed,
      distanceM: withDist.first.$2,
      clusterKey: z.clusterKey,
    ));
    for (final id in z.ids) {
      _lastShown[id] = t;
      _shownInRun.add(id);
    }

    final dest = destinationSpotId;
    if (dest != null && z.ids.contains(dest)) {
      final next = _nextDestination(z, dest);
      destinationSpotId = next;
      out.add(DestinationChanged(t: t, fromSpotId: dest, toSpotId: next));
    }
  }

  bool _alreadyShown(String id) {
    if (_shownInRun.contains(id)) return true;
    final start = _sessionStartT;
    final last = _lastShown[id];
    return start != null && last != null && last >= start;
  }

  /// contracts/rules.md '해석' 길 안내 목적지 넘기기: 코스 순서에서 목적지 다음 지점 중 이번 투어에 아직 표시하지 않은
  /// 첫 지점. 방금 표시한 묶음의 멤버는 한 지점처럼 건너뛴다 (멤버가 순서상 떨어져 있어도 그 사이 지점은 건너뛰지 않는다).
  /// 남은 지점이 없으면 null (비움). 앞쪽 지점으로 되돌아가지 않는다.
  String? _nextDestination(_Zone z, String dest) {
    final spots = course!.spots;
    final destIndex = spots.indexWhere((s) => s.id == dest);
    for (var i = destIndex + 1; i < spots.length; i++) {
      final s = spots[i];
      if (z.ids.contains(s.id)) continue;
      if (!_alreadyShown(s.id)) return s.id;
    }
    return null;
  }
}

/// 위치 입력 목록 → 이벤트 목록. 같은 입력이면 항상 같은 결과를 낸다 (로그 재생 테스트용).
List<JudgeEvent> runJudge(JudgeSetup setup, Iterable<LocationSample> samples) {
  final judge = Judge(setup);
  return [for (final s in samples) ...judge.update(s)];
}
