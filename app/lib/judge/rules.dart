// 판정 상수. contracts/rules.json(사본: assets/rules.json)을 읽어 만든다.
// 이 파일과 판정 모듈에는 판정 숫자를 직접 적지 않는다.
//
// 순수 Dart (Flutter 의존 없음). 앱은 rootBundle로, 도구와 테스트는 dart:io로
// JSON 문자열을 읽어 Rules.parse에 넘긴다.
import 'dart:convert';

class RoadProfile {
  const RoadProfile({
    required this.key,
    required this.label,
    required this.enterRadiusM,
    required this.speedFactorS,
    required this.accuracyCutM,
  });

  final String key;
  final String label;

  /// 기본 진입 반경(m). 지점.enter_radius가 없을 때 쓴다.
  final double enterRadiusM;

  /// 속도 계수(초). 진입 반경 후보 = 속도(m/s) × 계수.
  final double speedFactorS;

  /// 정확도 컷(m). accuracy가 이보다 크면 판정에 쓰지 않는다.
  final double accuracyCutM;

  factory RoadProfile.fromJson(String key, Map<String, dynamic> j) => RoadProfile(
        key: key,
        label: _str(j, 'label'),
        enterRadiusM: _num(j, 'enter_radius_m'),
        speedFactorS: _num(j, 'speed_factor_s'),
        accuracyCutM: _num(j, 'accuracy_cut_m'),
      );
}

class Rules {
  const Rules({
    required this.roadProfiles,
    required this.defaultRoadProfile,
    required this.exitRadiusRatio,
    required this.enterConfirmCount,
    required this.renotifyWaitS,
    required this.drivingSpeedKmh,
    required this.signalGapS,
    required this.signalGapSkipCount,
    required this.enterRadiusMinM,
    required this.enterRadiusMaxM,
    required this.tourZoneMarginM,
  });

  final Map<String, RoadProfile> roadProfiles;
  final String defaultRoadProfile;
  final double exitRadiusRatio;
  final int enterConfirmCount;
  final double renotifyWaitS;
  final double drivingSpeedKmh;
  final double signalGapS;
  final int signalGapSkipCount;
  final double enterRadiusMinM;
  final double enterRadiusMaxM;
  final double tourZoneMarginM;

  /// 주행 판정 속도(m/s). km/h → m/s 단위 변환만 한다.
  double get drivingSpeedMps => drivingSpeedKmh / 3.6;

  /// 코스의 road_profile 프리셋. 모르는 값이면 기본 프리셋을 쓴다.
  RoadProfile profile(String? key) =>
      roadProfiles[key] ?? roadProfiles[defaultRoadProfile]!;

  static Rules parse(String jsonText) =>
      Rules.fromJson(jsonDecode(jsonText) as Map<String, dynamic>);

  factory Rules.fromJson(Map<String, dynamic> j) {
    final profilesJson = j['road_profiles'];
    if (profilesJson is! Map<String, dynamic> || profilesJson.isEmpty) {
      throw const FormatException('rules.json: road_profiles가 없습니다');
    }
    final profiles = <String, RoadProfile>{
      for (final e in profilesJson.entries)
        e.key: RoadProfile.fromJson(e.key, e.value as Map<String, dynamic>),
    };
    final def = _str(j, 'default_road_profile');
    if (!profiles.containsKey(def)) {
      throw FormatException('rules.json: default_road_profile "$def"가 road_profiles에 없습니다');
    }
    final range = j['enter_radius_range_m'];
    if (range is! Map<String, dynamic>) {
      throw const FormatException('rules.json: enter_radius_range_m가 없습니다');
    }
    return Rules(
      roadProfiles: Map.unmodifiable(profiles),
      defaultRoadProfile: def,
      exitRadiusRatio: _num(j, 'exit_radius_ratio'),
      enterConfirmCount: _int(j, 'enter_confirm_count'),
      renotifyWaitS: _num(j, 'renotify_wait_s'),
      drivingSpeedKmh: _num(j, 'driving_speed_kmh'),
      signalGapS: _num(j, 'signal_gap_s'),
      signalGapSkipCount: _int(j, 'signal_gap_skip_count'),
      enterRadiusMinM: _num(range, 'min'),
      enterRadiusMaxM: _num(range, 'max'),
      tourZoneMarginM: _num(j, 'tour_zone_margin_m'),
    );
  }
}

double _num(Map<String, dynamic> j, String key) {
  final v = j[key];
  if (v is num) return v.toDouble();
  throw FormatException('rules.json: 숫자 "$key"가 없습니다');
}

int _int(Map<String, dynamic> j, String key) {
  final v = j[key];
  if (v is int) return v;
  throw FormatException('rules.json: 정수 "$key"가 없습니다');
}

String _str(Map<String, dynamic> j, String key) {
  final v = j[key];
  if (v is String) return v;
  throw FormatException('rules.json: 문자열 "$key"가 없습니다');
}
