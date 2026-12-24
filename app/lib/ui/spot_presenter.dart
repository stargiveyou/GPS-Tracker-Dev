// 화면 쪽 지점 표시 (M3 B1): 인앱 토스트·진동, 지점 설명 카드(바텀시트), 자동 열기.
//
// 판정은 하지 않는다. 헤드리스 판정 엔진이 화면에 맡긴 표시(SpotOffer, lib/background/ui_bridge.dart)와
// 알림 탭만 받아 보여 준다. 상태(토스트, 열린 카드, 현재 위치)는 메모리에만 있고 저장하지 않는다.
//
// 자동 열기: 앱이 앞에 있고, 센서 속도가 주행 기준(rules.json driving_speed_kmh) 미만이고, 판정 종류도
// toastAndPage일 때만 카드를 연다. 센서 속도를 모르면 주행 중으로 보고 열지 않는다 (토스트만).
// 동승자 모드(설정, M3 B4)면 속도와 상관없이 (주행 중이거나 속도를 몰라도) 카드를 자동으로 연다.
// 설정의 진동이 꺼져 있으면 토스트 진동을 울리지 않는다. 알림이 꺼져 있으면 화면 대신 띄울 알림을 띄우지 않는다
// (의도한 0건, suppressedNotificationCount).
// 카드가 이미 열려 있으면(자동이든 사용자가 열었든) 자동 열기로 내용을 바꾸지 않는다 (읽고 있을 수 있다).
// 새 지점은 토스트로만 알리고, 토스트를 누르면 카드 내용이 바뀐다. 직접 누른 요청(토스트·알림)은 내용을 바꾼다.
//
// 토스트는 차례로 보여 준다. 새 토스트가 아직 보여 주지 않은 토스트를 지우지 않고 뒤에 줄을 선다.
// 줄을 선 토스트가 있으면 지금 토스트는 DisplayPolicy.toastQueuedDuration만 보여 주고 넘긴다.
// 줄의 상한은 켠 코스의 지점 수다 (방어용. 넘치는 것은 시스템 알림으로 보낸다).
// 진동은 토스트를 화면에 보여 줄 때 울린다 (줄에 넣을 때가 아니다).
//
// 앱이 뒤로 가면(resumed가 아니게 되면) 아직 보여 주지 않은 토스트는 하나씩 시스템 알림으로 넘긴다.
// 그 순간 보이던 토스트는 이미 표시한 것으로 본다 (알림을 다시 띄우지 않는다). 한 표시는 토스트나 알림 중 하나로만 나간다.
//
// 설명 본문 재생 (M6 D1, body_reader.dart): 카드의 지점마다 '본문 듣기' 버튼. 여기서는 언제 멈출지를 정한다.
//   카드 닫기, 다른 지점 카드 열기, 새 지점 표시(헤드리스 offer·grant), 앱이 뒤로 감(resumed가 아님: claim 기준과
//   같다. 뒤에 있으면 헤드리스가 음성을 읽으므로 본문을 남겨 두면 겹친다), 켠 코스가 바뀜(끄기·바꾸기).
//   버튼의 주행 판단([bodyDriving], 리더 결정 2026-12-17, 검수 권고 2 반영):
//     - 헤드리스가 넘긴 마지막 위치가 SpeechPolicy.bodySpeedMaxAge 안이면, 추적 중이든 아니든 그 센서 속도로
//       isDrivingForDisplay를 그대로 쓴다. 주행 중에 구역을 막 벗어났으면 꺼져 있다가 그 시간이 지나면 켜진다.
//     - 최근 위치가 없고 추적 중이면 속도를 모르는 것으로 본다 (주행 중, 동승자 모드면 가능). 터널, 신호 끊김, 구역에
//       들어간 직후 첫 위치 전.
//     - 최근 위치가 없고 추적하지 않으면(투어 꺼짐, 투어 구역 밖) 켠다. 앱이 위치를 받지 않아 주행 여부를 알 수 없고,
//       페이지는 어차피 손으로 연다 (자동 열기 금지 규칙과 상관없음). 집에서 다시 보기, 투어가 끝난 뒤.
//     - '추적 중' = 켠 코스가 있고 헤드리스 요청 포트(ui_bridge.dart headlessPortName)가 등록돼 있으며, 그 포트가
//       코스 끄기·바꾸기로 네이티브가 멈춘 헤드리스의 것(AppState.retiredHeadlessPort)이 아니다. 헤드리스는
//       시작하자마자(저장소를 읽기 전, 첫 위치 전) 이 포트를 등록하고, 구역 이탈로 위치 서비스 중지를 요청하거나 시작에
//       실패하면 지운다 (BackgroundRunner._requestStop, startBackground). 코스 끄기·바꾸기에서는 네이티브가 엔진을
//       지워 이름이 남으므로 화면이 멈추기 전 포트를 기억해 가린다. 새 저장 키는 없다.
import 'dart:async';
import 'dart:isolate' show SendPort;

import 'package:flutter/services.dart' show HapticFeedback;
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../background/display_rules.dart';
import '../background/notifications.dart';
import '../background/speech.dart' show BodySpeechEngine, NoSpeechFocus, SpeechFocus;
import '../background/ui_bridge.dart';
import '../config/display_policy.dart';
import '../config/speech_policy.dart';
import '../data/bundle.dart';
import '../data/local_store.dart' show AppSettings;
import '../judge/geo.dart';
import '../judge/models.dart' show ShowKind;
import '../judge/rules.dart';
import 'body_reader.dart';
import 'debug_overlay.dart';
import 'speech_text.dart';
import 'spot_image_view.dart';

/// 화면 위쪽에 잠깐 뜨는 지점 안내. 앱이 뒤로 가 보여 주지 못하면 같은 내용으로 알림을 띄운다.
class SpotToast {
  const SpotToast(this.offer);
  final SpotOffer offer;
  List<String> get spotIds => offer.spotIds;
  String get title => offer.title;
  String get body => offer.body;
}

class SpotPresenter extends ChangeNotifier {
  SpotPresenter({
    required this.isForeground,
    required this.rules,
    required this.bundle,
    String? Function()? activeCourseId,
    this.notifier,
    void Function()? vibrate,
    this.toastDuration = DisplayPolicy.toastDuration,
    this.toastQueuedDuration = DisplayPolicy.toastQueuedDuration,
    AppSettings Function()? settings,
    BodySpeechEngine? bodyEngine,
    SpeechFocus bodyFocus = const NoSpeechFocus(),
    Listenable? courseChanges,
    DateTime Function()? now,
    this.headlessPorts = const IsolatePortDirectory(),
    SendPort? Function()? retiredHeadlessPort,
  })  : assert(toastQueuedDuration <= toastDuration),
        settings = settings ?? (() => const AppSettings()),
        _activeCourseId = activeCourseId ?? (() => null),
        _vibrate = vibrate ?? HapticFeedback.vibrate,
        _now = now ?? DateTime.now,
        _retiredHeadlessPort = retiredHeadlessPort ?? (() => null),
        _courseChanges = courseChanges {
    bodyReader = bodyEngine == null
        ? null
        : BodyReader(engine: bodyEngine, focus: bodyFocus, isDriving: bodyDriving, isForeground: isForeground);
    _lastCourseId = _activeCourseId();
    courseChanges?.addListener(_onCourseMaybeChanged);
  }

  /// 앱 화면 상태(AppState)에 붙인 기본 구성. [bodyEngine]이 있으면 카드에 '본문 듣기' 버튼을 둔다 (M6 D1).
  factory SpotPresenter.forApp(
    AppState app, {
    SpotNotifier? notifier,
    bool Function()? isForeground,
    BodySpeechEngine? bodyEngine,
    SpeechFocus bodyFocus = const NoSpeechFocus(),
  }) =>
      SpotPresenter(
        isForeground: isForeground ?? appIsForeground,
        rules: () => app.rules,
        bundle: () => app.bundle,
        activeCourseId: () => app.activeCourseId,
        notifier: notifier,
        settings: () => app.settings,
        bodyEngine: bodyEngine,
        bodyFocus: bodyFocus,
        courseChanges: app,
        headlessPorts: app.headlessPorts,
        retiredHeadlessPort: () => app.retiredHeadlessPort,
      );

  /// 지금 앱이 화면 앞에 있는지. 생명주기를 아직 모르면(첫 프레임 전) 아니라고 본다 (알림 쪽으로).
  static bool appIsForeground() => WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  final bool Function() isForeground;
  /// 판정 상수 (자동 열기의 주행 기준). 화면 상태에서 읽는다.
  final Rules? Function() rules;

  /// 카드 내용을 찾을 bundle.
  final Bundle? Function() bundle;
  final String? Function() _activeCourseId;
  String? Function() get activeCourseId => _activeCourseId;

  /// 화면에 맡겨졌는데 그 사이 앱이 뒤로 갔을 때 띄울 시스템 알림. 테스트에서는 가짜.
  final SpotNotifier? notifier;

  /// 앱 설정 (알림, 진동, 동승자 모드). 화면 상태(AppState.settings)에서 읽는다.
  final AppSettings Function() settings;
  final void Function() _vibrate;
  final Duration toastDuration;

  /// 뒤에 줄을 선 토스트가 있을 때 지금 토스트를 보여 주는 최소 시간.
  final Duration toastQueuedDuration;

  /// 지금 보이는 토스트. 없으면 null.
  SpotToast? toast;

  /// 아직 보여 주지 않은 토스트 (온 순서).
  final _pendingToasts = <SpotToast>[];
  List<SpotToast> get pendingToasts => List.unmodifiable(_pendingToasts);
  Timer? _toastTimer;
  Timer? _toastMinTimer;
  bool _toastMinElapsed = false;

  /// 열려 있는(또는 열 차례인) 카드의 지점들. 닫혀 있으면 null.
  List<String>? cardSpotIds;

  /// 카드를 열어 달라는 요청 수. 화면 루트(SpotDisplayHost)가 바뀌면 바텀시트를 연다.
  int cardRequests = 0;

  /// 헤드리스가 넘긴 마지막 위치 (카드의 현재 거리, 길 안내 패널의 방향·거리). 메모리에만 둔다.
  UiPosition? position;

  /// 위치가 바뀔 때마다 알린다 (길 안내 패널용. presenter 전체를 다시 그리지 않게 따로 둔다).
  final positionListenable = ValueNotifier<UiPosition?>(null);

  /// 이번 실행에서 받은 토스트 수(보였거나 줄을 선 것), 화면에 보여 준 토스트 수, 화면 대신 띄운 알림 수
  /// (디버그·테스트용, 저장하지 않는다).
  int toastCount = 0;
  int toastShownCount = 0;
  int fallbackNotificationCount = 0;

  /// 화면 대신 알림을 띄워야 했는데 알림 설정이 꺼져 있어 띄우지 않은 수 (의도한 0건).
  int suppressedNotificationCount = 0;

  /// 설명 본문 재생 (M6 D1). 본문 엔진이 없으면(테스트·데스크톱) null이고 버튼도 없다.
  late final BodyReader? bodyReader;
  final DateTime Function() _now;
  final Listenable? _courseChanges;
  String? _lastCourseId;

  /// [position]을 받은 시각 (본문 재생 버튼의 속도가 오래됐는지 보는 데만 쓴다. 메모리에만).
  DateTime? _positionAt;
  Timer? _speedStaleTimer;

  /// 헤드리스 요청 포트를 찾을 이름 목록 (위치 추적 중인지 보는 데만 쓴다).
  final PortDirectory headlessPorts;

  /// 코스 끄기·바꾸기로 네이티브가 멈춘 헤드리스의 요청 포트 (AppState.retiredHeadlessPort). 이름이 이것을 가리키면
  /// 남은 이름이다.
  final SendPort? Function() _retiredHeadlessPort;

  /// 위치 추적 중인지: 켠 코스가 있고 헤드리스 판정 엔진이 돌고 있다(요청 포트가 등록돼 있다). 코스 끄기·바꾸기로
  /// 네이티브가 엔진을 지우면 Dart의 stop이 돌지 않아 이름이 남는다. 그 포트는 [_retiredHeadlessPort]로 가린다
  /// (이름은 지우지 않는다: 새 헤드리스의 이름을 지우는 경쟁이 없게). 그 밖에 헤드리스가 죽으며 이름을 남긴 드문 경우
  /// (프로세스가 살아 있는 채 엔진만 지워짐)에는 추적 중으로 본다 (버튼이 꺼지는 안전한 쪽).
  bool get tourTracking {
    if (_activeCourseId() == null) return false;
    final port = headlessPorts.lookup(headlessPortName);
    return port != null && port != _retiredHeadlessPort();
  }

  /// 본문 재생 버튼의 주행 판단 (리더 결정 2026-12-14·17, 검수 권고 2). isDrivingForDisplay를 그대로 쓴다: 판정
  /// 종류는 따지지 않고(toastAndPage로 넘김) 센서 속도와 동승자 모드만 본다.
  /// - 마지막 위치가 SpeechPolicy.bodySpeedMaxAge 안이면 추적 여부와 상관없이 그 속도로 판단한다.
  /// - 최근 위치가 없고 추적 중이면 속도를 모르는 것으로 본다 (주행 중).
  /// - 최근 위치가 없고 추적하지 않으면 주행이 아니다 (켠다).
  bool bodyDriving() {
    final p = position, at = _positionAt;
    final fresh = p != null && at != null && _now().difference(at) <= SpeechPolicy.bodySpeedMaxAge;
    if (!fresh && !tourTracking) return false;
    return isDrivingForDisplay(
      rules: rules(),
      kind: ShowKind.toastAndPage,
      sensorSpeedMps: fresh ? p.speedMps : null,
      passengerMode: settings().passengerMode,
    );
  }

  /// 헤드리스가 새 지점 표시를 넘겨 왔다 (UiSpotReceiver.onOffer, claim·decline 전). 본문 재생을 멈춘다.
  void onSpotOffered(SpotOffer o) => _stopBody(BodyStopReason.proximity);

  /// 앱이 앞(resumed)이 아니게 됐다. 줄을 선 토스트를 알림으로 넘기고 본문 재생을 멈춘다.
  void onLeftForeground() {
    _stopBody(BodyStopReason.background);
    flushPendingToNotifications();
  }

  void _stopBody(BodyStopReason reason) {
    final r = bodyReader;
    if (r != null) unawaited(r.stop(reason));
  }

  /// 켠 코스가 바뀌었으면(끄기·바꾸기) 본문 재생을 멈추고, 버튼의 추적 판단이 바뀌었을 수 있어 다시 그린다.
  void _onCourseMaybeChanged() {
    final now = _activeCourseId();
    if (now == _lastCourseId) return;
    _lastCourseId = now;
    _stopBody(BodyStopReason.courseOff);
    notifyListeners();
  }

  /// 헤드리스가 이 표시를 화면에 맡겼다. 한 번만 보여 준다:
  /// 앞이면 토스트+진동(+자동 열기), 그 사이 뒤로 갔으면 시스템 알림.
  void handleGranted(SpotOffer o) {
    // 새 지점 표시가 본문 재생을 이긴다 (offer에서 이미 멈췄어도 한 번 더, 멱등).
    _stopBody(BodyStopReason.proximity);
    if (!isForeground()) {
      _notifyInstead(o);
      return;
    }
    _enqueueToast(SpotToast(o));
    // 카드가 열려 있으면 자동으로 바꾸지 않는다. 토스트를 누르면 바뀐다.
    if (shouldAutoOpen(o) && cardSpotIds == null) openCard(o.spotIds);
  }

  /// 앱이 앞에 있다는 전제에서, 카드를 자동으로 열지. 헤드리스의 음성 판단과 같은 함수(isDrivingForDisplay)를 쓴다.
  bool shouldAutoOpen(SpotOffer o) => !isDrivingForDisplay(
        rules: rules(),
        kind: o.kind,
        sensorSpeedMps: o.sensorSpeedMps,
        passengerMode: settings().passengerMode,
      );

  /// 토스트 대신 시스템 알림 (앱이 뒤에 있을 때). 한 표시에 한 번만 부른다.
  void _notifyInstead(SpotOffer o) {
    final n = notifier;
    assert(n != null, '화면이 맡은 표시를 알림으로 넘기려면 notifier가 있어야 한다 (없으면 표시가 사라진다)');
    final s = settings();
    if (!s.notifications) {
      suppressedNotificationCount++;
      return;
    }
    fallbackNotificationCount++;
    unawaited(n
        ?.showSpot(
          spotId: o.spotId,
          title: o.title,
          body: o.body,
          kind: o.kind,
          spotIds: o.spotIds,
          sensorSpeedMps: o.sensorSpeedMps,
          vibrate: s.vibration,
        )
        .catchError((Object e) {
          debugPrint('화면 쪽 알림 실패: ${e.runtimeType}');
          return SpotShowResult.background;
        }));
  }

  /// 토스트 줄 상한: 켠 코스의 지점 수 (없으면 bundle 전체 지점 수). 적어도 1.
  int get toastQueueLimit {
    final b = bundle();
    final n = b?.group(_activeCourseId())?.spots.length ??
        b?.groups.fold<int>(0, (sum, g) => sum + g.spots.length) ??
        0;
    return n < 1 ? 1 : n;
  }

  void _enqueueToast(SpotToast t) {
    toastCount++;
    if (toast == null) {
      _show(t);
      return;
    }
    if (_pendingToasts.length >= toastQueueLimit) {
      // 방어용. 지점마다 한 번만 알리므로 보통은 닿지 않는다. 버리지 않고 알림으로 보낸다 (둘 다 0이 되지 않게).
      _notifyInstead(t.offer);
      return;
    }
    _pendingToasts.add(t);
    // 지금 토스트가 최소 시간을 이미 채웠으면 바로 넘긴다. 아니면 최소 시간이 차는 대로 넘긴다.
    if (_toastMinElapsed) dismissToast();
  }

  void _show(SpotToast t) {
    _cancelToastTimers();
    toast = t;
    if (settings().vibration) _vibrate();
    toastShownCount++;
    _toastMinElapsed = false;
    _toastTimer = Timer(toastDuration, dismissToast);
    _toastMinTimer = Timer(toastQueuedDuration, () {
      _toastMinElapsed = true;
      if (_pendingToasts.isNotEmpty) dismissToast();
    });
    notifyListeners();
  }

  void _cancelToastTimers() {
    _toastTimer?.cancel();
    _toastMinTimer?.cancel();
    _toastTimer = null;
    _toastMinTimer = null;
  }

  /// 지금 토스트를 내리고, 줄을 선 토스트가 있으면 다음 것을 보여 준다.
  /// 앱이 뒤에 있으면 다음 것을 보여 주지 않고 남은 줄을 알림으로 넘긴다 (생명주기 알림보다 타이머가 먼저 돌 때 대비).
  void dismissToast() {
    if (toast == null && _pendingToasts.isEmpty) return;
    if (_pendingToasts.isNotEmpty && !isForeground()) flushPendingToNotifications();
    if (_pendingToasts.isNotEmpty) {
      _show(_pendingToasts.removeAt(0));
      return;
    }
    _cancelToastTimers();
    toast = null;
    notifyListeners();
  }

  /// 앱이 뒤로 갔다. 아직 보여 주지 않은 토스트를 온 순서대로 하나씩 시스템 알림으로 넘긴다.
  /// 지금 보이는 토스트는 이미 표시한 것으로 보고 그대로 둔다 (시간이 되면 내려간다).
  void flushPendingToNotifications() {
    if (_pendingToasts.isEmpty) return;
    final rest = List.of(_pendingToasts);
    _pendingToasts.clear();
    for (final t in rest) {
      _notifyInstead(t.offer);
    }
    notifyListeners();
  }

  /// 테스트 정리용: 토스트를 모두 내린다 (줄 포함, 알림으로 넘기지 않는다). 제품 코드에서는 부르지 않는다
  /// (줄을 선 토스트가 토스트도 알림도 없이 사라진다).
  @visibleForTesting
  void clearToastsForTest() {
    _pendingToasts.clear();
    dismissToast();
  }

  /// 토스트를 누르면 그 지점 카드를 연다 (열린 카드가 있으면 내용을 바꾼다). 다음 토스트로 넘어간다.
  void tapToast() {
    final t = toast;
    if (t == null) return;
    dismissToast();
    openCard(t.spotIds);
  }

  /// 알림을 누르면 그 지점(묶음이면 묶음 전체) 카드를 연다.
  void openCardForSpot(String spotId) => openCard([spotId]);

  void openCard(List<String> spotIds) {
    final open = cardSpotIds;
    // 열린 카드의 내용이 다른 지점으로 바뀌면 본문 재생을 멈춘다 (같은 지점을 다시 열면 그대로).
    if (open != null && !_sameSpots(open, spotIds)) _stopBody(BodyStopReason.otherCard);
    cardSpotIds = spotIds;
    cardRequests++;
    _armSpeedStale();
    notifyListeners();
  }

  static bool _sameSpots(List<String> a, List<String> b) => a.length == b.length && a.toSet().containsAll(b);

  /// 바텀시트가 닫혔다.
  void cardClosed() {
    _stopBody(BodyStopReason.cardClosed);
    if (cardSpotIds == null) return;
    cardSpotIds = null;
    _armSpeedStale(); // 닫혔으니 끈다
    notifyListeners();
  }

  void updatePosition(UiPosition p) {
    position = p;
    _positionAt = _now();
    positionListenable.value = p;
    // 카드가 열려 있을 때만 다시 그린다 (거리 갱신, 본문 재생 버튼의 주행 판단).
    if (cardSpotIds != null) notifyListeners();
    _armSpeedStale();
  }

  /// 위치가 더 오지 않으면(헤드리스 멈춤) 속도가 오래돼 버튼 판단이 바뀐다. 그때 카드를 다시 그린다 (버튼이 보일 때만).
  void _armSpeedStale() {
    _speedStaleTimer?.cancel();
    _speedStaleTimer = null;
    final at = _positionAt;
    if (bodyReader == null || cardSpotIds == null || at == null) return;
    final left = SpeechPolicy.bodySpeedMaxAge - _now().difference(at);
    if (left.isNegative) return;
    _speedStaleTimer = Timer(left + const Duration(milliseconds: 1), () {
      if (cardSpotIds != null) notifyListeners();
    });
  }

  /// 카드에 보일 지점들: 같은 코스에서, 같은 cluster_key 묶음이면 묶음 전체를, 코스 순서대로.
  /// 켠 코스를 먼저 찾고, 없으면 bundle의 다른 코스에서 찾는다.
  List<BundleSpot> cardSpots(List<String> spotIds) {
    final b = bundle();
    if (b == null || spotIds.isEmpty) return const [];
    final active = b.group(_activeCourseId());
    final groups = [?active, ...b.groups.where((g) => g.id != active?.id)];
    for (final g in groups) {
      final first = g.spots.where((s) => s.id == spotIds.first).firstOrNull;
      if (first == null) continue;
      final key = first.clusterKey;
      final ids = spotIds.toSet();
      // g.spots는 코스 순서다.
      return [
        for (final s in g.spots)
          if (key != null ? s.clusterKey == key : ids.contains(s.id)) s,
      ];
    }
    return const [];
  }

  /// 지금 위치에서 지점까지 거리(m). 위치를 모르면 null.
  double? distanceTo(BundleSpot s) {
    final p = position;
    return p == null ? null : haversineM(p.lat, p.lng, s.lat, s.lng);
  }

  @override
  void dispose() {
    _cancelToastTimers();
    _speedStaleTimer?.cancel();
    _courseChanges?.removeListener(_onCourseMaybeChanged);
    bodyReader?.dispose();
    positionListenable.dispose();
    super.dispose();
  }
}

/// 거리 표시. 1km 미만은 m, 그 이상은 소수 한 자리 km.
String formatDistance(double m) => m < 1000 ? '${m.round()}m' : '${(m / 1000).toStringAsFixed(1)}km';

/// 앱 루트에 두는 표시 자리: 위쪽 토스트, 카드(바텀시트) 열기. 어떤 화면 위에서든 뜬다.
/// MaterialApp.builder에서 Navigator(child)를 감싼다.
class SpotDisplayHost extends StatefulWidget {
  const SpotDisplayHost({
    super.key,
    required this.presenter,
    required this.navigatorKey,
    required this.child,
    this.debugOverlay,
  });

  final SpotPresenter presenter;

  /// 디버그 오버레이 (M3 B3). 있으면 화면 위쪽에 그리고(꺼져 있으면 아무것도 그리지 않음) 디버그 화면에 내려 준다.
  final DebugOverlayController? debugOverlay;
  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;

  @override
  State<SpotDisplayHost> createState() => _SpotDisplayHostState();
}

class _SpotDisplayHostState extends State<SpotDisplayHost> with WidgetsBindingObserver {
  // late 초기화식은 처음 읽을 때 계산되므로 쓰지 않는다 (첫 요청을 이미 본 것으로 착각한다).
  late int _handledRequests;
  bool _sheetOpen = false;

  @override
  void initState() {
    super.initState();
    _handledRequests = widget.presenter.cardRequests;
    widget.presenter.addListener(_onChange);
    WidgetsBinding.instance.addObserver(this);
    // 앱이 알림 탭으로 열려 host가 생기기 전에 요청이 있었으면 첫 프레임 뒤에 연다.
    if (widget.presenter.cardSpotIds != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_sheetOpen && widget.presenter.cardSpotIds != null) _openSheet();
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.presenter.removeListener(_onChange);
    super.dispose();
  }

  /// 앱이 앞(resumed)이 아니게 되면 줄을 선 토스트를 알림으로 넘긴다. 화면 쪽 '앞' 판단(resumed)과 같은 기준이다.
  /// 본문 재생도 여기서 멈춘다 (M6 D1).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) widget.presenter.onLeftForeground();
  }

  void _onChange() {
    final p = widget.presenter;
    if (p.cardRequests != _handledRequests) {
      _handledRequests = p.cardRequests;
      // 이미 열려 있으면 내용만 바뀐다 (카드가 presenter를 듣는다).
      if (!_sheetOpen) _openSheet();
    }
    if (mounted) setState(() {});
  }

  void _openSheet() {
    final ctx = widget.navigatorKey.currentState?.overlay?.context;
    if (ctx == null) return;
    _sheetOpen = true;
    showModalBottomSheet<void>(
      context: ctx,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => SpotCard(presenter: widget.presenter),
    ).whenComplete(() {
      _sheetOpen = false;
      widget.presenter.cardClosed();
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.presenter.toast;
    final overlay = widget.debugOverlay;
    final stack = Stack(children: [
      widget.child,
      // 디버그 오버레이는 토스트 아래에 그린다 (토스트를 가리지 않는다). 카드가 열려 있으면 카드 위쪽에서 요약만.
      if (overlay != null)
        Positioned.fill(
          child: DebugOverlayView(
            controller: overlay,
            bundle: widget.presenter.bundle,
            activeCourseId: widget.presenter.activeCourseId,
            cardOpen: widget.presenter.cardSpotIds != null,
          ),
        ),
      if (t != null)
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: SafeArea(child: SpotToastView(toast: t, onTap: widget.presenter.tapToast)),
        ),
    ]);
    final scoped = SpotScope(presenter: widget.presenter, child: stack);
    return overlay == null ? scoped : DebugOverlayScope(controller: overlay, child: scoped);
  }
}

/// 화면(다시 보기, 길 안내 패널)이 카드를 열고 현재 위치를 읽도록 presenter를 내려 준다.
/// 바뀔 때 다시 그리지 않는다 (필요한 화면이 직접 듣는다).
class SpotScope extends InheritedWidget {
  const SpotScope({super.key, required this.presenter, required super.child});

  final SpotPresenter presenter;

  static SpotPresenter? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<SpotScope>()?.presenter;

  @override
  bool updateShouldNotify(SpotScope old) => !identical(old.presenter, presenter);
}

class SpotToastView extends StatelessWidget {
  const SpotToastView({super.key, required this.toast, required this.onTap});

  final SpotToast toast;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Material(
        elevation: 6,
        borderRadius: BorderRadius.circular(12),
        color: theme.colorScheme.primaryContainer,
        child: InkWell(
          key: const ValueKey('spot-toast'),
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              const Icon(Icons.place_outlined),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(toast.title, style: theme.textTheme.titleMedium),
                  if (toast.body.isNotEmpty) Text(toast.body, maxLines: 2, overflow: TextOverflow.ellipsis),
                ]),
              ),
              const Icon(Icons.chevron_right),
            ]),
          ),
        ),
      ),
    );
  }
}

/// 지점 설명 카드 내용: 지점마다 이름, 현재 거리, 요약, 본문, 사진. 묶음이면 코스 순서로 여러 지점.
class SpotCard extends StatelessWidget {
  const SpotCard({super.key, required this.presenter});

  final SpotPresenter presenter;

  @override
  Widget build(BuildContext context) {
    final media = AppScope.of(context).media;
    final reader = presenter.bodyReader;
    return ListenableBuilder(
      listenable: reader == null ? presenter : Listenable.merge([presenter, reader]),
      builder: (context, _) {
        final spots = presenter.cardSpots(presenter.cardSpotIds ?? const []);
        final theme = Theme.of(context);
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
          child: SafeArea(
            child: spots.isEmpty
                ? const Padding(padding: EdgeInsets.all(24), child: Text('지점을 찾을 수 없습니다'))
                : ListView(
                    key: const ValueKey('spot-card'),
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                    children: [
                      for (final (i, s) in spots.indexed) ...[
                        if (i > 0) const Divider(height: 32),
                        Text('${s.code}  ${s.name}', style: theme.textTheme.titleLarge),
                        const SizedBox(height: 4),
                        Text(
                          switch (presenter.distanceTo(s)) {
                            final d? => '현재 거리 약 ${formatDistance(d)}',
                            null => '현재 거리: 위치 정보 없음',
                          },
                          style: theme.textTheme.bodySmall,
                        ),
                        if (s.summary.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(s.summary, style: theme.textTheme.titleSmall),
                          ),
                        // 본문 듣기 (M6 D1): 읽을 글이 있는 지점에만.
                        if (reader != null && markdownToSpeech(s.body).isNotEmpty)
                          BodyListenButton(reader: reader, spotId: s.id, body: s.body),
                        if (s.body.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(s.body)),
                        if (media != null)
                          for (final img in s.images)
                            Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: SpotImageView(image: img, cache: media),
                            ),
                      ],
                    ],
                  ),
          ),
        );
      },
    );
  }
}
