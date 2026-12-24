// 투어 구역 (contracts/rules.md '투어 구역'): 지점 범위(경계 상자) 중앙, 반경 = 가장 먼 지점 거리 + tour_zone_margin_m.
// OS 지오펜스 하나로 등록한다. 관리자 웹 admin-web/src/lib/rules.ts tourZone()과 같은 계산이다.
//
// 순수 Dart. 구역 중심은 지점 좌표에서 나온 값이고 사용자 위치가 아니다. 그래도 저장하지 않는다
// (필요하면 bundle에서 다시 계산한다).
import 'dart:math' as math;

import '../judge/geo.dart';
import '../judge/models.dart';
import '../judge/rules.dart';

class TourZone {
  const TourZone({required this.lat, required this.lng, required this.radiusM});

  final double lat;
  final double lng;
  final double radiusM;

  /// 중심까지 거리(m).
  double distanceM(double lat, double lng) => haversineM(this.lat, this.lng, lat, lng);

  bool contains(double lat, double lng) => distanceM(lat, lng) <= radiusM;

  /// 네이티브 채널 형식 {lat, lng, radiusM}.
  Map<String, Object> toMap() => {'lat': lat, 'lng': lng, 'radiusM': radiusM};

  static TourZone? fromMap(Object? m) {
    if (m is! Map) return null;
    final lat = m['lat'], lng = m['lng'], r = m['radiusM'];
    if (lat is! num || lng is! num || r is! num) return null;
    return TourZone(lat: lat.toDouble(), lng: lng.toDouble(), radiusM: r.toDouble());
  }
}

/// 켠 코스의 투어 구역. 지점이 없으면 null.
TourZone? tourZoneForCourse(JudgeCourse course, Rules rules) {
  final spots = course.spots;
  if (spots.isEmpty) return null;
  var minLat = double.infinity, maxLat = -double.infinity;
  var minLng = double.infinity, maxLng = -double.infinity;
  for (final s in spots) {
    minLat = math.min(minLat, s.lat);
    maxLat = math.max(maxLat, s.lat);
    minLng = math.min(minLng, s.lng);
    maxLng = math.max(maxLng, s.lng);
  }
  final cLat = (minLat + maxLat) / 2, cLng = (minLng + maxLng) / 2;
  var farthest = 0.0;
  for (final s in spots) {
    farthest = math.max(farthest, haversineM(cLat, cLng, s.lat, s.lng));
  }
  return TourZone(lat: cLat, lng: cLng, radiusM: farthest + rules.tourZoneMarginM);
}
