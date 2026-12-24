// 코스 지도 화면 쪽 (A4). 지도 플러그인과 상관없는 부분만 둔다.
//
//   MapCanvas: 지도에 마커·선·원을 올리는 최소 인터페이스. 카카오맵 구현은 kakao_course_map.dart 하나뿐이고,
//              테스트는 가짜 MapCanvas로 무엇을 그렸는지 본다.
//   drawCourseMap: CourseMapModel을 MapCanvas에 그리는 순서 (원 → 선 → 마커 → 카메라).
//   lineStyleFor / markerColorFor: 선·마커 모양 정하기 (경로·직선 미리보기·목적지 강조).
//   SchematicCourseMap: 카카오 키가 없거나 테스트일 때 쓰는 간략 지도 (CustomPaint, 지도 타일 없음).
//
// 사용자 위치·궤적은 그리지 않는다. 그릴 것은 bundle에 있는 지점과 경로뿐이다.
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'course_map_model.dart';

abstract class MapCanvas {
  Future<void> clear();
  Future<void> addCircle(MapCircle circle);
  Future<void> addLine(MapLine line, MapLineStyle style);
  Future<void> addMarker(MapMarker marker);

  /// 점들이 화면에 다 들어오게 카메라를 옮긴다.
  Future<void> fit(List<MapLatLng> points);
}

class MapLineStyle {
  const MapLineStyle({required this.color, required this.width});
  final Color color;
  final double width;
}

/// 지도 색. 지도 위에 겹치는 선이라 화면 테마와 따로 둔다.
abstract final class MapColors {
  static const route = Color(0xFF00897B);
  static const destination = Color(0xFFE65100);
  static const straight = Color(0xFF9E9E9E);
  static const circleFill = Color(0x2200897B);
  static const circleStroke = Color(0x8800897B);
}

/// 선 모양: 직선 미리보기는 회색 가는 선, 목적지로 들어가는 구간은 강조색 굵은 선.
MapLineStyle lineStyleFor(MapLine l) => switch (l) {
      MapLine(kind: MapLineKind.straight) => const MapLineStyle(color: MapColors.straight, width: 3),
      MapLine(toDestination: true) => const MapLineStyle(color: MapColors.destination, width: 7),
      _ => const MapLineStyle(color: MapColors.route, width: 5),
    };

Color markerColorFor(MapMarker m) => m.isDestination ? MapColors.destination : MapColors.route;

/// 모델을 그린다. 처음 그릴 때만 카메라를 맞춘다(사용자가 옮긴 화면을 목적지가 바뀔 때마다 되돌리지 않게).
Future<void> drawCourseMap(MapCanvas canvas, CourseMapModel model, {bool fit = true}) async {
  await canvas.clear();
  for (final c in model.circles) {
    await canvas.addCircle(c);
  }
  // 목적지 구간을 마지막에 그려 다른 선 위에 오게 한다.
  final lines = [...model.lines]..sort((a, b) => (a.toDestination ? 1 : 0) - (b.toDestination ? 1 : 0));
  for (final l in lines) {
    await canvas.addLine(l, lineStyleFor(l));
  }
  for (final m in model.markers) {
    await canvas.addMarker(m);
  }
  final pts = model.fitPoints;
  if (fit && pts.isNotEmpty) await canvas.fit(pts);
}

/// 지도에 올리는 번호 표시 (카카오맵 마커 그림과 간략 지도에서 같이 쓴다).
class MarkerBadge extends StatelessWidget {
  const MarkerBadge({super.key, required this.marker, this.size = 30});
  final MapMarker marker;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: markerColorFor(marker),
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: marker.isDestination ? 3 : 2),
        ),
        child: Text(
          '${marker.order}',
          style: TextStyle(color: Colors.white, fontSize: size * 0.45, fontWeight: FontWeight.bold),
        ),
      );
}

/// 카카오 키가 없을 때(또는 테스트)의 간략 지도. 지도 타일 없이 지점·선 배치만 보여 준다.
class SchematicCourseMap extends StatelessWidget {
  const SchematicCourseMap({super.key, required this.model, this.note});
  final CourseMapModel model;
  final String? note;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(color: Colors.grey.shade100, border: Border.all(color: Colors.grey.shade300)),
      child: LayoutBuilder(builder: (context, box) {
        final proj = _Projection.fit(model.fitPoints, box.biggest, padding: 24);
        return Stack(children: [
          Positioned.fill(child: CustomPaint(painter: _SchematicPainter(model, proj))),
          for (final m in model.markers)
            if (proj != null)
              Positioned(
                left: proj.x(m.position) - 13,
                top: proj.y(m.position) - 13,
                child: MarkerBadge(key: ValueKey('marker-${m.spotId}'), marker: m, size: 26),
              ),
          if (note != null)
            Positioned(
              left: 8,
              bottom: 6,
              child: Text(note!, style: Theme.of(context).textTheme.bodySmall),
            ),
        ]);
      }),
    );
  }
}

class _Projection {
  _Projection(this._minLat, this._minLng, this._scale, this._ox, this._oy, this._k);
  final double _minLat, _minLng, _scale, _ox, _oy, _k;

  static _Projection? fit(List<MapLatLng> pts, Size size, {required double padding}) {
    if (pts.isEmpty || size.isEmpty) return null;
    var minLat = pts.first.lat, maxLat = minLat, minLng = pts.first.lng, maxLng = minLng;
    for (final p in pts) {
      minLat = math.min(minLat, p.lat);
      maxLat = math.max(maxLat, p.lat);
      minLng = math.min(minLng, p.lng);
      maxLng = math.max(maxLng, p.lng);
    }
    // 경도 1도의 길이는 위도에 따라 줄어든다 (간략 지도라 평면 근사로 충분하다).
    final k = math.cos((minLat + maxLat) / 2 * math.pi / 180);
    final w = math.max((maxLng - minLng) * k, 1e-9), h = math.max(maxLat - minLat, 1e-9);
    final scale = math.min((size.width - 2 * padding) / w, (size.height - 2 * padding) / h);
    final ox = (size.width - w * scale) / 2, oy = (size.height - h * scale) / 2;
    return _Projection(maxLat, minLng, scale, ox, oy, k);
  }

  double x(MapLatLng p) => _ox + (p.lng - _minLng) * _k * _scale;
  double y(MapLatLng p) => _oy + (_minLat - p.lat) * _scale; // _minLat에는 위쪽(최대 위도)을 담았다
}

class _SchematicPainter extends CustomPainter {
  _SchematicPainter(this.model, this.proj);
  final CourseMapModel model;
  final _Projection? proj;

  @override
  void paint(Canvas canvas, Size size) {
    final pr = proj;
    if (pr == null) return;
    final lines = [...model.lines]..sort((a, b) => (a.toDestination ? 1 : 0) - (b.toDestination ? 1 : 0));
    for (final l in lines) {
      final st = lineStyleFor(l);
      final paint = Paint()
        ..color = st.color
        ..strokeWidth = st.width / 1.5
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      final path = Path();
      for (var i = 0; i < l.points.length; i++) {
        final p = Offset(pr.x(l.points[i]), pr.y(l.points[i]));
        i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_SchematicPainter old) => old.model != model;
}

/// 코스 지도 위젯을 만드는 함수 (AppState.mapBuilder). 테스트는 가짜를 넣어 받은 모델을 본다.
typedef CourseMapBuilder = Widget Function(CourseMapModel model);
