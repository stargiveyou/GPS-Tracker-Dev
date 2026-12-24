// 길 안내 시작 (A4, docs/plan.md '경로 안내' 길안내_시작).
//
//   카카오내비가 있으면: 카카오내비 길 안내 (목적지 하나, 좌표계 WGS84, 자동차). 경유지는 넣지 않는다.
//   없고 카카오맵이 있으면: kakaomap://route?ep={위도},{경도}&by=CAR
//                         출발지(sp)는 넣지 않는다. 카카오맵이 지금 위치에서 출발한다 (우리 앱은 위치를 넘기지 않는다).
//   둘 다 없으면: notInstalled. 화면이 설치 안내를 띄운다.
//
// 플러그인을 직접 부르지 않는다 (KakaoNaviPort, UrlPort를 통해서만). 구현은 kakao_navi.dart.
// 순수 Dart라 테스트에서 가짜 포트로 그대로 돌린다.

/// 길 안내 목적지. 좌표는 WGS84 (bundle의 lat, lng 그대로).
class GuideDestination {
  const GuideDestination({required this.spotId, required this.name, required this.lat, required this.lng});
  final String spotId;
  final String name;
  final double lat;
  final double lng;
}

enum GuideOutcome {
  /// 카카오내비를 열었다.
  kakaoNavi,

  /// 카카오내비가 없어 카카오맵 자동차 길찾기를 열었다.
  kakaoMap,

  /// 둘 다 없다. 설치 안내를 띄운다.
  notInstalled,
}

abstract class KakaoNaviPort {
  /// 카카오 SDK가 초기화돼 쓸 수 있는지 (네이티브 앱 키가 없으면 false).
  bool get available;
  Future<bool> isInstalled();

  /// 목적지 하나로 자동차 길 안내를 연다. 좌표계는 WGS84.
  Future<void> navigate(GuideDestination d);

  /// 카카오내비 설치 페이지. 모르면 null.
  Uri? get installPage;
}

abstract class UrlPort {
  Future<bool> canOpen(Uri uri);
  Future<bool> open(Uri uri);
}

/// 카카오맵 자동차 길찾기 URL 스킴. 위도, 경도 순서 (카카오맵 URL 스킴 형식).
Uri kakaoMapRouteUri(GuideDestination d) => Uri.parse('kakaomap://route?ep=${d.lat},${d.lng}&by=CAR');

class RouteGuide {
  RouteGuide({required this.navi, required this.urls, this.onError});

  final KakaoNaviPort navi;
  final UrlPort urls;

  /// 카카오내비 열기가 실패했을 때 (대체 경로로 넘어가기 전에) 알린다. 디버그용.
  final void Function(Object error)? onError;

  Future<GuideOutcome> start(GuideDestination d) async {
    if (navi.available) {
      try {
        if (await navi.isInstalled()) {
          await navi.navigate(d);
          return GuideOutcome.kakaoNavi;
        }
      } on Object catch (e) {
        onError?.call(e);
      }
    }
    final map = kakaoMapRouteUri(d);
    try {
      if (await urls.canOpen(map) && await urls.open(map)) return GuideOutcome.kakaoMap;
    } on Object catch (e) {
      onError?.call(e);
    }
    return GuideOutcome.notInstalled;
  }

  /// 설치 안내의 '카카오내비 설치' 버튼. 페이지를 모르면 false.
  Future<bool> openInstallPage() async {
    final u = navi.installPage;
    if (u == null) return false;
    try {
      return await urls.open(u);
    } on Object {
      return false;
    }
  }
}
