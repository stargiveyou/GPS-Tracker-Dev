// 판정 모듈의 입력과 출력 타입. 순수 Dart.
//
// 이벤트에는 좌표를 넣지 않는다. 시각(t), 지점 id, 종류, 목적지 같은 값만 넣는다.

/// 위치 입력 하나. docs/scenarios/*.csv 한 줄과 같다 (t, lat, lng, accuracy, speed, heading).
class LocationSample {
  const LocationSample({
    required this.t,
    required this.lat,
    required this.lng,
    required this.accuracyM,
    this.speedMps,
    this.headingDeg,
    this.precise = true,
  });

  /// 초. 재생 시에는 로그 시작 기준, 실제 앱에서는 epoch 초. lastShownAt과 같은 기준을 쓴다.
  final double t;
  final double lat;
  final double lng;
  final double accuracyM;

  /// m/s. 모르면 null (필터 추정값을 쓴다).
  final double? speedMps;

  /// 도(북쪽 0, 시계 방향). 모르면 null.
  final double? headingDeg;

  /// 정확한 위치 권한으로 얻은 값인지. false면 판정을 멈춘다 (Android 12+ 대략적 위치, iOS 14+ 정확한 위치 꺼짐).
  final bool precise;
}

class JudgeSpot {
  const JudgeSpot({
    required this.id,
    required this.code,
    required this.lat,
    required this.lng,
    required this.sortOrder,
    this.enterRadiusM,
    this.exitRadiusM,
    this.clusterKey,
  });

  final String id;

  /// 사람이 읽는 번호(예: 6-2). 재생 표에만 쓴다.
  final String code;
  final double lat;
  final double lng;
  final int sortOrder;

  /// null이면 코스 road_profile 프리셋.
  final double? enterRadiusM;

  /// null이면 진입 반경 × exit_radius_ratio.
  final double? exitRadiusM;

  /// 같은 값끼리 하나의 묶음 구역으로 판정하고 한 번만 알린다.
  final String? clusterKey;
}

/// 켠 코스 하나. spots는 공개(active) 지점 전부.
class JudgeCourse {
  JudgeCourse({required this.id, required this.roadProfile, required List<JudgeSpot> spots})
      : spots = List.unmodifiable([...spots]..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)));

  final String id;
  final String roadProfile;

  /// sort_order 순서 (길 안내 순서).
  final List<JudgeSpot> spots;

  /// 코스를 켤 때의 첫 길 안내 목적지 (순서상 첫 지점).
  String? get firstSpotId => spots.isEmpty ? null : spots.first.id;
}

enum ShowKind {
  /// 주행 중(driving_speed_kmh 이상): 헤드업 알림 + 음성. 설명 페이지를 자동으로 열지 않는다.
  headsUp,

  /// 정지·저속: 토스트(앱이 뒤에 있으면 로컬 알림) + 설명 페이지.
  toastAndPage,
}

enum SkipReason {
  /// 신호 끊김 뒤 다음 위치 signal_gap_skip_count개.
  afterSignalGap,

  /// accuracy가 프리셋 정확도 컷보다 나쁨.
  poorAccuracy,
}

enum ZoneState { outside, entering, inside }

sealed class JudgeEvent {
  const JudgeEvent(this.t);
  final double t;

  /// 재생 표와 디버그 화면에서만 보는 진단용 이벤트인지. 앱 동작(알림, 저장)은 진단용이 아닌 이벤트로만 한다.
  bool get isDiagnostic => false;
}

/// 정확한 위치 권한이 아니어서 판정을 멈췄다. 앱은 '정확한 위치 필요' 알림을 띄운다.
class PreciseLocationRequired extends JudgeEvent {
  const PreciseLocationRequired(super.t);
  @override
  String toString() => 'PreciseLocationRequired(t=$t)';
}

/// 정확한 위치가 돌아와 판정을 다시 시작했다.
class PreciseLocationRestored extends JudgeEvent {
  const PreciseLocationRestored(super.t);
  @override
  String toString() => 'PreciseLocationRestored(t=$t)';
}

/// 지점(또는 묶음) 표시. 앱은 kind에 따라 알림을 띄우고, spotIds 전부의 마지막 표시 시각을 t로 저장한다.
class SpotShown extends JudgeEvent {
  const SpotShown({
    required double t,
    required this.spotIds,
    required this.kind,
    required this.speedMps,
    required this.distanceM,
    this.clusterKey,
  }) : super(t);

  /// 보여 줄 지점들. 묶음이면 지금 더 가까운 지점이 먼저다. 단일 지점이면 하나.
  final List<String> spotIds;
  String get spotId => spotIds.first;
  final ShowKind kind;
  final String? clusterKey;

  /// 판정에 쓴 속도(m/s).
  final double speedMps;

  /// 첫 지점까지 필터 위치의 거리(m). 좌표가 아니라 거리만 남긴다.
  final double distanceM;

  @override
  String toString() =>
      'SpotShown(t=$t, spotIds=$spotIds, kind=${kind.name}, speed=${speedMps.toStringAsFixed(1)}m/s, d=${distanceM.toStringAsFixed(0)}m)';
}

/// 길 안내 목적지가 바뀌었다. toSpotId가 null이면 남은 목적지가 없다(비움).
class DestinationChanged extends JudgeEvent {
  const DestinationChanged({required double t, required this.fromSpotId, required this.toSpotId})
      : super(t);
  final String? fromSpotId;
  final String? toSpotId;
  @override
  String toString() => 'DestinationChanged(t=$t, $fromSpotId -> $toSpotId)';
}

// ---- 진단용 ------------------------------------------------------------------

class SignalGap extends JudgeEvent {
  const SignalGap({required double t, required this.gapS}) : super(t);
  final double gapS;
  @override
  bool get isDiagnostic => true;
  @override
  String toString() => 'SignalGap(t=$t, gap=${gapS.toStringAsFixed(1)}s)';
}

class SampleSkipped extends JudgeEvent {
  const SampleSkipped({required double t, required this.reason}) : super(t);
  final SkipReason reason;
  @override
  bool get isDiagnostic => true;
  @override
  String toString() => 'SampleSkipped(t=$t, ${reason.name})';
}

class ZoneStateChanged extends JudgeEvent {
  const ZoneStateChanged({
    required double t,
    required this.spotIds,
    required this.from,
    required this.to,
    required this.distanceM,
  }) : super(t);
  final List<String> spotIds;
  final ZoneState from;
  final ZoneState to;
  final double distanceM;
  @override
  bool get isDiagnostic => true;
  @override
  String toString() => 'ZoneStateChanged(t=$t, $spotIds, ${from.name} -> ${to.name})';
}

/// INSIDE가 됐지만 재알림 대기(renotify_wait_s) 안이라 표시하지 않았다.
class ShowSuppressed extends JudgeEvent {
  const ShowSuppressed({required double t, required this.spotIds, required this.waitLeftS})
      : super(t);
  final List<String> spotIds;
  final double waitLeftS;
  @override
  bool get isDiagnostic => true;
  @override
  String toString() => 'ShowSuppressed(t=$t, $spotIds, ${waitLeftS.toStringAsFixed(0)}s left)';
}
