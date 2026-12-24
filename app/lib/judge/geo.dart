// 거리 계산. 기획서 '근접 판정 로직'의 하버사인 공식.
import 'dart:math' as math;

/// 지구 반지름(m). 판정 상수가 아니라 하버사인 공식의 물리 상수다.
const double earthRadiusM = 6371000;

double _rad(double deg) => deg * math.pi / 180;

/// 두 WGS84 좌표 사이 거리(m).
double haversineM(double lat1, double lng1, double lat2, double lng2) {
  final dPhi = _rad(lat2 - lat1);
  final dLambda = _rad(lng2 - lng1);
  final a = math.pow(math.sin(dPhi / 2), 2) +
      math.cos(_rad(lat1)) * math.cos(_rad(lat2)) * math.pow(math.sin(dLambda / 2), 2);
  return 2 * earthRadiusM * math.asin(math.sqrt(a.clamp(0, 1)));
}

/// 기준점 둘레의 평면 근사(동쪽 x, 북쪽 y, 단위 m). 위치 필터 안에서만 쓴다.
/// 투어 구역(수 km) 안에서는 하버사인과 차이가 1m 미만이다.
class LocalFrame {
  LocalFrame(this.originLat, this.originLng)
      : _mPerDegLat = earthRadiusM * math.pi / 180,
        _mPerDegLng = earthRadiusM * math.pi / 180 * math.cos(_rad(originLat));

  final double originLat;
  final double originLng;
  final double _mPerDegLat;
  final double _mPerDegLng;

  (double x, double y) toXY(double lat, double lng) =>
      ((lng - originLng) * _mPerDegLng, (lat - originLat) * _mPerDegLat);

  (double lat, double lng) toLatLng(double x, double y) =>
      (originLat + y / _mPerDegLat, originLng + x / _mPerDegLng);
}
