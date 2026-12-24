// 카카오맵 지도 (A4 검증). kakao_map_sdk(비공식, pub.dev)를 쓰는 곳은 이 파일 하나뿐이다.
// 플러그인을 바꾸게 되면 이 파일만 바꾸면 되도록 MapCanvas(course_map.dart) 뒤에 숨긴다.
//
//   경로선: routeLayer.addRoute (자동차 경로), 직선 미리보기: shapeLayer.addPolylineShape (회색)
//   마커:   labelLayer.addPoi (번호 그림 + 지점 번호 글자), 진입 원: shapeLayer.addPolygonShape(CirclePoint)
//
// 사용자 위치는 그리지 않는다 (지금 위치 점도 이번 검증에서는 넣지 않았다).
import 'package:kakao_map_sdk/kakao_map_sdk.dart' as km;
import 'package:material_ui/material_ui.dart';

import 'course_map.dart';
import 'course_map_model.dart';

km.LatLng _ll(MapLatLng p) => km.LatLng(p.lat, p.lng);

class KakaoMapCanvas implements MapCanvas {
  KakaoMapCanvas(this._c);
  final km.KakaoMapController _c;
  final _pois = <km.Poi>[];
  final _routes = <km.Route>[];
  final _shapes = <km.Shape>[];

  @override
  Future<void> clear() async {
    for (final p in _pois) {
      await p.remove();
    }
    for (final r in _routes) {
      await r.remove();
    }
    for (final s in _shapes) {
      await s.remove();
    }
    _pois.clear();
    _routes.clear();
    _shapes.clear();
  }

  @override
  Future<void> addCircle(MapCircle circle) async {
    _shapes.add(await _c.shapeLayer.addPolygonShape(
      km.CirclePoint(circle.radiusM, _ll(circle.center)),
      km.PolygonStyle(MapColors.circleFill, strokeWidth: 1, strokeColor: MapColors.circleStroke),
    ));
  }

  @override
  Future<void> addLine(MapLine line, MapLineStyle style) async {
    final pts = [for (final p in line.points) _ll(p)];
    switch (line.kind) {
      case MapLineKind.route:
        _routes.add(await _c.routeLayer.addRoute(
          pts,
          km.RouteStyle(style.color, style.width, strokeColor: Colors.white, strokeWidth: 2),
        ));
      case MapLineKind.straight:
        _shapes.add(await _c.shapeLayer.addPolylineShape(
          km.MapPoint(pts),
          km.PolylineStyle(style.color, style.width),
          km.PolylineCap.round,
        ));
    }
  }

  @override
  Future<void> addMarker(MapMarker marker) async {
    const size = Size(30, 30);
    final icon = await km.KImage.fromWidget(MarkerBadge(marker: marker), size);
    _pois.add(await _c.labelLayer.addPoi(
      _ll(marker.position),
      style: km.PoiStyle(
        icon: icon,
        anchor: const km.KPoint(0.5, 0.5),
        textStyle: const [km.PoiTextStyle(size: 22, color: Color(0xFF212121), stroke: 3, strokeColor: Colors.white)],
      ),
      text: marker.code,
      rank: marker.isDestination ? 1 : 0, // 겹치면 목적지가 위
    ));
  }

  @override
  Future<void> fit(List<MapLatLng> points) =>
      _c.moveCamera(km.CameraUpdate.fitMapPoints([for (final p in points) _ll(p)], padding: 60));
}

/// 카카오맵 위에 코스를 그린다. 모델이 바뀌면(목적지 변경) 다시 그린다.
class KakaoCourseMap extends StatefulWidget {
  const KakaoCourseMap({super.key, required this.model});
  final CourseMapModel model;

  @override
  State<KakaoCourseMap> createState() => _KakaoCourseMapState();
}

class _KakaoCourseMapState extends State<KakaoCourseMap> {
  KakaoMapCanvas? _canvas;
  Future<void> _drawing = Future.value();
  Object? _error;

  void _redraw({required bool fit}) {
    final canvas = _canvas;
    if (canvas == null) return;
    final model = widget.model;
    _drawing = _drawing.then((_) => drawCourseMap(canvas, model, fit: fit)).catchError((Object e) {
      if (mounted) setState(() => _error = e);
    });
  }

  @override
  void didUpdateWidget(KakaoCourseMap old) {
    super.didUpdateWidget(old);
    if (!identical(old.model, widget.model)) _redraw(fit: old.model.courseId != widget.model.courseId);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.model.center;
    return Stack(children: [
      km.KakaoMap(
        option: km.KakaoMapOption(
          position: c == null ? km.KakaoMapOption.defaultPosition : _ll(c),
          zoomLevel: 13,
        ),
        onMapReady: (controller) {
          _canvas = KakaoMapCanvas(controller);
          _redraw(fit: true);
        },
        // 네이티브 키 인증 실패(키 해시·번들 ID 미등록)가 여기로 온다. Husky 확인 절차 참고.
        onMapError: (e) {
          if (mounted) setState(() => _error = e);
        },
      ),
      if (_error != null)
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: ColoredBox(
            color: const Color(0xCCFFFFFF),
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: Text('지도 오류: $_error\n(카카오 콘솔의 키 해시·번들 ID를 확인하세요)',
                  style: const TextStyle(fontSize: 12)),
            ),
          ),
        ),
    ]);
  }
}
