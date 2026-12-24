// 길 안내 (A4): 카카오내비(WGS84, 자동차, 목적지 하나) → 없으면 카카오맵 URL 스킴 → 둘 다 없으면 설치 안내.
// 카카오 SDK·url_launcher는 부르지 않는다 (가짜 포트). 카카오내비에 넘기는 값은 kakaoNaviRequest로 확인한다.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:proximity_guide/app_state.dart';
import 'package:proximity_guide/config/rules_loader.dart';
import 'package:proximity_guide/data/bundle.dart';
import 'package:proximity_guide/data/local_store.dart';
import 'package:proximity_guide/main.dart';
import 'package:proximity_guide/nav/kakao_navi.dart';
import 'package:proximity_guide/nav/route_guide.dart';

class FakeNavi implements KakaoNaviPort {
  FakeNavi({this.available = true, this.installed = true, this.throwOnNavigate = false});
  @override
  final bool available;
  final bool installed;
  final bool throwOnNavigate;
  var installChecks = 0;
  final navigated = <GuideDestination>[];

  @override
  Future<bool> isInstalled() async {
    installChecks++;
    return installed;
  }

  @override
  Future<void> navigate(GuideDestination d) async {
    if (throwOnNavigate) throw StateError('내비 실행 실패');
    navigated.add(d);
  }

  @override
  Uri? get installPage => Uri.parse('https://kakaonavi.kakao.com/launch/index.do');
}

class FakeUrls implements UrlPort {
  FakeUrls(this.openable);
  final Set<String> openable; // 열 수 있는 스킴
  final opened = <Uri>[];
  @override
  Future<bool> canOpen(Uri uri) async => openable.contains(uri.scheme);
  @override
  Future<bool> open(Uri uri) async {
    opened.add(uri);
    return true;
  }
}

const dest = GuideDestination(spotId: 'spot-8', name: '8번 지점', lat: 36.601234, lng: 126.661234);

void main() {
  group('카카오내비 요청 값', () {
    test('목적지 좌표는 WGS84 그대로: x = 경도, y = 위도. 자동차(1종), 경유지 없음', () {
      final (loc, opt) = kakaoNaviRequest(dest);
      expect(loc.toJson(), {'name': '8번 지점', 'x': '126.661234', 'y': '36.601234'});
      expect(opt.toJson()['coord_type'], 'wgs84');
      expect(opt.toJson()['vehicle_type'], '1');
      expect(opt.toJson().containsKey('s_x'), isFalse, reason: '출발지(지금 위치)를 넘기지 않는다');
    });
  });

  group('RouteGuide', () {
    test('카카오내비가 있으면 목적지 하나로 연다', () async {
      final navi = FakeNavi(), urls = FakeUrls({'kakaomap'});
      expect(await RouteGuide(navi: navi, urls: urls).start(dest), GuideOutcome.kakaoNavi);
      expect(navi.navigated.single.lat, dest.lat);
      expect(navi.navigated.single.lng, dest.lng);
      expect(urls.opened, isEmpty);
    });

    test('카카오내비가 없으면 카카오맵 자동차 길찾기 URL 스킴 (위도,경도, 출발지 없음)', () async {
      final urls = FakeUrls({'kakaomap'});
      expect(await RouteGuide(navi: FakeNavi(installed: false), urls: urls).start(dest), GuideOutcome.kakaoMap);
      expect(urls.opened.single.toString(), 'kakaomap://route?ep=36.601234,126.661234&by=CAR');
      expect(urls.opened.single.queryParameters.containsKey('sp'), isFalse);
    });

    test('카카오 SDK를 못 쓰면(키 없음) 설치 확인 없이 카카오맵으로', () async {
      final navi = FakeNavi(available: false), urls = FakeUrls({'kakaomap'});
      expect(await RouteGuide(navi: navi, urls: urls).start(dest), GuideOutcome.kakaoMap);
      expect(navi.installChecks, 0);
    });

    test('카카오내비 열기가 실패하면 카카오맵으로 대체한다', () async {
      final errors = <Object>[];
      final urls = FakeUrls({'kakaomap'});
      final out = await RouteGuide(navi: FakeNavi(throwOnNavigate: true), urls: urls, onError: errors.add).start(dest);
      expect(out, GuideOutcome.kakaoMap);
      expect(errors, hasLength(1));
    });

    test('둘 다 없으면 notInstalled, 설치 버튼은 카카오내비 설치 페이지를 연다', () async {
      final urls = FakeUrls({});
      final guide = RouteGuide(navi: FakeNavi(installed: false), urls: urls);
      expect(await guide.start(dest), GuideOutcome.notInstalled);
      expect(urls.opened, isEmpty);
      expect(await guide.openInstallPage(), isTrue);
      expect(urls.opened.single.host, 'kakaonavi.kakao.com');
    });
  });

  group('화면', () {
    Future<(AppState, FakeNavi, FakeUrls, LocalStore)> pump(WidgetTester tester,
        {bool installed = true, Set<String> schemes = const {'kakaomap'}}) async {
      final store = LocalStore(MemoryStore());
      await store.saveBundle(Bundle.fromJson(
          jsonDecode(File('test/fixtures/hongseong_bundle.json').readAsStringSync()) as Map<String, dynamic>));
      final navi = FakeNavi(installed: installed), urls = FakeUrls(schemes);
      final state = AppState(
        store: store,
        sync: null,
        loadRules: loadRules,
        appVersion: '1.0.0',
        routeGuide: RouteGuide(navi: navi, urls: urls),
      );
      await tester.pumpWidget(ProximityGuideApp(state: state));
      await tester.runAsync(state.init);
      await tester.pump();
      await state.enableCourse('course-hongseong');
      await tester.pumpAndSettle();
      return (state, navi, urls, store);
    }

    testWidgets('메인 화면 길 안내 패널의 버튼은 지금 목적지(저장소 기준) 좌표로 카카오내비를 연다', (tester) async {
      final (state, navi, _, store) = await pump(tester);
      // 헤드리스 판정이 목적지를 8로 넘겼다 (저장소에만 있음). 버튼은 저장소에서 다시 읽고 연다.
      await store.saveDestination('spot-8');
      await tester.tap(find.byKey(const ValueKey('guide-button')));
      await tester.pumpAndSettle();
      final s8 = state.activeCourse!.spots.firstWhere((s) => s.id == 'spot-8');
      expect(navi.navigated.single.spotId, 'spot-8');
      expect(navi.navigated.single.lat, s8.lat);
      expect(navi.navigated.single.lng, s8.lng);
      expect(state.destinationSpotId, 'spot-8');
    });

    testWidgets('내비도 카카오맵도 없으면 설치 안내를 띄운다', (tester) async {
      final (_, _, urls, _) = await pump(tester, installed: false, schemes: {});
      await tester.tap(find.byKey(const ValueKey('guide-button')));
      await tester.pumpAndSettle();
      expect(find.text('길 안내 앱이 없습니다'), findsOneWidget);
      await tester.tap(find.text('카카오내비 설치'));
      await tester.pumpAndSettle();
      expect(urls.opened.single.host, 'kakaonavi.kakao.com');
    });

    testWidgets('코스를 켜지 않았으면 길 안내 버튼이 없다', (tester) async {
      final (state, _, _, _) = await pump(tester);
      await state.disableCourse();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('guide-button')), findsNothing);
    });
  });
}
