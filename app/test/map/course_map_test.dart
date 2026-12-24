// 코스 지도 입력 변환과 그리기 순서 (A4). 지도 플러그인은 부르지 않는다: 가짜 MapCanvas와 가짜 지도 위젯.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:proximity_guide/data/bundle.dart';
import 'package:proximity_guide/map/course_map.dart';
import 'package:proximity_guide/map/course_map_model.dart';

import '../judge/synth.dart' show rules;

Map<String, dynamic> _fixtureJson() =>
    jsonDecode(File('test/fixtures/hongseong_bundle.json').readAsStringSync()) as Map<String, dynamic>;

BundleGroup _group([void Function(Map<String, dynamic> g)? edit]) {
  final j = _fixtureJson();
  final g = (j['groups'] as List).single as Map<String, dynamic>;
  edit?.call(g);
  return Bundle.fromJson(j).groups.single;
}

/// 9→8은 계산된 경로(ok), 8→7은 ok인데 path가 빔, 나머지는 fixture 그대로(needs_check).
BundleGroup _mixedLegs() => _group((g) {
      final legs = g['route_legs'] as List;
      final l0 = legs[0] as Map<String, dynamic>;
      l0['status'] = 'ok';
      l0['path'] = [
        [126.6600, 36.6000],
        [126.6650, 36.6010],
        [126.6700, 36.6005],
      ];
      final l1 = legs[1] as Map<String, dynamic>;
      l1['status'] = 'ok';
      l1['path'] = <List<double>>[];
    });

class FakeCanvas implements MapCanvas {
  final calls = <String>[];
  final lines = <(MapLine, MapLineStyle)>[];
  final markers = <MapMarker>[];
  final circles = <MapCircle>[];
  List<MapLatLng>? fitted;

  @override
  Future<void> clear() async => calls.add('clear');
  @override
  Future<void> addCircle(MapCircle c) async {
    calls.add('circle');
    circles.add(c);
  }

  @override
  Future<void> addLine(MapLine l, MapLineStyle s) async {
    calls.add('line');
    lines.add((l, s));
  }

  @override
  Future<void> addMarker(MapMarker m) async {
    calls.add('marker');
    markers.add(m);
  }

  @override
  Future<void> fit(List<MapLatLng> points) async {
    calls.add('fit');
    fitted = points;
  }
}

void main() {
  group('마커', () {
    test('공개 지점 전부, 코스 순서 번호(1부터), 지금 목적지만 강조', () {
      final g = _group();
      final m = buildCourseMapModel(g, destinationSpotId: 'spot-7');
      expect(m.markers.map((x) => x.code), ['9', '8', '7', '6-1', '6-2', '5', '4']);
      expect(m.markers.map((x) => x.order), [1, 2, 3, 4, 5, 6, 7]);
      expect(m.markers.where((x) => x.isDestination).map((x) => x.spotId), ['spot-7']);
      expect(m.destination!.order, 3);
      // 좌표는 bundle 값 그대로 (WGS84)
      final s9 = g.spots.first;
      expect(m.markers.first.position, MapLatLng(s9.lat, s9.lng));
    });

    test('목적지가 없거나 코스에 없는 지점이면 강조하지 않는다', () {
      expect(buildCourseMapModel(_group()).destination, isNull);
      expect(buildCourseMapModel(_group(), destinationSpotId: 'spot-x').destination, isNull);
    });
  });

  group('경로선', () {
    test('needs_check 구간은 두 지점을 잇는 직선 미리보기', () {
      final g = _group();
      final m = buildCourseMapModel(g);
      expect(m.lines, hasLength(g.routeLegs.length));
      for (final l in m.lines) {
        expect(l.kind, MapLineKind.straight);
        final from = g.spots.firstWhere((s) => s.id == l.fromSpotId);
        final to = g.spots.firstWhere((s) => s.id == l.toSpotId);
        expect(l.points, [MapLatLng(from.lat, from.lng), MapLatLng(to.lat, to.lng)]);
      }
    });

    test('ok 구간은 path [lng, lat]를 (lat, lng)로 바꾸고, path가 비면 직선', () {
      final m = buildCourseMapModel(_mixedLegs());
      final route = m.lines.firstWhere((l) => l.fromSpotId == 'spot-9');
      expect(route.kind, MapLineKind.route);
      expect(route.points, const [MapLatLng(36.6000, 126.6600), MapLatLng(36.6010, 126.6650), MapLatLng(36.6005, 126.6700)]);
      final empty = m.lines.firstWhere((l) => l.fromSpotId == 'spot-8');
      expect(empty.kind, MapLineKind.straight);
      expect(empty.points, hasLength(2));
    });

    test('공개 지점이 아닌 구간은 그리지 않고, 형식이 틀린 점은 뺀다', () {
      final g = _group((g) {
        (g['route_legs'] as List).add({
          'from_spot': 'spot-4',
          'to_spot': 'spot-hidden',
          'path': [
            [126.0, 36.0],
            [126.1, 36.1],
          ],
          'status': 'ok',
        });
      });
      expect(buildCourseMapModel(g).lines.any((l) => l.toSpotId == 'spot-hidden'), isFalse);
      expect(routePathToLatLng([
        [127.0, 37.0],
        [1.0],
      ]), const [MapLatLng(37.0, 127.0)]);
    });

    test('목적지로 들어가는 구간을 표시한다. 목적지가 묶음(6-2·5)의 두 번째 지점이어도 묶음 입구 구간이 목적지 구간', () {
      final m = buildCourseMapModel(_group(), destinationSpotId: 'spot-5');
      expect(m.lines.where((l) => l.toDestination).map((l) => '${l.fromSpotId}>${l.toSpotId}'), ['spot-6-1>spot-6-2']);
      final m8 = buildCourseMapModel(_group(), destinationSpotId: 'spot-8');
      expect(m8.lines.where((l) => l.toDestination).map((l) => l.toSpotId), ['spot-8']);
    });
  });

  group('진입 원 (선택 표시)', () {
    test('기본은 그리지 않는다', () {
      expect(buildCourseMapModel(_group(), rules: rules).circles, isEmpty);
    });

    test('켜면 지점마다 enter_radius ?? 코스 프리셋 반경 (rules.json)', () {
      final g = _group((g) => ((g['spots'] as List)[2] as Map<String, dynamic>)['enter_radius'] = 77);
      final m = buildCourseMapModel(g, rules: rules, showCircles: true);
      expect(m.circles, hasLength(7));
      final preset = rules.profile(g.roadProfile).enterRadiusM;
      expect(m.circles.firstWhere((c) => c.spotId == 'spot-9').radiusM, preset);
      expect(m.circles.firstWhere((c) => c.spotId == 'spot-7').radiusM, 77);
    });
  });

  group('그리기', () {
    test('순서: 지우기 → 원 → 선 → 마커 → 카메라. 목적지 구간은 마지막 선', () async {
      final c = FakeCanvas();
      final m = buildCourseMapModel(_mixedLegs(), destinationSpotId: 'spot-8', rules: rules, showCircles: true);
      await drawCourseMap(c, m);
      expect(c.calls.first, 'clear');
      expect(c.calls.last, 'fit');
      final firstLine = c.calls.indexOf('line'), lastCircle = c.calls.lastIndexOf('circle');
      final firstMarker = c.calls.indexOf('marker'), lastLine = c.calls.lastIndexOf('line');
      expect(lastCircle < firstLine && lastLine < firstMarker, isTrue, reason: '${c.calls}');
      expect(c.lines.last.$1.toSpotId, 'spot-8');
      expect(c.markers, hasLength(7));
      expect(c.fitted, containsAll(m.markers.map((x) => x.position)));
    });

    test('모양: 직선 미리보기는 회색 가는 선, 목적지 구간은 강조색, 나머지 경로는 기본색', () async {
      final c = FakeCanvas();
      await drawCourseMap(c, buildCourseMapModel(_mixedLegs(), destinationSpotId: 'spot-8'));
      for (final (l, s) in c.lines) {
        if (l.kind == MapLineKind.straight) {
          expect(s.color, MapColors.straight);
        } else if (l.toDestination) {
          expect(s.color, MapColors.destination);
        } else {
          expect(s.color, MapColors.route);
        }
      }
      // 목적지가 9→8 구간(ok)이라 강조색 선이 하나 있다.
      expect(c.lines.where((e) => e.$2.color == MapColors.destination), hasLength(1));
    });

    test('다시 그릴 때 fit: false면 카메라를 옮기지 않는다', () async {
      final c = FakeCanvas();
      await drawCourseMap(c, buildCourseMapModel(_group()), fit: false);
      expect(c.calls, isNot(contains('fit')));
    });
  });
  // 코스 상세 화면의 지도 위젯 테스트는 지웠다: M3 B4에서 상세 화면에 지도를 두지 않고, 메인 화면에 지도 자리만 둔다
  // (Husky 결정 2026-12-13, 지도 플러그인이 정해지면 채운다). 지도 모델·그리기 테스트는 위에 그대로 있다.
}
