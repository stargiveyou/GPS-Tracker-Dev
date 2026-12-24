// 위치 필터: 정확도 가중 칼만 필터 (기획서 '기술 보완 사항' 3번).
//
// 최근 3개 평균은 차가 빠를수록 위치를 뒤로 끌어 늦게 알린다. 여기서는 등속 모델
// (위치, 속도) 칼만 필터를 동·북 두 축에 따로 돌린다.
// - 위치 측정의 분산 = accuracy². 정확도가 나쁜 값일수록 적게 반영된다.
// - 속도·진행 방향이 있으면 속도도 측정으로 넣어, 주행 중 위치가 뒤처지지 않게 한다.
//
// 아래 매개변수는 contracts/rules.md의 판정 상수가 아니다. 진입·이탈 반경, 확정 횟수처럼
// '언제 알릴지'를 정하는 값이 아니라, GPS 센서와 차의 움직임을 모델링하는 값이다.
// 정확한 위치(accuracy 수 m)에서는 필터 결과가 측정값과 거의 같아 판정 결과에 거의
// 영향을 주지 않는다. 현장 로그(M5)로 조정이 필요해지면 그때 rules.json으로 옮길지
// 리더와 정한다.
import 'dart:math' as math;

import 'geo.dart';

class FilterParams {
  const FilterParams({
    this.accelStdMps2 = 3.0,
    this.speedStdMps = 1.0,
    this.initialSpeedStdMps = 30.0,
    this.minAccuracyM = 1.0,
  });

  /// 등속 모델에서 벗어나는 가속의 표준편차(m/s²). 승용차의 보통 가감속 수준.
  final double accelStdMps2;

  /// GPS 속도 측정(도플러)의 표준편차(m/s).
  final double speedStdMps;

  /// 속도를 모를 때 첫 위치의 속도 불확실성(m/s). 고속도로 속도보다 넉넉히 크게.
  final double initialSpeedStdMps;

  /// accuracy가 0이나 음수로 오는 기기를 막기 위한 하한(m).
  final double minAccuracyM;
}

/// 한 축(위치 p, 속도 v)의 칼만 상태.
class _Axis {
  _Axis(this.p, this.v, this.pp, this.vv) : pv = 0;
  double p, v; // 상태
  double pp, pv, vv; // 공분산 [[pp, pv], [pv, vv]]

  void predict(double dt, double q) {
    p += v * dt;
    final dt2 = dt * dt;
    pp += 2 * dt * pv + dt2 * vv + q * dt2 * dt2 / 4;
    pv += dt * vv + q * dt2 * dt / 2;
    vv += q * dt2;
  }

  void measurePos(double z, double r) {
    final s = pp + r;
    final kp = pp / s, kv = pv / s;
    final y = z - p;
    p += kp * y;
    v += kv * y;
    final npp = (1 - kp) * pp;
    final npv = (1 - kp) * pv;
    final nvv = vv - kv * pv;
    pp = npp;
    pv = npv;
    vv = nvv;
  }

  void measureVel(double z, double r) {
    final s = vv + r;
    final kp = pv / s, kv = vv / s;
    final y = z - v;
    p += kp * y;
    v += kv * y;
    final npp = pp - kp * pv;
    final npv = (1 - kv) * pv;
    final nvv = (1 - kv) * vv;
    pp = npp;
    pv = npv;
    vv = nvv;
  }
}

class FilteredPosition {
  const FilteredPosition(this.lat, this.lng, this.speedMps);
  final double lat;
  final double lng;

  /// 필터가 추정한 속력(m/s). 측정 속도가 없을 때만 판정에 쓴다.
  final double speedMps;
}

class PositionFilter {
  PositionFilter(this.frame, [this.params = const FilterParams()]);

  final LocalFrame frame;
  final FilterParams params;
  _Axis? _x, _y;
  double? _t;

  void reset() {
    _x = null;
    _y = null;
    _t = null;
  }

  FilteredPosition update({
    required double t,
    required double lat,
    required double lng,
    required double accuracyM,
    double? speedMps,
    double? headingDeg,
  }) {
    final (zx, zy) = frame.toXY(lat, lng);
    final acc = math.max(accuracyM, params.minAccuracyM);
    final r = acc * acc;
    final vel = _velocity(speedMps, headingDeg);
    final rv = params.speedStdMps * params.speedStdMps;

    if (_x == null || _t == null) {
      final v0 = params.initialSpeedStdMps * params.initialSpeedStdMps;
      _x = _Axis(zx, vel?.$1 ?? 0, r, vel != null ? rv : v0);
      _y = _Axis(zy, vel?.$2 ?? 0, r, vel != null ? rv : v0);
    } else {
      final dt = math.max(0.0, t - _t!);
      final q = params.accelStdMps2 * params.accelStdMps2;
      _x!.predict(dt, q);
      _y!.predict(dt, q);
      _x!.measurePos(zx, r);
      _y!.measurePos(zy, r);
      if (vel != null) {
        _x!.measureVel(vel.$1, rv);
        _y!.measureVel(vel.$2, rv);
      }
    }
    _t = t;
    final (flat, flng) = frame.toLatLng(_x!.p, _y!.p);
    final speed = math.sqrt(_x!.v * _x!.v + _y!.v * _y!.v);
    return FilteredPosition(flat, flng, speed);
  }

  /// 동·북 속도 성분. 속도가 0이면 방향 없이도 (0, 0)으로 쓸 수 있다.
  static (double, double)? _velocity(double? speed, double? heading) {
    if (speed == null || speed < 0) return null;
    if (speed == 0) return (0, 0);
    if (heading == null || heading < 0) return null;
    final h = heading * math.pi / 180;
    return (speed * math.sin(h), speed * math.cos(h));
  }
}
