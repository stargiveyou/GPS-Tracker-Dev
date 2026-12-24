// 합성 위치 열 만들기 (판정 단위 테스트용). Husky가 쓰는 docs/scenarios/ 시나리오를 대신하지 않는다.
//
// 좌표는 예제 코스 지점 9를 원점으로 한 평면(동쪽 x, 북쪽 y, m)에서 경로를 그리고 위경도로 바꾼다.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:proximity_guide/data/bundle.dart';
import 'package:proximity_guide/judge/from_bundle.dart';
import 'package:proximity_guide/judge/geo.dart';
import 'package:proximity_guide/judge/models.dart';
import 'package:proximity_guide/judge/rules.dart';

final Rules rules = Rules.parse(File('assets/rules.json').readAsStringSync());

final Bundle exampleBundle = Bundle.fromJson(
  jsonDecode(File('test/fixtures/hongseong_bundle.json').readAsStringSync()) as Map<String, dynamic>,
);

/// 예제 코스 (national, 7곳, 6-2·5 묶음).
final JudgeCourse exampleCourse = judgeCourseFromGroup(exampleBundle.groups.single);

JudgeCourse courseWithProfile(String profile) =>
    JudgeCourse(id: exampleCourse.id, roadProfile: profile, spots: exampleCourse.spots);

JudgeSpot spot(String code) => exampleCourse.spots.firstWhere((s) => s.code == code);
String id(String code) => spot(code).id;

final LocalFrame frame = LocalFrame(spot('9').lat, spot('9').lng);

/// 지점 위치 (평면 m).
(double, double) xy(String code) => frame.toXY(spot(code).lat, spot(code).lng);

double kmh(double v) => v / 3.6;

/// 경로를 따라 일정한 속도로 1초마다(dt) 위치를 낸다.
class PathBuilder {
  PathBuilder({this.t = 0, this.dt = 1, this.accuracy = 5, this.noiseM = 0, int seed = 1})
      : _rand = math.Random(seed);

  double t;
  final double dt;
  double accuracy;

  /// 위치에 더할 가우스 잡음의 표준편차(m). 0이면 잡음 없음.
  final double noiseM;
  final math.Random _rand;

  double _gauss() {
    // Box-Muller
    final u1 = 1 - _rand.nextDouble(), u2 = _rand.nextDouble();
    return math.sqrt(-2 * math.log(u1)) * math.cos(2 * math.pi * u2);
  }
  final List<LocationSample> samples = [];
  (double, double)? _at;

  PathBuilder start(double x, double y) {
    _at = (x, y);
    return this;
  }

  PathBuilder startAt(String code, {double dx = 0, double dy = 0}) {
    final (x, y) = xy(code);
    return start(x + dx, y + dy);
  }

  /// 지금 위치에서 (x, y)까지 speed(m/s)로 간다. 끝점까지 포함한다.
  PathBuilder driveTo(double x, double y, double speed) {
    final (x0, y0) = _at!;
    final dist = math.sqrt(math.pow(x - x0, 2) + math.pow(y - y0, 2));
    final heading = (math.atan2(x - x0, y - y0) * 180 / math.pi + 360) % 360;
    // 부동소수 오차로 한 걸음이 더 생기지 않게 아주 작은 값을 뺀다.
    final steps = math.max(1, (dist / (speed * dt) - 1e-9).ceil());
    for (var i = 1; i <= steps; i++) {
      final f = i / steps;
      _emit(x0 + (x - x0) * f, y0 + (y - y0) * f, speed, heading);
    }
    _at = (x, y);
    return this;
  }

  PathBuilder driveToSpot(String code, double speed, {double dx = 0, double dy = 0}) {
    final (x, y) = xy(code);
    return driveTo(x + dx, y + dy, speed);
  }

  /// 제자리에서 n초 동안 위치를 낸다. jitter(i)로 위치를 흔들 수 있다.
  PathBuilder stay(int seconds, {(double, double) Function(int i)? jitter}) {
    final (x0, y0) = _at!;
    for (var i = 0; i < seconds; i++) {
      final (jx, jy) = jitter?.call(i) ?? (0, 0);
      _emit(x0 + jx, y0 + jy, 0, null);
    }
    return this;
  }

  /// 신호 끊김: 위치 없이 시간만 흐른다.
  PathBuilder gap(double seconds) {
    t += seconds - dt;
    return this;
  }

  void _emit(double x, double y, double speed, double? heading, {bool precise = true}) {
    t += dt;
    final (lat, lng) = frame.toLatLng(x + noiseM * _gauss(), y + noiseM * _gauss());
    samples.add(LocationSample(
      t: t,
      lat: lat,
      lng: lng,
      accuracyM: accuracy,
      speedMps: speed,
      headingDeg: heading,
      precise: precise,
    ));
  }
}

List<SpotShown> shows(List<JudgeEvent> e) => e.whereType<SpotShown>().toList();
List<DestinationChanged> destChanges(List<JudgeEvent> e) => e.whereType<DestinationChanged>().toList();

/// 표시된 지점 번호 (묶음은 '6-2·5'처럼 가까운 순).
List<String> shownCodes(List<JudgeEvent> e) => [
      for (final s in shows(e))
        s.spotIds.map((i) => exampleCourse.spots.firstWhere((x) => x.id == i).code).join('·'),
    ];

String? codeOf(String? spotId) =>
    spotId == null ? null : exampleCourse.spots.firstWhere((x) => x.id == spotId).code;
