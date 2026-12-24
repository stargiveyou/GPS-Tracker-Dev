// 화면 쪽 상태. ChangeNotifier 하나 + InheritedNotifier(AppScope)로 내려 준다.
//
// 상태 관리 선택 이유:
// - 화면이 셋(코스 목록, 코스 상세, 디버그)이고 공유 상태도 몇 개(bundle, 켠 코스, 목적지, 동기화 결과)뿐이다.
//   Flutter에 들어 있는 ChangeNotifier로 충분해 패키지(provider, riverpod, bloc)를 더하지 않는다.
// - 판정은 화면 상태와 상관없이 lib/judge/의 순수 Dart가 한다. 백그라운드(헤드리스 isolate, A3)는 이
//   객체를 공유할 수 없고 LocalStore를 직접 읽으므로, 화면 상태를 크게 만들 이유가 없다.
// - 화면이 늘어 상태가 복잡해지면 그때 provider 등으로 옮긴다.
import 'dart:isolate' show SendPort;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter/widgets.dart';

import 'background/channels.dart';
import 'background/tour_zone.dart';
import 'background/ui_bridge.dart' show HeadlessRequester, IsolatePortDirectory, PortDirectory, headlessPortName;
import 'config/sync_policy.dart';
import 'data/bundle.dart';
import 'data/local_store.dart';
import 'judge/from_bundle.dart';
import 'judge/rules.dart';
import 'map/course_map.dart' show CourseMapBuilder;
import 'nav/route_guide.dart';
import 'net/media_cache.dart';
import 'net/sync_service.dart';

class AppState extends ChangeNotifier {
  AppState({
    required this.store,
    required this.sync,
    required Future<Rules> Function() loadRules,
    required this.appVersion,
    this.platform,
    this.notifications,
    this.routeGuide,
    this.media,
    this.mapBuilder,
    this.tourRequests,
    this.headlessPorts = const IsolatePortDirectory(),
    DateTime Function()? now,
    Duration Function()? elapsed,
  })  : _loadRules = loadRules, // ignore: prefer_initializing_formals
        _now = now ?? DateTime.now,
        _elapsed = elapsed ?? (Stopwatch()..start()).elapsedFn;

  final LocalStore store;

  /// 서버 주소가 없으면 null (동기화하지 않고 저장된 데이터만 쓴다).
  final SyncService? sync;
  final Future<Rules> Function() _loadRules;
  final String appVersion;

  /// 네이티브 권한·구역 등록 채널. 테스트와 지원하지 않는 플랫폼에서는 null (구역 등록 없이 동작).
  final LocationPlatform? platform;

  /// 알림 권한 요청·확인 (flutter_local_notifications). 테스트에서는 null.
  final NotificationPermissions? notifications;

  /// 카카오내비·카카오맵 길 안내 (A4). 테스트와 지원하지 않는 플랫폼에서는 null (버튼을 숨긴다).
  final RouteGuide? routeGuide;

  /// 사진 캐시 (/media). 서버 주소가 없으면 null.
  final MediaCache? media;

  /// 코스 지도. null이면 간략 지도(SchematicCourseMap). 앱은 카카오 키가 있을 때 카카오맵을 넣는다.
  final CourseMapBuilder? mapBuilder;

  /// 안내 중 목적지 고르기·본 지점 기록 초기화를 헤드리스 판정에 요청한다 (ui_bridge.dart). 헤드리스가 없거나
  /// 답이 없으면 이쪽이 직접 쓴다. null이면(테스트) 늘 직접 쓴다.
  final HeadlessRequester? tourRequests;

  /// 헤드리스 요청 포트를 찾을 이름 목록 ([retiredHeadlessPort]를 기록하는 데만 쓴다).
  final PortDirectory headlessPorts;

  /// 네이티브에 위치 서비스를 멈추게 한(코스 끄기·바꾸기) 순간 등록돼 있던 헤드리스 요청 포트. 메모리에만 둔다.
  /// 네이티브는 헤드리스 엔진을 지우므로(Android onDestroy, iOS stopTracking) Dart의 stop이 돌지 않아 이름이 남는다.
  /// 화면은 이름이 이 포트를 가리키면 추적하지 않는 것으로 본다 (SpotPresenter.tourTracking, 검수 권고 1 2026-12-17).
  /// 이름을 지우지 않는다: 지우기 직전에 새 헤드리스가 이름을 바꿔 달면(다른 isolate) 새 포트를 지우게 된다. 새 헤드리스는
  /// 새 포트를 달므로 이 값과 다르다.
  SendPort? retiredHeadlessPort;

  final DateTime Function() _now;

  /// 단조 시계 (앱 시작부터 흐른 시간). 앞으로 올 때의 최소 간격을 잰다. 기기 시각을 바꿔도 틀어지지 않는다.
  /// 테스트는 주입한다.
  final Duration Function() _elapsed;

  Rules? rules;
  Bundle? bundle;
  String? activeCourseId;
  String? destinationSpotId;

  /// 코스를 켠 시각 (기기 저장 active_course_started_at). 헤드리스 판정의 sessionStartT.
  DateTime? courseStartedAt;
  Map<String, DateTime> lastShown = {};

  /// 앱 설정 (알림, 진동, 동승자 모드). 기기에 저장한다 (M3 B4). 헤드리스도 표시할 때 저장소에서 읽는다.
  /// 읽지 못하면 기본값(알림·진동 켜짐, 동승자 모드 꺼짐)으로 동작한다. 헤드리스가 읽지 못할 때와 같은 값이고,
  /// 동승자 모드가 꺼져 있으므로 주행 중 자동 열기는 생기지 않는다. 그동안 settingsUnread가 참이다.
  AppSettings settings = const AppSettings();

  /// 저장된 설정을 읽지 못해 기본값으로 동작하는 중. 다시 읽기에 성공할 때까지 설정 바꾸기를 막는다
  /// (한 항목을 바꾸며 저장된 다른 항목을 기본값으로 덮지 않게). 앱이 앞으로 올 때(reloadTourState) 다시 읽는다.
  bool settingsUnread = false;
  SyncResult? lastSync;

  /// 마지막 동기화가 끝난 시각 (성공·실패 모두, 디버그 화면 표시용). 메모리에만 둔다 (기기 저장 다섯 가지에 들지 않음).
  DateTime? lastSyncAt;

  /// 마지막 동기화가 끝난 때의 단조 시계 값. 앞으로 올 때의 최소 간격(SyncPolicy.resumeMinInterval)을 잰다. 메모리에만 둔다.
  Duration? _lastSyncDoneAt;

  /// 앱이 서버 min_app_version보다 낮다. 서버에 닿은 동기화 결과로만 바꾼다 (실패하면 그대로 둔다). 메모리에만 둔다.
  bool appOutdated = false;

  /// 서버가 알려 준 min_app_version (업데이트 안내 화면 표시용).
  String? minAppVersion;

  /// 이번 실행에서 업데이트 안내 화면을 이미 띄웠는지. 메모리에만 둔다 (다음 실행에서 다시 안내).
  bool updateNoticeShown = false;

  bool loading = false;
  Object? error;

  /// 위치 권한 상태. platform이 없으면 null.
  PermissionInfo? permissions;

  /// 알림 허용 여부. 모르면 null.
  bool? notificationsEnabled;

  /// 마지막 구역 등록 오류 (권한 부족 등). 성공하면 null.
  String? zoneError;

  /// 화면에 한 번 알릴 코스 관련 안내 (예: 켠 코스가 서버에서 내려가 껐다). 사용자가 닫으면 null.
  String? courseNotice;

  /// 켠 코스가 새 bundle에 없어 껐을 때 문구.
  static const courseRemovedNotice = '켠 코스가 더 이상 공개되지 않아 안내를 껐습니다.';

  /// 켜려던 코스가 방금 받은 bundle에 없을 때 문구.
  static const courseUnavailableNotice = '이 코스는 더 이상 공개되지 않아 켤 수 없습니다.';

  /// 켜려던 코스가 저장된 bundle에 없고 동기화도 실패했을 때 문구 (공개 여부를 모른다).
  static const courseOfflineNotice = '코스 데이터를 받지 못해 켤 수 없습니다. 연결을 확인한 뒤 다시 시도해 주세요.';

  /// 켜려던 코스가 저장된 bundle에 없고, 앱이 낮아 새 bundle을 받지 않았을 때 문구.
  static const courseNeedsUpdateNotice = '이 코스를 켜려면 앱을 업데이트해야 합니다.';

  /// 이번 실행에서 기기 저장소를 읽지 못해(동기화도 하지 않음) 켜려던 코스를 찾지 못했을 때 문구.
  static const courseStoreUnreadNotice = '기기에 저장된 코스 데이터를 읽지 못해 켤 수 없습니다. 앱을 다시 실행해 주세요.';

  /// 코스를 켜다가 기기 저장에 실패했을 때 문구 (켜지 않은 상태로 되돌린다).
  static const courseSaveFailedNotice = '기기에 저장하지 못해 안내를 켜지 못했습니다. 다시 시도해 주세요.';

  /// 코스를 끄다가 기기 저장에 실패했을 때 문구 (켠 상태로 둔다).
  static const courseDisableFailedNotice = '기기에 저장하지 못해 안내를 끄지 못했습니다. 다시 시도해 주세요.';

  /// 저장된 설정을 읽지 못해 설정 바꾸기를 막고 있을 때 (설정 화면, settingsUnread).
  static const settingsUnreadNotice = '설정을 읽지 못했습니다. 앱을 다시 열어 주세요.';

  /// 목적지 고르기를 저장하지 못했을 때 (chooseDestination).
  static const destinationSaveFailedNotice = '기기에 저장하지 못해 목적지를 바꾸지 못했습니다. 다시 시도해 주세요.';

  /// 켜기·끄기 저장이 실패했고 이전 값으로 되돌리기도 실패했을 때 문구. 화면과 저장소가 어긋났을 수 있어
  /// 이번 실행에서는 동기화와 켜기를 막는다. 다시 실행하면 저장소 값을 다시 읽어 맞춘다.
  static const courseStoreBrokenNotice = '기기 저장에 문제가 있어 안내 상태를 확인할 수 없습니다. 앱을 다시 실행해 주세요.';

  /// 켠 코스 저장값이 화면 상태와 어긋났을 수 있다 (되돌리기 실패). 참이면 이번 실행에서 동기화·켜기를 하지 않는다.
  bool _storeBroken = false;

  /// 켠 코스의 사진 미리 받기 (B7). 코스를 끄거나 바꾸면 멈춘다. 메모리에만 있다.
  MediaPrefetch? mediaPrefetch;

  /// 진행 중인 동기화. 없으면 null. 동기화 중에 코스를 켜면 이것을 기다린 뒤 새 bundle로 구역을 등록한다.
  Future<void>? _syncing;

  BundleGroup? get activeCourse => bundle?.group(activeCourseId);

  /// 진행 중인 코스 켜기. 없으면 null. 연타해도 한 번만 켠다 (구역 등록 한 번, 켠 시각 덮어쓰지 않음).
  Future<void>? _enabling;

  /// 코스를 켜는 중인지 (동기화를 기다리는 동안 포함). 화면은 이 동안 '안내 켜기'를 막는다.
  bool get enabling => _enabling != null;

  /// 저장소에서 켠 코스 등을 다 읽었는지. 읽기 전이나 읽다가 실패하면 켠 코스를 몰라 투어 중인지 알 수 없으므로
  /// 이번 실행에서는 동기화를 하지 않는다 (앱 실행, 앞으로 올 때, 안내 시작, 당겨서 새로고침 모두).
  bool _ready = false;

  /// 투어 중이면 동기화하지 않는다 (docs/plan.md '앱의 데이터 동기화': 판정 중에 지점이 바뀌지 않게).
  ///
  /// '투어 중' = 코스를 켜 둔 동안('안내 시작'부터 '안내 끄기'까지). 기획서에 따로 정의가 없어 가장 넓게 잡았다.
  /// 코스를 켜 둔 동안에는 OS가 언제든 앱을 깨워 판정을 시작할 수 있고, 화면 쪽은 헤드리스 판정이 지금 도는지
  /// 확실히 알 수 없다. 투어 구역 안·정밀 추적 중으로 좁히면 구역 경계에서 동기화와 판정이 겹칠 수 있다.
  /// 저장소를 읽지 못했으면(_ready가 거짓) 켠 코스를 모르므로 동기화하지 않는다.
  /// 되돌리기 실패(_storeBroken) 뒤에도 하지 않는다 (나중에 끄기가 성공해 activeCourseId가 null이 되어도).
  bool get canSync => sync != null && _ready && !_storeBroken && activeCourseId == null;

  Future<void> init() async {
    loading = true;
    notifyListeners();
    try {
      rules = await _loadRules();
    } on Object catch (e) {
      error = e;
    }
    try {
      bundle = await store.loadBundle();
      activeCourseId = await store.loadActiveCourseId();
      destinationSpotId = await store.loadDestination();
      courseStartedAt = await store.loadCourseStartedAt();
      lastShown = await store.loadLastShown();
      // 저장된 켠 코스가 bundle에 없으면(해제된 코스) 끄고 알린다.
      if (activeCourseId != null && activeCourse == null) {
        // 끄지 못하면 켠 코스가 메모리에 남아 동기화하지 않는다 (disableCourse가 안내 문구를 둔다).
        if (await disableCourse(notify: false)) courseNotice = courseRemovedNotice;
      }
      // 여기까지 와야 켠 코스를 안다. 중간에 실패하면 _ready는 거짓으로 남아 이번 실행에서는 동기화하지 않는다
      // (켠 코스가 저장돼 있을 수 있다: 투어 중 동기화 금지). 위에서 끄기와 되돌리기가 모두 실패했으면
      // (_storeBroken) 저장소와 화면이 어긋났을 수 있으므로 여기서도 열지 않는다.
      _ready = !_storeBroken;
    } on Object catch (e) {
      error ??= e;
      debugPrint('저장소를 읽지 못해 이번 실행에서는 동기화하지 않습니다: ${e.runtimeType}');
    }
    // 설정은 따로 읽는다. 앞의 읽기가 실패해도 저장된 설정(알림 끔 등)을 따른다.
    await _loadSettings();
    loading = false;
    notifyListeners();
    await refreshPermissions();
    // 앱 업데이트·Play 서비스 초기화 등으로 지오펜스가 사라졌을 수 있어 켠 코스의 구역을 다시 등록한다.
    // 위치 서비스가 돌고 있으면 그대로 둔다(restart: false). 판정 상태가 끊기지 않게 한다.
    if (activeCourse != null) await _registerZone(restart: false);
    if (canSync) await syncNow();
  }

  /// 켠 코스의 투어 구역 (rules.json 규칙으로 계산).
  TourZone? get activeZone {
    final g = activeCourse, r = rules;
    if (g == null || r == null) return null;
    return tourZoneForCourse(judgeCourseFromGroup(g), r);
  }

  Future<void> refreshPermissions() async {
    final p = platform;
    if (p == null) return;
    try {
      permissions = await p.getPermissionStatus();
      notificationsEnabled = await notifications?.enabled();
    } on Object catch (e) {
      debugPrint('권한 상태를 읽지 못함: $e');
    }
    notifyListeners();
  }

  /// 권한 단계 하나를 실행하고 상태를 다시 읽는다. 항상 허용을 새로 얻었으면 켠 코스 구역을 다시 등록한다.
  Future<void> runPermissionStep(Future<void> Function() step) async {
    final hadAlways = permissions?.hasAlways ?? false;
    try {
      await step();
    } on Object catch (e) {
      debugPrint('권한 요청 실패: $e');
    }
    await refreshPermissions();
    if (!hadAlways && (permissions?.hasAlways ?? false) && activeCourse != null) {
      await _registerZone(restart: false);
      notifyListeners();
    }
  }

  /// 등록했으면 true (등록하지 않았거나 실패하면 false).
  Future<bool> _registerZone({required bool restart}) async {
    final p = platform, zone = activeZone;
    if (p == null || zone == null) return false;
    try {
      await p.registerZone(zone, restart: restart);
      zoneError = null;
      return true;
    } on PlatformException catch (e) {
      zoneError = '${e.code}: ${e.message ?? ''}';
    } on Object catch (e) {
      zoneError = '$e';
    }
    return false;
  }

  /// 앱이 다시 앞으로 올 때(AppLifecycleState.resumed) 동기화한다.
  /// 투어 중이거나, 저장소를 아직 다 읽지 않았거나, 마지막 동기화가 끝난 지 SyncPolicy.resumeMinInterval이
  /// 지나지 않았으면 건너뛴다. 진행 중인 동기화가 있으면 그것과 합친다 (syncNow).
  Future<void> syncOnResume() {
    if (!canSync) return Future.value();
    final last = _lastSyncDoneAt;
    if (_syncing == null && last != null && _elapsed() - last < SyncPolicy.resumeMinInterval) {
      return Future.value();
    }
    return syncNow();
  }

  /// 동기화. 이미 하고 있으면 그 동기화를 기다린다 (요청을 두 번 보내지 않는다).
  /// 앱 실행(init), '안내 시작'(enableCourse), 당겨서 새로고침, 디버그 화면 버튼은 최소 간격을 보지 않고 이것을 부른다.
  /// 예외를 던지지 않는다 (실패는 lastSync에 failed로 남는다).
  Future<void> syncNow() {
    final running = _syncing;
    if (running != null) return running;
    final s = sync;
    if (s == null || !canSync) return Future.value();
    final f = _runSync(s);
    _syncing = f;
    return f.whenComplete(() => _syncing = null);
  }

  Future<void> _runSync(SyncService s) async {
    loading = true;
    notifyListeners();
    try {
      SyncResult r;
      try {
        r = await s.sync();
      } on Object catch (e) {
        // SyncService.sync()는 던지지 않지만, 저장소·플러그인 예외가 새어 나와도 여기서 실패로 남긴다.
        r = SyncResult(SyncStatus.failed, bundle: bundle, error: e);
      }
      lastSync = r;
      lastSyncAt = _now();
      _lastSyncDoneAt = _elapsed();
      if (r.status != SyncStatus.failed) {
        appOutdated = r.appOutdated;
        minAppVersion = r.minAppVersion;
      }
      if (r.bundle != null) bundle = r.bundle;
      // B7: 새 bundle을 저장한 직후, bundle 전체에 없는 사진 캐시와 남은 .part를 지운다 (요청 없음).
      if (r.status == SyncStatus.updated) await _pruneMedia();
      // 동기화는 코스를 켜지 않았을 때만 시작하지만, 도는 사이 켠 코스가 생겼을 수 있다(enableCourse가 기다리는 중이면
      // 아직 저장 전이라 해당 없음). 새 bundle에 켠 코스가 없으면 끄고 알린다.
      if (activeCourseId != null && activeCourse == null) {
        if (await disableCourse(notify: false)) courseNotice = courseRemovedNotice;
      }
    } on Object catch (e) {
      debugPrint('동기화 뒤 처리 실패: ${e.runtimeType}');
    } finally {
      loading = false;
      notifyListeners();
    }
  }

  /// 코스 켜기. 한 번에 한 코스만 켠다. 길 안내 목적지는 순서상 첫 지점.
  /// 켠 시각을 저장한다 (다른 코스로 바꾸면 새 시각). 이 시각 뒤에 표시한 지점만 '이번 투어에서 이미 표시'로 본다.
  ///
  /// '안내 시작'(docs/plan.md '앱의 데이터 동기화'): 먼저 동기화하고, 끝나면 새 bundle로 켠다.
  /// 진행 중인 동기화가 있으면 새로 보내지 않고 그것을 기다린다. 기다리지 않으면 옛 bundle의 지점으로 구역을
  /// 등록하고, 동기화가 끝나 bundle이 바뀌어도 헤드리스 판정은 새 bundle을, 구역은 옛 지점을 보게 된다.
  /// 동기화가 실패하거나 시간 예산을 넘으면(SyncPolicy.syncTotalTimeout) 저장된 bundle로 켠다.
  /// 새 bundle에서 그 코스가 빠졌으면 켜지 않고 알린다. 동기화가 실패했는데 저장된 bundle에도 없으면 연결 문구를 띄운다.
  ///
  /// 다른 코스를 켜 둔 채 이 코스로 바꾸면, 동기화 전에 켜 둔 코스를 끈다(이전 투어를 끝낸다). 켠 채로 동기화하면
  /// 이전 코스로 판정하는 동안 bundle이 바뀐다. 동기화 뒤 새 코스를 켜지 못하면 코스 없이 남고 안내를 띄운다.
  ///
  /// 켜는 중에 다시 부르면(연타, 다른 코스 포함) 새로 시작하지 않고 진행 중인 켜기를 돌려준다.
  /// 구역 등록은 한 번만 하고 켠 시각을 덮어쓰지 않는다.
  Future<void> enableCourse(String courseId) {
    final running = _enabling;
    if (running != null) return running;
    if (activeCourseId == courseId) return Future.value();
    final f = _enableCourse(courseId);
    _enabling = f;
    notifyListeners();
    return f.whenComplete(() {
      _enabling = null;
      notifyListeners();
    });
  }

  Future<void> _enableCourse(String courseId) async {
    if (_storeBroken) {
      courseNotice = courseStoreBrokenNotice;
      notifyListeners();
      return;
    }
    SyncResult? attempt;
    if (sync != null) {
      // 이전 투어를 끝내지 못하면(저장 실패) 동기화하지 않고 멈춘다. 문구는 disableCourse가 둔다.
      if (activeCourseId != null && _ready && !await disableCourse(notify: false)) {
        notifyListeners();
        return;
      }
      final before = lastSync;
      await syncNow();
      // 이번에 동기화가 돌았으면(합친 것 포함) lastSync가 새 결과로 바뀐다.
      if (!identical(lastSync, before)) attempt = lastSync;
    }
    final g = bundle?.group(courseId);
    if (g == null) {
      final notice = !_ready
          ? courseStoreUnreadNotice
          : switch (attempt?.status) {
              null => null,
              SyncStatus.failed => courseOfflineNotice,
              SyncStatus.outdated => courseNeedsUpdateNotice,
              _ => courseUnavailableNotice,
            };
      if (notice != null) {
        courseNotice = notice;
        notifyListeners();
      }
      return;
    }
    final dest = g.spots.isEmpty ? null : g.spots.first.id;
    final startedAt = _now().toUtc();
    // 저장이 끝난 뒤에 메모리를 바꾼다. 중간에 실패하면 저장소를 이전 값으로 되돌리고 알린다
    // (화면은 '안내 중'인데 저장소·구역은 비어 있는 일이 없게).
    final prev = (activeCourseId, destinationSpotId, courseStartedAt);
    try {
      await store.saveActiveCourseId(courseId);
      await store.saveDestination(dest);
      await store.saveCourseStartedAt(startedAt);
    } on Object catch (e) {
      debugPrint('코스 켜기 저장 실패: ${e.runtimeType}');
      courseNotice = await _restoreCourseKeys(prev) ? courseSaveFailedNotice : courseStoreBrokenNotice;
      notifyListeners();
      return;
    }
    activeCourseId = courseId;
    destinationSpotId = dest;
    courseStartedAt = startedAt;
    // 코스를 바꾸면 돌고 있던 위치 서비스(이전 코스로 판정 중)를 멈추고 새 구역으로 시작한다.
    final before = headlessPorts.lookup(headlessPortName);
    // 멈추기 전에 있던 포트만 기록한다. 그 뒤 새 구역 안이라 새 헤드리스가 떴으면 새 포트라 다르다.
    if (await _registerZone(restart: true)) _retireHeadlessPort(before);
    notifyListeners();
    _startPrefetch(g);
  }

  /// 저장소의 켠 코스 세 값을 되돌린다. 되돌렸으면 true. 던지지 않는다.
  /// 되돌리지 못하면 저장소와 화면 상태가 어긋났을 수 있으므로(예: 화면은 꺼짐, 저장소는 켠 코스) 이번 실행에서는
  /// 동기화와 켜기를 막는다 (_ready를 내려 canSync가 거짓, _storeBroken으로 켜기 거절). 다음 실행은 저장소를 다시 읽는다.
  Future<bool> _restoreCourseKeys((String?, String?, DateTime?) v) async {
    try {
      await store.saveActiveCourseId(v.$1);
      await store.saveDestination(v.$2);
      await store.saveCourseStartedAt(v.$3);
      return true;
    } on Object catch (e) {
      debugPrint('켠 코스 저장 되돌리기 실패, 이번 실행에서 동기화·켜기를 막습니다: ${e.runtimeType}');
      _storeBroken = true;
      _ready = false;
      return false;
    }
  }

  /// B7: 켠 코스의 지점 사진과 표지 중 캐시에 없는 것만 뒤에서 받는다. 코스 켜기는 이것을 기다리지 않는다.
  /// 묶음(판정 데이터)을 바꾸지 않으므로 투어 중 동기화 금지에 걸리지 않는다.
  void _startPrefetch(BundleGroup g) {
    mediaPrefetch?.cancel();
    final m = media;
    mediaPrefetch = m?.prefetch(
      mediaPathsOf([g]),
      concurrency: SyncPolicy.mediaPrefetchConcurrency,
      timeout: SyncPolicy.mediaRequestTimeout,
    );
  }

  /// B7: bundle 전체(모든 코스의 사진과 표지)에 없는 캐시 파일과 .part를 지운다. 던지지 않는다.
  Future<void> _pruneMedia() async {
    final m = media, b = bundle;
    if (m == null || b == null) return;
    final removed = await m.prune(mediaPathsOf(b.groups));
    if (removed > 0) debugPrint('사진 캐시 $removed개 정리');
  }

  /// 화면이 안내(courseNotice)를 보여 주고 닫을 때.
  void clearCourseNotice() {
    if (courseNotice == null) return;
    courseNotice = null;
    notifyListeners();
  }

  /// 업데이트 안내 화면을 자동으로 띄워야 하는지 (이번 실행에서 아직 안 띄웠고 앱이 낮을 때).
  bool get shouldShowUpdateNotice => appOutdated && !updateNoticeShown;

  /// 업데이트 안내 화면을 띄웠다. 이번 실행에서는 다시 자동으로 띄우지 않는다 (배너는 남는다).
  void markUpdateNoticeShown() => updateNoticeShown = true;

  /// 코스 끄기. 성공하면 true. 던지지 않는다.
  /// 저장이 끝난 뒤에 메모리를 바꾼다. 저장에 실패하면 저장소를 이전 값으로 되돌리고, 켠 상태로 둔 채
  /// 안내 문구(courseDisableFailedNotice)를 띄우고 false.
  Future<bool> disableCourse({bool notify = true}) async {
    final prev = (activeCourseId, destinationSpotId, courseStartedAt);
    try {
      await store.saveActiveCourseId(null);
      await store.saveDestination(null);
      await store.saveCourseStartedAt(null);
    } on Object catch (e) {
      debugPrint('코스 끄기 저장 실패: ${e.runtimeType}');
      courseNotice = await _restoreCourseKeys(prev) ? courseDisableFailedNotice : courseStoreBrokenNotice;
      if (notify) notifyListeners();
      return false;
    }
    activeCourseId = null;
    destinationSpotId = null;
    courseStartedAt = null;
    // B7: 남은 사진 미리 받기를 멈춘다.
    mediaPrefetch?.cancel();
    mediaPrefetch = null;
    final before = headlessPorts.lookup(headlessPortName);
    try {
      await platform?.unregisterZone();
      zoneError = null;
      _retireHeadlessPort(before);
    } on Object catch (e) {
      zoneError = '$e';
    }
    if (notify) notifyListeners();
    return true;
  }

  /// 네이티브가 위치 서비스를 멈췄다: 그 전에 등록돼 있던 헤드리스 포트를 끝난 것으로 기록한다.
  void _retireHeadlessPort(SendPort? before) {
    if (platform == null || before == null) return;
    retiredHeadlessPort = before;
  }

  /// 디버그 빌드 전용: 시험 구역을 지금 위치 중심으로 등록한다 (집 근처 시험용).
  /// 반경은 rules.json tour_zone_margin_m. 등록에 쓴 좌표는 이 함수 밖으로 나가지 않고 저장하지도 않는다
  /// (OS 지오펜스에만 들어간다). 앱을 다시 켜면 켠 코스의 구역으로 바뀐다.
  /// 돌려주는 값: 위치 정확도(m). 실패하면 예외.
  Future<double> registerTestZoneHere() async {
    assert(kDebugMode, '디버그 빌드 전용');
    final p = platform, r = rules;
    if (p == null || r == null) throw StateError('위치 채널 또는 판정 상수가 없습니다');
    final pos = await p.getCurrentPosition();
    if (pos == null) throw StateError('지금 위치를 얻지 못했습니다');
    final before = headlessPorts.lookup(headlessPortName);
    await p.registerZone(TourZone(lat: pos.lat, lng: pos.lng, radiusM: r.tourZoneMarginM), restart: true);
    zoneError = null;
    _retireHeadlessPort(before);
    notifyListeners();
    return pos.accuracyM;
  }

  /// 저장된 설정을 읽는다. 실패하면 settings는 그대로(처음이면 기본값) 두고 settingsUnread를 켠다.
  Future<bool> _loadSettings() async {
    try {
      settings = await store.loadSettings();
      settingsUnread = false;
      return true;
    } on Object catch (e) {
      settingsUnread = true;
      debugPrint('설정을 읽지 못해 기본값으로 동작합니다: ${e.runtimeType}');
      return false;
    }
  }

  /// 사용자가 지점 목록에서 목적지를 직접 고른다 (켠 코스의 지점만). 성공하면 true. 던지지 않는다.
  /// 안내 중이면 헤드리스 판정에 요청한다 (헤드리스가 판정기에 넣고 저장한다. 사용자 선택이 이긴다).
  /// 저장하지 못하면 목적지를 그대로 두고 안내 문구(destinationSaveFailedNotice)를 띄우고 false.
  Future<bool> chooseDestination(String spotId) async {
    if (activeCourse?.spots.any((s) => s.id == spotId) != true) return false;
    try {
      final r = tourRequests;
      if (r == null) {
        await store.saveDestination(spotId);
      } else {
        await r.setDestination(spotId, writeDirect: () => store.saveDestination(spotId));
      }
    } on Object catch (e) {
      debugPrint('목적지 저장 실패: ${e.runtimeType}');
      courseNotice = destinationSaveFailedNotice;
      notifyListeners();
      return false;
    }
    destinationSpotId = spotId;
    notifyListeners();
    return true;
  }

  /// 헤드리스 판정이 저장소에 쓴 값(목적지 넘김, 표시 시각)을 화면 상태로 다시 읽는다.
  /// 앱이 앞으로 올 때와 길 안내를 열기 직전에 부른다. 설정을 읽지 못했던 상태면 설정도 다시 읽어 본다.
  Future<void> reloadTourState() async {
    if (settingsUnread && await _loadSettings()) notifyListeners();
    final dest = await store.loadDestination();
    final shown = await store.loadLastShown();
    if (dest == destinationSpotId && mapEquals(shown, lastShown)) return;
    destinationSpotId = dest;
    lastShown = shown;
    notifyListeners();
  }

  /// 지금 길 안내 목적지로 카카오내비(없으면 카카오맵)를 연다. 목적지나 길 안내 연결이 없으면 null.
  Future<GuideOutcome?> guideToDestination() async {
    final guide = routeGuide;
    if (guide == null) return null;
    await reloadTourState();
    final g = activeCourse;
    final id = destinationSpotId;
    if (g == null || id == null) return null;
    for (final s in g.spots) {
      if (s.id == id) return guide.start(GuideDestination(spotId: s.id, name: s.name, lat: s.lat, lng: s.lng));
    }
    return null;
  }

  /// 설정 화면의 '본 지점 기록 초기화' (디버그 화면에서도 쓴다): 지점별 마지막 표시 시각을 지운다. 재알림 대기가 풀린다.
  /// 안내 중이면 헤드리스 판정에 요청한다 (헤드리스가 요청을 처리하는 순간까지의 기록을 지우고 판정기를 다시 만든다.
  /// 위치를 처리하는 도중에 끼어들지 않아 지운 기록이 되살아나지 않는다). 성공하면 true. 던지지 않는다.
  Future<bool> clearLastShown() async {
    try {
      final r = tourRequests;
      if (r == null) {
        await store.saveLastShown(const {});
      } else {
        await r.resetShown(writeDirect: () => store.saveLastShown(const {}));
      }
    } on Object catch (e) {
      debugPrint('본 지점 기록 초기화 실패: ${e.runtimeType}');
      return false;
    }
    lastShown = {};
    notifyListeners();
    return true;
  }

  /// 설정 바꾸기. 저장한 뒤에 메모리를 바꾼다. 저장에 실패하면 그대로 두고 false. 던지지 않는다.
  /// 저장된 설정을 읽지 못한 상태면 먼저 다시 읽고, 그래도 못 읽으면 바꾸지 않는다 (false).
  Future<bool> updateSettings(AppSettings next) async {
    if (settingsUnread && !await _loadSettings()) return false;
    if (next == settings) return true;
    try {
      await store.saveSettings(next);
    } on Object catch (e) {
      debugPrint('설정 저장 실패: ${e.runtimeType}');
      return false;
    }
    settings = next;
    notifyListeners();
    return true;
  }
}

/// 알림 권한 (flutter_local_notifications를 감싼다).
class NotificationPermissions {
  const NotificationPermissions({required this.request, required this.enabled});
  final Future<bool> Function() request;
  final Future<bool?> Function() enabled;
}

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);

  static AppState of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
}

extension on Stopwatch {
  /// 흐른 시간을 돌려주는 함수 (AppState 단조 시계 기본값).
  Duration Function() get elapsedFn => () => elapsed;
}
