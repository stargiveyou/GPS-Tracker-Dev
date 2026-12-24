// 네이티브(Kotlin/Swift)와 Dart 사이 플랫폼 채널. 이름과 메시지 형식을 한곳에 둔다.
//
// 1. 화면 채널 (com.huskyworks.proximityguide/location, 화면 엔진)
//    Dart → 네이티브: getPermissionStatus, requestWhenInUse, requestAlways, requestPrecise,
//      openAppSettings, openBatteryOptimizationSettings, registerZone{lat,lng,radiusM,restart},
//      unregisterZone, getCurrentPosition(디버그 빌드만)
//
// 2. 백그라운드 채널 (com.huskyworks.proximityguide/background, 헤드리스 엔진)
//    네이티브 → Dart: onWake{cause(geofence_enter|geofence_exit|service_restart), zone?}, onLocation{t, lat, lng, accuracy, speed, heading, precise}
//    Dart → 네이티브: ready (Dart 준비 끝, 쌓인 메시지를 보내라. 부팅 엔진은 깨운 원인(boot|app_updated)을,
//      기록 엔진은 {cause, note}를 돌려준다), stopLocationService (투어 구역 이탈), registerZone (부팅 재등록),
//      bootDone{retry} (짧은 작업 엔진 종료. retry면 네이티브가 조금 뒤 다시 시도한다)
//
// 네이티브는 깨우기와 위치 전달만 한다. 판정, 알림 여부, 구역 이탈 판단은 모두 Dart가 한다.
import 'package:flutter/services.dart';

import '../judge/models.dart';
import 'tour_zone.dart';

const locationChannelName = 'com.huskyworks.proximityguide/location';
const backgroundChannelName = 'com.huskyworks.proximityguide/background';

/// 음성 안내 오디오 포커스 (Android SpeechAudioFocus.kt). 판정 엔진에만 있다.
const audioFocusChannelName = 'com.huskyworks.proximityguide/audio_focus';

/// 헤드리스 엔진 진입점이 있는 라이브러리. 네이티브가 DartEntrypoint/libraryURI로 이 값을 쓴다.
const backgroundLibraryUri = 'package:proximity_guide/background/background_main.dart';
const backgroundEntrypoint = 'backgroundMain';
const bootEntrypoint = 'bootMain';

/// 디버그 빌드: 네이티브에서 생긴 일(위치 서비스 시작 실패)을 깨우기 기록에 남기는 진입점 (Android StartFailure).
const recordEntrypoint = 'recordWakeMain';

/// 깨어난 원인. 디버그 기록에 남긴다.
enum WakeCause {
  geofenceEnter('geofence_enter'),
  geofenceExit('geofence_exit'),
  boot('boot'),

  /// Android 앱 업데이트(MY_PACKAGE_REPLACED) 뒤 재등록.
  appUpdated('app_updated'),
  location('location'),

  /// Android: 시스템이 죽인 위치 서비스를 START_STICKY로 다시 만들었다 (intent 없음, 구역 정보 없음).
  /// 계속할지는 Dart가 정한다: 켠 코스가 없으면 멈추고, 있으면 코스 구역으로 이탈을 판단한다.
  serviceRestart('service_restart');

  const WakeCause(this.wire);
  final String wire;

  static WakeCause? fromWire(Object? s) {
    for (final c in values) {
      if (c.wire == s) return c;
    }
    return null;
  }
}

/// onLocation 메시지 → 판정 입력. accuracy가 없으면 무한대(정확도 컷에서 빠진다).
LocationSample? locationFromMap(Object? m) {
  if (m is! Map) return null;
  final t = m['t'], lat = m['lat'], lng = m['lng'];
  if (t is! num || lat is! num || lng is! num) return null;
  final acc = m['accuracy'], speed = m['speed'], heading = m['heading'];
  return LocationSample(
    t: t.toDouble(),
    lat: lat.toDouble(),
    lng: lng.toDouble(),
    accuracyM: acc is num && acc >= 0 ? acc.toDouble() : double.infinity,
    speedMps: speed is num && speed >= 0 ? speed.toDouble() : null,
    headingDeg: heading is num && heading >= 0 ? heading.toDouble() : null,
    precise: m['precise'] != false,
  );
}

/// 헤드리스 쪽에서 네이티브에 요청하는 일.
abstract class BackgroundHost {
  /// Dart 준비 끝. 부팅 엔진이면 깨운 원인(boot)을 돌려준다.
  Future<String?> ready();

  /// 투어 구역을 벗어났다. 위치 갱신과 포그라운드 서비스를 멈추고 헤드리스 엔진을 끝낸다.
  Future<void> stopLocationService();

  /// 부팅 뒤 켠 코스의 구역을 다시 등록한다.
  Future<void> registerZone(TourZone zone);

  /// 짧은 작업 엔진(부팅 재등록, 디버그 기록) 할 일 끝. [retry]면 일시적 실패라 네이티브가 조금 뒤 다시 시도한다.
  Future<void> bootDone({bool retry = false});
}

class MethodChannelBackgroundHost implements BackgroundHost {
  MethodChannelBackgroundHost([MethodChannel? channel])
      : channel = channel ?? const MethodChannel(backgroundChannelName);
  final MethodChannel channel;

  @override
  Future<String?> ready() => channel.invokeMethod<String>('ready');
  @override
  Future<void> stopLocationService() => channel.invokeMethod<void>('stopLocationService');
  @override
  Future<void> registerZone(TourZone zone) =>
      channel.invokeMethod<void>('registerZone', {...zone.toMap(), 'restart': false});
  @override
  Future<void> bootDone({bool retry = false}) => channel.invokeMethod<void>('bootDone', {'retry': retry});
}

/// 위치 권한 상태.
enum LocationAccess { notDetermined, denied, whenInUse, always }

class PermissionInfo {
  const PermissionInfo({required this.location, required this.precise, required this.serviceEnabled});

  final LocationAccess location;

  /// 정확한 위치(Android 12+ FINE, iOS 14+ fullAccuracy).
  final bool precise;

  /// 기기 위치 서비스가 켜져 있는지.
  final bool serviceEnabled;

  bool get hasForeground => location == LocationAccess.whenInUse || location == LocationAccess.always;
  bool get hasAlways => location == LocationAccess.always;

  /// 내비가 앞에 있는 동안(앱이 뒤에 있을 때) 알림을 받을 수 있는지.
  bool get backgroundReady => hasAlways && precise && serviceEnabled;

  static PermissionInfo fromMap(Object? m) {
    final map = m is Map ? m : const {};
    final loc = switch (map['location']) {
      'always' => LocationAccess.always,
      'whenInUse' => LocationAccess.whenInUse,
      'notDetermined' => LocationAccess.notDetermined,
      _ => LocationAccess.denied,
    };
    return PermissionInfo(
      location: loc,
      precise: map['precise'] == true,
      serviceEnabled: map['serviceEnabled'] != false,
    );
  }
}

/// 화면 쪽에서 네이티브에 요청하는 일 (권한, 구역 등록).
abstract class LocationPlatform {
  Future<PermissionInfo> getPermissionStatus();
  Future<PermissionInfo> requestWhenInUse();
  Future<PermissionInfo> requestAlways();

  /// 정확한 위치 다시 요청 (iOS: 임시 정확한 위치, Android: FINE 다시 요청).
  Future<PermissionInfo> requestPrecise();
  Future<void> openAppSettings();

  /// Android 배터리 최적화 예외 설정 화면. iOS는 해당 없음(false).
  Future<bool> openBatteryOptimizationSettings();

  /// 투어 구역 등록. restart면 돌고 있는 위치 서비스를 멈추고 새 구역으로 시작한다(코스를 바꿨을 때).
  /// 실패하면 PlatformException (code: permission, unavailable 등).
  Future<void> registerZone(TourZone zone, {required bool restart});
  Future<void> unregisterZone();

  /// 디버그 빌드 전용: 지금 위치 한 번. 시험 구역 등록에만 쓰고 저장하지 않는다.
  Future<({double lat, double lng, double accuracyM})?> getCurrentPosition();
}

class MethodChannelLocationPlatform implements LocationPlatform {
  MethodChannelLocationPlatform([MethodChannel? channel])
      : channel = channel ?? const MethodChannel(locationChannelName);
  final MethodChannel channel;

  Future<PermissionInfo> _status(String method) async =>
      PermissionInfo.fromMap(await channel.invokeMethod<Object?>(method));

  @override
  Future<PermissionInfo> getPermissionStatus() => _status('getPermissionStatus');
  @override
  Future<PermissionInfo> requestWhenInUse() => _status('requestWhenInUse');
  @override
  Future<PermissionInfo> requestAlways() => _status('requestAlways');
  @override
  Future<PermissionInfo> requestPrecise() => _status('requestPrecise');
  @override
  Future<void> openAppSettings() => channel.invokeMethod<void>('openAppSettings');
  @override
  Future<bool> openBatteryOptimizationSettings() async =>
      await channel.invokeMethod<bool>('openBatteryOptimizationSettings') ?? false;
  @override
  Future<void> registerZone(TourZone zone, {required bool restart}) =>
      channel.invokeMethod<void>('registerZone', {...zone.toMap(), 'restart': restart});
  @override
  Future<void> unregisterZone() => channel.invokeMethod<void>('unregisterZone');
  @override
  Future<({double lat, double lng, double accuracyM})?> getCurrentPosition() async {
    final m = await channel.invokeMethod<Object?>('getCurrentPosition');
    if (m is! Map) return null;
    final lat = m['lat'], lng = m['lng'], acc = m['accuracy'];
    if (lat is! num || lng is! num) return null;
    return (lat: lat.toDouble(), lng: lng.toDouble(), accuracyM: acc is num ? acc.toDouble() : double.infinity);
  }
}
