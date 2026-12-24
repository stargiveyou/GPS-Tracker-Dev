// 길 안내 포트의 실제 구현 (A4). 공식 Kakao SDK for Flutter 내비 모듈과 url_launcher.
//
// 카카오 SDK 초기화(KakaoSdk.init)는 main.dart가 화면 쪽에서만 한다. 헤드리스(백그라운드) 엔진은 길 안내를 열지 않는다.
import 'package:kakao_flutter_sdk_navi/kakao_flutter_sdk_navi.dart';
import 'package:url_launcher/url_launcher.dart' as launcher;

import 'route_guide.dart';

/// 카카오내비에 넘길 목적지와 옵션. x = 경도, y = 위도 (WGS84), 자동차, 경유지 없음.
(Location, NaviOption) kakaoNaviRequest(GuideDestination d) => (
      Location(name: d.name, x: '${d.lng}', y: '${d.lat}'),
      NaviOption(coordType: CoordType.wgs84, vehicleType: VehicleType.first),
    );

class KakaoSdkNaviPort implements KakaoNaviPort {
  KakaoSdkNaviPort({required this.available});

  /// KakaoSdk.init이 성공했는지. 실패하거나 키가 없으면 카카오맵 URL 스킴으로 바로 간다.
  @override
  final bool available;

  @override
  Future<bool> isInstalled() => NaviApi.instance.isKakaoNaviInstalled();

  @override
  Future<void> navigate(GuideDestination d) {
    final (destination, option) = kakaoNaviRequest(d);
    // plan.md: 경유지는 쓰지 않는다. 등록 지점이 목적지가 되도록 한 구간씩 연다.
    return NaviApi.instance.navigate(destination: destination, option: option);
  }

  @override
  Uri? get installPage => available ? Uri.tryParse(NaviApi.webNaviInstall) : null;
}

class UrlLauncherPort implements UrlPort {
  const UrlLauncherPort();

  @override
  Future<bool> canOpen(Uri uri) => launcher.canLaunchUrl(uri);

  @override
  Future<bool> open(Uri uri) => launcher.launchUrl(uri, mode: launcher.LaunchMode.externalApplication);
}
