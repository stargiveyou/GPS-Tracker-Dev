import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:kakao_flutter_sdk_navi/kakao_flutter_sdk_navi.dart' show KakaoSdk;
import 'package:kakao_map_sdk/kakao_map_sdk.dart' show KakaoMapSdk;
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

import 'app_state.dart';
import 'background/background_main.dart' as background; // 헤드리스 진입점 라이브러리를 빌드에 넣는다
import 'background/channels.dart';
import 'background/notifications.dart';
import 'background/speech.dart' show ChannelSpeechFocus, FlutterTtsEngine, NoSpeechFocus;
import 'background/ui_bridge.dart';
import 'config/env.dart';
import 'config/rules_loader.dart';
import 'crash/crash_reporting.dart';
import 'data/local_store.dart';
import 'map/kakao_course_map.dart';
import 'nav/kakao_navi.dart';
import 'nav/route_guide.dart';
import 'net/api_client.dart';
import 'net/media_cache.dart';
import 'net/sync_service.dart';
import 'ui/course_list_screen.dart';
import 'ui/debug_overlay.dart';
import 'ui/permission_screen.dart';
import 'ui/spot_presenter.dart';
import 'ui/update_screen.dart';
import 'ui/wake_log_export.dart';

/// 헤드리스 진입점. 네이티브는 background_main.dart의 함수를 libraryURI로 부르지만, 이 import가 있어야
/// 라이브러리가 AOT 빌드에 들어간다. 참조를 하나 남겨 import가 지워지지 않게 한다.
// ignore: unused_element
const _backgroundEntrypoints = [background.backgroundMain, background.bootMain];

final navigatorKey = GlobalKey<NavigatorState>();

bool get _isMobile =>
    !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final info = await PackageInfo.fromPlatform();
  // 크래시 리포트 (M6 D3). DSN(--dart-define=SENTRY_DSN)이 없으면 아무것도 하지 않는다. 좌표는 거른다 (crash_scrub.dart).
  await startCrashReporting(
    CrashRole.ui,
    release: CrashBuildConfig.release.isNotEmpty ? null : 'proximity_guide@${info.version}+${info.buildNumber}',
  );
  // 앞 실행에서 남은 깨우기 기록 CSV 임시 파일을 지운다 (M6 D4, 디버그 빌드 전용. 릴리스에는 내보내기가 없다).
  if (kDebugMode && _isMobile) unawaited(cleanupWakeLogExportsInTemp());
  final store = LocalStore(SharedPrefsStore());
  final notifier = _isMobile ? LocalSpotNotifier() : null;
  final kakaoReady = _isMobile && await _initKakao();
  final api = Env.hasApiBaseUrl ? ApiClient(baseUrl: Env.apiBaseUrl) : null;
  final state = AppState(
    store: store,
    sync: api == null ? null : SyncService(api: api, store: store, appVersion: info.version),
    media: api == null
        ? null
        : MediaCache(
            fetch: api.getMedia,
            directory: () async => Directory('${(await getApplicationCacheDirectory()).path}/media'),
          ),
    routeGuide: _isMobile
        ? RouteGuide(
            navi: KakaoSdkNaviPort(available: kakaoReady),
            urls: const UrlLauncherPort(),
            onError: (e) => debugPrint('카카오내비 열기 실패, 카카오맵으로 대체: ${e.runtimeType}'),
          )
        : null,
    // 카카오 키가 없거나 초기화에 실패하면 null → 간략 지도.
    mapBuilder: kakaoReady ? (model) => KakaoCourseMap(model: model) : null,
    loadRules: loadRules,
    appVersion: info.version,
    // 안내 중 목적지 고르기·본 지점 기록 초기화는 헤드리스 판정에 요청한다 (쓰는 쪽을 하나로. ui_bridge.dart).
    tourRequests: _isMobile ? HeadlessRequester() : null,
    platform: _isMobile ? MethodChannelLocationPlatform() : null,
    notifications: notifier == null
        ? null
        : NotificationPermissions(request: notifier.requestPermission, enabled: notifier.notificationsEnabled),
  );
  // 지점 표시(토스트·카드). 판정은 헤드리스 엔진이 하고, 화면은 넘겨받은 표시만 보여 준다 (ui_bridge.dart).
  // 카드의 '본문 듣기'(M6 D1)는 화면 엔진의 flutter_tts로 읽고, 오디오 포커스는 네이티브 채널(주인: 화면)로 잡는다.
  // 엔진은 처음 누를 때 준비한다 (앱 시작을 늦추지 않게).
  final presenter = SpotPresenter.forApp(
    state,
    notifier: notifier,
    bodyEngine: _isMobile ? FlutterTtsEngine.forBody() : null,
    bodyFocus: _isMobile ? const ChannelSpeechFocus() : const NoSpeechFocus(),
  );
  // 디버그 오버레이 (B3). 디버그 화면에서 켠다. 저장하지 않아 실행할 때마다 꺼진 상태로 시작한다.
  final debugOverlay = DebugOverlayController();
  if (_isMobile) {
    UiSpotReceiver(
      isForeground: presenter.isForeground,
      onGranted: presenter.handleGranted,
      onPosition: presenter.updatePosition,
      onDebug: debugOverlay.onFrame, // 꺼져 있으면 버린다
      // 새 지점 표시가 오면 claim·decline 전에 본문 재생을 멈춘다 (M6 D1, 근접 안내 우선).
      onOffer: presenter.onSpotOffered,
      // 헤드리스가 목적지·표시 시각을 저장했다. 저장소에서 다시 읽는다 (길 안내 패널).
      onTourChanged: () => state.reloadTourState().catchError((Object e) {
        debugPrint('투어 상태 다시 읽기 실패: ${e.runtimeType}');
      }),
    ).start(); // 앱 실행 동안 둔다 (화면 엔진이 끝나면 포트도 사라진다. 남은 이름은 헤드리스가 시간 초과로 알림 처리)
  }
  String? launchPayload;
  if (notifier != null) {
    // 앱이 켜져 있을 때 알림을 누르면 바로 카드를 연다.
    await notifier.initForUi(onTap: (p) => openFromNotification(p, presenter));
    // 앱이 꺼져 있다가 알림으로 처음 켜졌으면 init 뒤에 같은 곳으로 간다.
    launchPayload = await notifier.launchPayload();
  }
  runApp(ProximityGuideApp(state: state, presenter: presenter, debugOverlay: debugOverlay));
  try {
    await state.init();
  } on Object catch (e) {
    // 초기화가 실패해도 알림으로 켜진 경우의 화면 이동은 한다 (지점 페이지는 저장된 bundle만 있으면 열린다).
    debugPrint('초기화 실패: ${e.runtimeType}');
  }
  if (launchPayload != null) openFromNotification(launchPayload, presenter);
}

/// 카카오 SDK(내비)와 카카오맵 SDK를 네이티브 앱 키로 초기화한다. 키가 없거나 실패하면 false.
/// 화면 쪽에서만 부른다 (헤드리스 판정 엔진은 지도·내비를 쓰지 않는다).
Future<bool> _initKakao() async {
  if (!Env.hasKakaoKey) return false;
  try {
    await KakaoSdk.init(nativeAppKey: Env.kakaoNativeAppKey);
    await KakaoMapSdk.instance.initialize(Env.kakaoNativeAppKey);
    return true;
  } on Object catch (e) {
    debugPrint('카카오 SDK 초기화 실패: $e');
    return false;
  }
}

/// 알림 payload → 화면. 지점 알림이면 그 지점(묶음이면 묶음) 설명 카드, 정확한 위치 알림이면 권한 화면.
void openFromNotification(String? payload, SpotPresenter presenter) {
  if (payload == null) return;
  final spotId = spotIdFromPayload(payload);
  if (spotId != null) {
    presenter.openCardForSpot(spotId);
  } else if (payload == permissionPayload) {
    navigatorKey.currentState?.push(MaterialPageRoute<void>(builder: (_) => const PermissionScreen()));
  }
}

/// 앱 전체를 감싼다. 화면 상태(AppScope)를 내려 주고, 앱 수준의 두 가지 일을 한다.
/// - 앱이 다시 앞으로 오면(AppLifecycleState.resumed) 동기화 (AppState.syncOnResume: 투어 중이면 건너뜀,
///   최소 간격·진행 중인 동기화와 합치기).
/// - 동기화에서 앱이 min_app_version보다 낮다고 나오면 업데이트 안내 화면을 이번 실행에서 한 번 띄운다.
class ProximityGuideApp extends StatefulWidget {
  const ProximityGuideApp({super.key, required this.state, this.presenter, this.debugOverlay});

  final AppState state;

  /// 지점 표시(토스트·카드). 없으면 화면 상태에 붙인 기본 구성을 만든다 (헤드리스 연결 없음).
  final SpotPresenter? presenter;

  /// 디버그 오버레이 상태 (B3). 없으면 빈 것을 만든다 (헤드리스 연결 없음).
  final DebugOverlayController? debugOverlay;

  @override
  State<ProximityGuideApp> createState() => _ProximityGuideAppState();
}

class _ProximityGuideAppState extends State<ProximityGuideApp> {
  late final AppLifecycleListener _lifecycle;
  late final SpotPresenter _presenter = widget.presenter ?? SpotPresenter.forApp(widget.state);
  late final DebugOverlayController _debugOverlay = widget.debugOverlay ?? DebugOverlayController();

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _onResume);
    widget.state.addListener(_onStateChanged);
  }

  @override
  void dispose() {
    widget.state.removeListener(_onStateChanged);
    _lifecycle.dispose();
    super.dispose();
  }

  /// syncOnResume은 예외를 던지지 않게 만들었지만, 콜백이 돌려받지 않는 Future라 여기서 한 번 더 막는다.
  void _onResume() {
    widget.state.syncOnResume().catchError((Object e) {
      debugPrint('앞으로 올 때 동기화 실패: ${e.runtimeType}');
    });
  }

  void _onStateChanged() {
    final state = widget.state;
    if (!state.shouldShowUpdateNotice) return;
    final nav = navigatorKey.currentState;
    if (nav == null) return;
    state.markUpdateNoticeShown();
    nav.push(MaterialPageRoute<void>(builder: (_) => const UpdateScreen()));
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      state: widget.state,
      child: MaterialApp(
        navigatorKey: navigatorKey,
        title: '근접 안내',
        theme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: Colors.teal)),
        // 켠 코스가 있으면 메인 화면, 없으면 코스 목록(공개 코스가 하나면 그 상세).
        home: const HomeScreen(),
        // 토스트와 지점 카드는 앱 루트에서 띄운다 (어떤 화면 위에서든).
        builder: (context, child) => SpotDisplayHost(
          presenter: _presenter,
          navigatorKey: navigatorKey,
          debugOverlay: _debugOverlay,
          child: child ?? const SizedBox.shrink(),
        ),
      ),
    );
  }
}
