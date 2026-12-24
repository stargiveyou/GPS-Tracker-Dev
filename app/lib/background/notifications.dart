// 지점 알림 (로컬 알림). 헤드리스 isolate가 띄우고, 화면 isolate가 탭을 받아 지점 페이지로 간다.
//
// 플러그인: flutter_local_notifications. 고른 이유:
// - Android 채널 중요도(헤드업)와 iOS interruptionLevel(timeSensitive)을 알림마다 정할 수 있다.
// - 알림에 payload(지점 id)를 담고, 앱이 켜져 있을 때 탭(onDidReceiveNotificationResponse)과 앱이 꺼져 있다가
//   알림으로 처음 켜졌을 때(getNotificationAppLaunchDetails)를 같은 payload로 받는다 (기술 보완 8번).
// - 헤드리스 엔진에서도 쓸 수 있다: Android는 Activity 없이 Context만으로 알림을 띄우고, 탭하면 런처 Activity
//   (화면 엔진)가 payload를 받는다. iOS는 앱 델리게이트로 등록돼 알림 응답을 받는다.
// - Swift Package Manager를 지원한다 (이 프로젝트 iOS는 SPM). 직접 네이티브로 짜면 Kotlin/Swift 두 벌이 늘어난다.
//
// 진동 설정(M3 B4): Android 알림 채널의 진동은 한 번 만든 뒤 앱에서 바꿀 수 없다. 그래서 종류마다 진동 있는 채널과
// 진동 없는 채널을 둘 다 만들어 두고, 띄울 때 설정에 맞는 채널을 고른다 (사용자가 시스템 설정에서 채널을 직접 바꾼 것은
// 그대로 따른다). iOS는 알림마다 진동만 따로 끌 수 없어 진동을 끄면 소리도 내지 않는다 (진동은 소리와 함께 난다).
// 알림 설정(끄기)은 이 파일이 아니라 띄우는 쪽(UiHandoffNotifier, SpotPresenter)이 정한다. 여기서는 notify가 거짓이면
// 띄우지 않는 것만 지킨다.
//
// 표시 종류(ShowKind)는 판정 모듈이 속도로 정한다. 여기서는 종류에 맞는 채널만 고른다.
// - headsUp(주행 중): Android 중요도 높음 채널(헤드업), iOS time-sensitive. 페이지 자동 열림 없음.
// - toastAndPage(정지·저속): 앱이 뒤에 있으므로 일반 알림. 페이지 자동 열림은 M2에서 하지 않는다.
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../judge/models.dart';

const headsUpChannelId = 'spot_headsup';
const headsUpChannelName = '지점 알림 (주행 중)';
const infoChannelId = 'spot_info';
const infoChannelName = '지점 알림';

/// 진동을 끈 설정용 채널 (진동 없이 만든다).
const headsUpQuietChannelId = 'spot_headsup_novibrate';
const headsUpQuietChannelName = '지점 알림 (주행 중, 진동 없음)';
const infoQuietChannelId = 'spot_info_novibrate';
const infoQuietChannelName = '지점 알림 (진동 없음)';
const alertChannelId = 'location_alert';
const alertChannelName = '위치 권한 알림';

/// Android 알림 작은 아이콘 (res/drawable/ic_stat_spot.xml, res/raw/keep.xml로 축소에서 보호).
const notificationIcon = 'ic_stat_spot';

/// payload 형식. 지점: `spot:<지점 id>`, 정확한 위치 필요: `permission`.
const spotPayloadPrefix = 'spot:';
const permissionPayload = 'permission';

String spotPayload(String spotId) => '$spotPayloadPrefix$spotId';

/// payload → 지점 id. 지점 알림이 아니면 null.
String? spotIdFromPayload(String? payload) =>
    payload != null && payload.startsWith(spotPayloadPrefix) ? payload.substring(spotPayloadPrefix.length) : null;

/// 지점마다 같은 알림 id (같은 지점 알림은 덮어쓴다). String.hashCode는 실행마다 같다는 보장이 없어 직접 계산한다.
int notificationIdFor(String key) {
  var h = 0x811c9dc5;
  for (final c in key.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0x7fffffff;
  }
  return h;
}

const _precisePermissionNotificationId = 1;

/// 표시 종류와 진동 설정별 알림 설정.
///
/// [body]: 알림 본문 전체 (spotNotificationBody 결과). Android는 BigTextStyle로 펼치면 본문 전체(등록 문구 + '다음 목적지'
/// 줄)가 보이게 한다. 스타일이 없으면 접힌 알림처럼 첫 줄만 보여 '다음 목적지' 줄이 잘린다.
/// [nextDestination]: 넘어간 다음 길 안내 목적지 이름. Android는 subText(알림 위쪽 앱 이름 옆 작은 글씨)에도 넣는다.
/// 접힌 알림과 헤드업은 본문 첫 줄만 보여 주는데, subText 줄은 접힌 상태와 헤드업에서도 보인다. TTS가 없는 기기에서는
/// 이 줄이 다음 목적지를 아는 유일한 방법이라 본문을 펼치지 않아도 보이게 한다 (제목을 바꾸면 지점 이름이 밀려 잘린다).
/// iOS는 배너가 본문을 여러 줄 보여 주므로 본문 줄로 충분하다.
NotificationDetails spotNotificationDetails(
  ShowKind kind, {
  bool vibrate = true,
  String? body,
  String? nextDestination,
}) {
  final style = body == null || body.isEmpty ? null : BigTextStyleInformation(body);
  final subText = nextDestination == null || nextDestination.isEmpty ? null : spotNextSubText(nextDestination);
  return switch (kind) {
    ShowKind.headsUp => NotificationDetails(
      android: AndroidNotificationDetails(
        vibrate ? headsUpChannelId : headsUpQuietChannelId,
        vibrate ? headsUpChannelName : headsUpQuietChannelName,
        channelDescription: '주행 중 등록 지점에 다가가면 내비 위에 잠깐 뜹니다',
        importance: Importance.high,
        priority: Priority.high,
        category: AndroidNotificationCategory.navigation,
        icon: notificationIcon,
        enableVibration: vibrate,
        styleInformation: style,
        subText: subText,
      ),
      iOS: DarwinNotificationDetails(
        interruptionLevel: InterruptionLevel.timeSensitive,
        presentAlert: true,
        presentBanner: true,
        presentSound: vibrate,
      ),
    ),
    ShowKind.toastAndPage => NotificationDetails(
      android: AndroidNotificationDetails(
        vibrate ? infoChannelId : infoQuietChannelId,
        vibrate ? infoChannelName : infoQuietChannelName,
        channelDescription: '정지·저속일 때 등록 지점 알림',
        importance: Importance.defaultImportance,
        priority: Priority.defaultPriority,
        icon: notificationIcon,
        enableVibration: vibrate,
        styleInformation: style,
        subText: subText,
      ),
      iOS: DarwinNotificationDetails(
        interruptionLevel: InterruptionLevel.active,
        presentAlert: true,
        presentBanner: true,
        presentSound: vibrate,
      ),
    ),
  };
}

/// Android 알림 subText (접힌 알림·헤드업의 위쪽 줄). 위쪽 줄은 좁아 '다음:'으로 줄인다.
String spotNextSubText(String nextDestination) => '다음: $nextDestination';

/// 지점 알림 본문. 길 안내 목적지가 넘어갔으면 끝에 '다음 목적지: 이름'을 붙인다 (따로 알림을 띄우지 않는다:
/// 같은 순간에 알림 두 개가 울리지 않게).
String spotNotificationBody(String body, String? nextDestination) {
  if (nextDestination == null || nextDestination.isEmpty) return body;
  final next = '다음 목적지: $nextDestination';
  return body.isEmpty ? next : '$body\n$next';
}

/// 표시 한 번의 결과. 헤드리스가 음성을 읽을지 정할 때 쓴다 (display_rules.dart shouldSpeakSpot).
class SpotShowResult {
  const SpotShowResult({required this.appForeground});

  /// 이 표시를 낼 때 앱 화면이 앞에 있었는지 (화면이 넘기기를 받겠다고 답했다). 화면 엔진이 없거나, 답이 없거나,
  /// 뒤에 있다고 답했으면 false. 토스트로 나갔는지 알림으로 나갔는지와는 따로다.
  final bool appForeground;

  static const background = SpotShowResult(appForeground: false);
}

/// 헤드리스 판정 쪽에서 쓰는 알림 출력.
abstract class SpotNotifier {
  Future<void> init();

  /// [spotIds]: 묶음이면 묶음의 지점들 (첫째가 [spotId]). [sensorSpeedMps]: 이 표시를 낸 위치의 센서 속도, 모르면 null.
  /// 둘 다 화면 넘기기(lib/background/ui_bridge.dart)가 쓴다. 시스템 알림은 쓰지 않는다.
  /// [notify]: 설정에서 알림을 껐으면 거짓. 시스템 알림을 띄우지 않는다 (화면에 넘기는 토스트는 그대로).
  /// [vibrate]: 설정의 진동. 거짓이면 진동 없는 채널.
  /// [nextDestination]: 이 표시로 길 안내 목적지가 다음 지점으로 넘어갔으면 그 이름 (plan.md 278줄 '다음 지점 안내').
  /// 시스템 알림 본문 끝에만 붙인다. 화면 토스트에는 넣지 않는다 (앞에 있으면 길 안내 패널이 바뀐다).
  Future<SpotShowResult> showSpot({
    required String spotId,
    required String title,
    required String body,
    required ShowKind kind,
    List<String>? spotIds,
    double? sensorSpeedMps,
    bool notify = true,
    bool vibrate = true,
    String? nextDestination,
  });

  /// 정확한 위치가 꺼져 판정을 멈췄다.
  Future<void> showPreciseRequired();
}

class LocalSpotNotifier implements SpotNotifier {
  LocalSpotNotifier([FlutterLocalNotificationsPlugin? plugin]) : _plugin = plugin ?? FlutterLocalNotificationsPlugin();
  final FlutterLocalNotificationsPlugin _plugin;

  static const _init = InitializationSettings(
    android: AndroidInitializationSettings(notificationIcon),
    // 권한은 권한 화면에서 순서대로 요청한다. 초기화 때 묻지 않는다.
    iOS: DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    ),
  );

  Future<void> _createChannels() async {
    final android = _plugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
    if (android == null) return;
    // 채널 중요도는 처음 만들 때 정해진다. 알림을 띄우기 전에 만들어 둔다.
    await android.createNotificationChannel(
      const AndroidNotificationChannel(headsUpChannelId, headsUpChannelName, importance: Importance.high),
    );
    await android.createNotificationChannel(const AndroidNotificationChannel(infoChannelId, infoChannelName));
    // 진동을 끈 설정용. 채널 진동은 만든 뒤 바꿀 수 없어 따로 만든다.
    await android.createNotificationChannel(
      const AndroidNotificationChannel(
        headsUpQuietChannelId,
        headsUpQuietChannelName,
        importance: Importance.high,
        enableVibration: false,
      ),
    );
    await android.createNotificationChannel(
      const AndroidNotificationChannel(infoQuietChannelId, infoQuietChannelName, enableVibration: false),
    );
    await android.createNotificationChannel(
      const AndroidNotificationChannel(alertChannelId, alertChannelName, importance: Importance.high),
    );
  }

  /// 헤드리스 isolate용 초기화 (탭 처리 없음. 탭은 화면 isolate가 받는다).
  @override
  Future<void> init() async {
    await _plugin.initialize(settings: _init);
    await _createChannels();
  }

  /// 화면 isolate용 초기화. 앱이 켜져 있을 때 탭하면 onTap(payload).
  Future<void> initForUi({required void Function(String? payload) onTap}) async {
    await _plugin.initialize(settings: _init, onDidReceiveNotificationResponse: (r) => onTap(r.payload));
    await _createChannels();
  }

  /// 앱이 꺼져 있다가 알림 탭으로 켜졌으면 그 payload.
  Future<String?> launchPayload() async {
    final d = await _plugin.getNotificationAppLaunchDetails();
    return d?.didNotificationLaunchApp == true ? d?.notificationResponse?.payload : null;
  }

  /// 알림 권한 요청 (Android 13+, iOS). 허용되면 true.
  Future<bool> requestPermission() async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      return await _plugin
              .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
              ?.requestNotificationsPermission() ??
          false;
    }
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return await _plugin
              .resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()
              ?.requestPermissions(alert: true, sound: true, badge: false) ??
          false;
    }
    return false;
  }

  /// 알림이 허용돼 있는지 (Android). iOS는 알 수 없으면 null.
  Future<bool?> notificationsEnabled() async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      return _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.areNotificationsEnabled();
    }
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      final p = await _plugin
          .resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()
          ?.checkPermissions();
      return p?.isEnabled;
    }
    return null;
  }

  @override
  Future<SpotShowResult> showSpot({
    required String spotId,
    required String title,
    required String body,
    required ShowKind kind,
    List<String>? spotIds,
    double? sensorSpeedMps,
    bool notify = true,
    bool vibrate = true,
    String? nextDestination,
  }) async {
    if (!notify) return SpotShowResult.background;
    final fullBody = spotNotificationBody(body, nextDestination);
    await _plugin.show(
      id: notificationIdFor(spotId),
      title: title,
      body: fullBody,
      notificationDetails: spotNotificationDetails(
        kind,
        vibrate: vibrate,
        body: fullBody,
        nextDestination: nextDestination,
      ),
      payload: spotPayload(spotId),
    );
    return SpotShowResult.background;
  }

  @override
  Future<void> showPreciseRequired() => _plugin.show(
    id: _precisePermissionNotificationId,
    title: '정확한 위치가 필요합니다',
    body: '대략적인 위치로는 지점 안내를 할 수 없어 멈췄습니다. 눌러서 정확한 위치를 켜 주세요.',
    notificationDetails: const NotificationDetails(
      android: AndroidNotificationDetails(
        alertChannelId,
        alertChannelName,
        importance: Importance.high,
        priority: Priority.high,
        icon: notificationIcon,
      ),
      iOS: DarwinNotificationDetails(interruptionLevel: InterruptionLevel.timeSensitive),
    ),
    payload: permissionPayload,
  );
}
