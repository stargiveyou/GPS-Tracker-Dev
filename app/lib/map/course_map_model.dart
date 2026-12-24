// 코스 지도에 그릴 것 (A4). 순수 Dart: bundle 코스 → 마커·경로선·진입 원.
//
// 지도는 길 안내 용도로만 쓴다. 여기에는 bundle에 있는 지점 좌표와 route_legs 경로만 들어가고,
// 사용자의 위치·궤적은 넣지 않는다.
//
//   마커: 공개 지점 전부, 코스 순서 번호(1부터), 지금 길 안내 목적지 강조
//   경로선: route_legs.path ([lng, lat] 순서, contracts/api.md)를 (lat, lng)로 바꾼다.
//           status가 needs_check이거나 path가 비면(점 2개 미만) 두 지점을 잇는 직선 미리보기로 그린다.
//   진입 원(선택): 지점 enter_radius ?? 코스 road_profile 프리셋 반경 (rules.json). 속도로 늘어나는 반경은 그리지 않는다.
import '../data/bundle.dart';
import '../judge/rules.dart';

/// WGS84 위경도.
class MapLatLng {
  const MapLatLng(this.lat, this.lng);
  final double lat;
  final double lng;

  @override
  bool operator ==(Object other) => other is MapLatLng && other.lat == lat && other.lng == lng;
  @override
  int get hashCode => Object.hash(lat, lng);
  @override
  String toString() => 'MapLatLng($lat, $lng)';
}

class MapMarker {
  const MapMarker({
    required this.spotId,
    required this.code,
    required this.name,
    required this.order,
    required this.position,
    required this.isDestination,
  });

  final String spotId;
  final String code;
  final String name;

  /// 코스 순서 번호 (1부터).
  final int order;
  final MapLatLng position;

  /// 지금 길 안내 목적지인지 (강조해서 그린다).
  final bool isDestination;
}

enum MapLineKind {
  /// 서버가 계산한 자동차 경로 (route_legs.path).
  route,

  /// 경로가 없거나 확인 필요라 두 지점을 잇는 직선 미리보기.
  straight,
}

class MapLine {
  const MapLine({
    required this.fromSpotId,
    required this.toSpotId,
    required this.points,
    required this.kind,
    required this.toDestination,
  });

  final String fromSpotId;
  final String toSpotId;
  final List<MapLatLng> points;
  final MapLineKind kind;

  /// 이 구간이 지금 길 안내 목적지(또는 목적지가 속한 묶음)로 들어가는 구간인지.
  final bool toDestination;
}

class MapCircle {
  const MapCircle({required this.spotId, required this.center, required this.radiusM});
  final String spotId;
  final MapLatLng center;
  final double radiusM;
}

class CourseMapModel {
  const CourseMapModel({
    required this.courseId,
    required this.markers,
    required this.lines,
    required this.circles,
    required this.destinationSpotId,
  });

  final String courseId;
  final List<MapMarker> markers;
  final List<MapLine> lines;
  final List<MapCircle> circles;
  final String? destinationSpotId;

  /// 카메라를 맞출 점들: 지점 전부와 경로선 점 전부.
  List<MapLatLng> get fitPoints => [
        for (final m in markers) m.position,
        for (final l in lines) ...l.points,
      ];

  /// 처음 카메라 중심 (fitPoints 범위 가운데). 점이 없으면 null.
  MapLatLng? get center {
    final pts = fitPoints;
    if (pts.isEmpty) return null;
    var minLat = pts.first.lat, maxLat = pts.first.lat, minLng = pts.first.lng, maxLng = pts.first.lng;
    for (final p in pts) {
      if (p.lat < minLat) minLat = p.lat;
      if (p.lat > maxLat) maxLat = p.lat;
      if (p.lng < minLng) minLng = p.lng;
      if (p.lng > maxLng) maxLng = p.lng;
    }
    return MapLatLng((minLat + maxLat) / 2, (minLng + maxLng) / 2);
  }

  MapMarker? get destination {
    for (final m in markers) {
      if (m.isDestination) return m;
    }
    return null;
  }
}

/// bundle 코스 → 지도 입력. [rules]가 있고 [showCircles]면 진입 원도 만든다.
CourseMapModel buildCourseMapModel(
  BundleGroup g, {
  String? destinationSpotId,
  Rules? rules,
  bool showCircles = false,
}) {
  final byId = {for (final s in g.spots) s.id: s};
  final dest = byId.containsKey(destinationSpotId) ? destinationSpotId : null;

  // 목적지가 묶음에 속하면, 묶음 안 어느 지점으로 들어가는 구간이든 목적지 구간이다.
  final destSpot = dest == null ? null : byId[dest];
  final destKey = destSpot?.clusterKey;
  final destIds = <String>{
    ?dest,
    if (destKey != null && destKey.isNotEmpty)
      for (final s in g.spots)
        if (s.clusterKey == destKey) s.id,
  };

  final markers = [
    for (var i = 0; i < g.spots.length; i++)
      MapMarker(
        spotId: g.spots[i].id,
        code: g.spots[i].code,
        name: g.spots[i].name,
        order: i + 1,
        position: MapLatLng(g.spots[i].lat, g.spots[i].lng),
        isDestination: g.spots[i].id == dest,
      ),
  ];

  final lines = <MapLine>[];
  for (final leg in g.routeLegs) {
    final from = byId[leg.fromSpot], to = byId[leg.toSpot];
    if (from == null || to == null) continue; // 공개 지점이 아닌 구간은 그리지 않는다.
    final path = routePathToLatLng(leg.path);
    final straight = leg.needsCheck || path.length < 2;
    lines.add(MapLine(
      fromSpotId: from.id,
      toSpotId: to.id,
      points: straight ? [MapLatLng(from.lat, from.lng), MapLatLng(to.lat, to.lng)] : path,
      kind: straight ? MapLineKind.straight : MapLineKind.route,
      toDestination: destIds.contains(to.id),
    ));
  }

  final circles = <MapCircle>[];
  if (showCircles && rules != null) {
    final preset = rules.profile(g.roadProfile).enterRadiusM;
    for (final s in g.spots) {
      circles.add(MapCircle(
        spotId: s.id,
        center: MapLatLng(s.lat, s.lng),
        radiusM: s.enterRadius?.toDouble() ?? preset,
      ));
    }
  }

  return CourseMapModel(
    courseId: g.id,
    markers: markers,
    lines: lines,
    circles: circles,
    destinationSpotId: dest,
  );
}

/// route_legs.path ([[lng, lat], ...]) → [MapLatLng(lat, lng), ...]. 형식이 틀린 점은 뺀다.
List<MapLatLng> routePathToLatLng(List<List<double>> path) => [
      for (final p in path)
        if (p.length >= 2) MapLatLng(p[1], p[0]),
    ];
