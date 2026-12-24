// 화면 정리 (M3 B4): 시작 화면 → 메인 화면 → 다시 보기 → 카드, 길 안내 패널, 설정 화면과 설정의 효과.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:proximity_guide/app_state.dart';
import 'package:proximity_guide/background/ui_bridge.dart';
import 'package:proximity_guide/config/rules_loader.dart';
import 'package:proximity_guide/data/bundle.dart';
import 'package:proximity_guide/data/local_store.dart';
import 'package:proximity_guide/judge/geo.dart';
import 'package:proximity_guide/judge/models.dart';
import 'package:proximity_guide/main.dart';
import 'package:proximity_guide/ui/debug_overlay.dart';
import 'package:proximity_guide/ui/main_screen.dart';
import 'package:proximity_guide/ui/spot_presenter.dart';

import '../background/background_test.dart' show FakeNotifier;
import '../judge/synth.dart';

/// 공개 코스 두 개 (목록이 보이게). 두 번째는 예제 코스의 사본.
Bundle twoCourses() {
  final j = exampleBundle.toJson();
  final g = (j['groups'] as List).first as Map<String, dynamic>;
  final g2 = Map<String, dynamic>.of(g)
    ..['id'] = 'course-copy'
    ..['title'] = '복사 코스'
    ..['sort_order'] = 2;
  j['groups'] = [g, g2];
  return Bundle.fromJson(j);
}

BundleSpot bspot(String code) => exampleBundle.groups.single.spots.firstWhere((s) => s.code == code);
String heading(String code) => '$code  ${bspot(code).name}';

void main() {
  late MemoryStore kv;
  late LocalStore store;
  late AppState state;
  late SpotPresenter presenter;
  late FakeNotifier uiNotifier;
  late DebugOverlayController overlay;
  late int vibrations;
  late bool foreground;

  final cardFinder = find.byKey(const ValueKey('spot-card'));
  Finder inCard(String text) => find.descendant(of: cardFinder, matching: find.text(text));
  String textOf(WidgetTester tester, String key) => tester.widget<Text>(find.byKey(ValueKey(key))).data!;

  Future<void> start(WidgetTester tester, {bool enable = false, MemoryStore? kvOverride}) async {
    kv = kvOverride ?? MemoryStore();
    store = LocalStore(kv);
    await store.saveBundle(twoCourses());
    state = AppState(store: store, sync: null, loadRules: loadRules, appVersion: '1.0.0');
    vibrations = 0;
    foreground = true;
    uiNotifier = FakeNotifier();
    presenter = SpotPresenter(
      isForeground: () => foreground,
      rules: () => state.rules,
      bundle: () => state.bundle,
      activeCourseId: () => state.activeCourseId,
      notifier: uiNotifier,
      vibrate: () => vibrations++,
      settings: () => state.settings,
    );
    overlay = DebugOverlayController();
    await tester.pumpWidget(ProximityGuideApp(state: state, presenter: presenter, debugOverlay: overlay));
    await tester.runAsync(state.init);
    await tester.pumpAndSettle();
    if (enable) {
      await tester.runAsync(() => state.enableCourse(exampleCourse.id));
      await tester.pumpAndSettle();
    }
    addTearDown(() {
      presenter.clearToastsForTest();
      expect(LocalStore.allowedKeys, hasLength(8));
      expect(kv.values.keys.toSet().difference(LocalStore.allowedKeys), isEmpty, reason: '정해진 여덟 키 밖은 쓰지 않는다');
    });
  }

  testWidgets('화면 이동: 목록 → 상세 → 안내 켜기 → 메인 → 다시 보기 → 카드', (tester) async {
    await start(tester);
    // 목록 (진행률 없음)
    await tester.tap(find.byKey(ValueKey('course-${exampleCourse.id}')));
    await tester.pumpAndSettle();
    // 상세: 제목, 설명, 지점 수, '항상 허용' 이유(권한을 묻기 전), 안내 켜기
    expect(textOf(tester, 'spot-count'), '지점 ${exampleCourse.spots.length}곳');
    expect(find.byKey(const ValueKey('always-reason')), findsOneWidget);
    expect(find.textContaining("'항상 허용'"), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('enable-course')));
    await tester.pumpAndSettle();
    // 메인: 안내 켜짐 표시 → 지도 자리 → 길 안내 패널
    expect(state.activeCourseId, exampleCourse.id);
    expect(textOf(tester, 'active-course-title'), exampleBundle.groups.single.title);
    final top = tester.getTopLeft(find.byKey(const ValueKey('active-course-title'))).dy;
    final map = tester.getTopLeft(find.byKey(const ValueKey('map-placeholder'))).dy;
    final panel = tester.getTopLeft(find.byKey(const ValueKey('guide-panel'))).dy;
    expect(top < map && map < panel, isTrue);
    expect(textOf(tester, 'guide-destination'), heading('9'));
    // 다시 보기 → 카드
    await tester.tap(find.byKey(const ValueKey('open-spot-list')));
    await tester.pumpAndSettle();
    expect(find.textContaining('본 지점'), findsNothing, reason: '본 지점 표시·진행률 없음');
    await tester.tap(find.byKey(ValueKey('spot-row-${id('7')}')));
    await tester.pumpAndSettle();
    expect(inCard(heading('7')), findsOneWidget);
  });

  testWidgets('메인 화면의 안내 끄기를 누르면 코스 목록으로 돌아간다', (tester) async {
    await start(tester, enable: true);
    await tester.tap(find.byKey(const ValueKey('disable-course')));
    await tester.pumpAndSettle();
    expect(state.activeCourseId, isNull);
    expect(find.byKey(ValueKey('course-${exampleCourse.id}')), findsOneWidget);
  });

  testWidgets('길 안내 패널은 판정기 목적지(저장소)를 따라가고, 방향·거리는 받은 위치로 메모리에서 계산한다', (tester) async {
    await start(tester, enable: true);
    expect(find.textContaining('현재 위치를 아직 받지 못했습니다'), findsOneWidget);
    // 헤드리스가 목적지를 8로 넘기고 'tour'를 보냈다 → 화면이 저장소를 다시 읽는다 (main.dart의 onTourChanged).
    await store.saveDestination(id('8'));
    await tester.runAsync(state.reloadTourState);
    await tester.pump();
    expect(textOf(tester, 'guide-destination'), heading('8'));
    // 8의 정남쪽 250m에 있다.
    final s8 = bspot('8');
    final p = LocalFrame(s8.lat, s8.lng).toLatLng(0, -250);
    presenter.updatePosition(UiPosition(lat: p.$1, lng: p.$2));
    await tester.pump();
    expect(textOf(tester, 'guide-direction'), '북쪽 · 직선 약 250m');
    // 위치와 거리는 저장하지 않는다.
    expect(kv.values.values.any((v) => v.contains(p.$1.toStringAsFixed(4))), isFalse);
  });

  testWidgets('다시 보기에서 고른 목적지가 저장소(판정기가 읽는 값)와 패널에 같게 들어간다', (tester) async {
    await start(tester, enable: true);
    await tester.tap(find.byKey(const ValueKey('open-spot-list')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('choose-destination-${id('6-1')}')));
    await tester.pumpAndSettle();
    expect(state.destinationSpotId, id('6-1'));
    expect(await tester.runAsync(store.loadDestination), id('6-1'));
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(textOf(tester, 'guide-destination'), heading('6-1'));
  });

  testWidgets('목적지를 저장하지 못하면 앱이 멈추지 않고 안내 문구를 띄운다 (목적지는 그대로)', (tester) async {
    final failing = _FailDestinationStore();
    await start(tester, enable: true, kvOverride: failing);
    await tester.tap(find.byKey(const ValueKey('open-spot-list')));
    await tester.pumpAndSettle();
    failing.fail = true;
    await tester.tap(find.byKey(ValueKey('choose-destination-${id('6-1')}')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text(AppState.destinationSaveFailedNotice), findsWidgets);
    expect(state.destinationSpotId, id('9'));
    expect(find.byKey(ValueKey('choose-destination-${id('6-1')}')), findsOneWidget, reason: '목적지로 바뀌지 않았다');
  });

  group('설정 화면', () {
    Future<void> openSettings(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('open-settings')));
      await tester.pumpAndSettle();
    }

    testWidgets('설정을 읽지 못하면 문구를 보이고, 스위치를 눌러도 바꾸지 않고 알린다', (tester) async {
      final kvFail = _FailSettingsReadStore();
      await start(tester, enable: true, kvOverride: kvFail);
      expect(state.settingsUnread, isTrue);
      await openSettings(tester);
      expect(find.byKey(const ValueKey('settings-unread')), findsOneWidget);
      expect(find.text(AppState.settingsUnreadNotice), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('setting-vibration')));
      await tester.pumpAndSettle();
      expect(find.text(AppState.settingsUnreadNotice), findsNWidgets(2), reason: '문구 + 스낵바');
      expect(tester.widget<SwitchListTile>(find.byKey(const ValueKey('setting-vibration'))).value, isTrue);
      expect(kvFail.values.containsKey(LocalStore.keyVibration), isFalse, reason: '저장하지 않았다');
    });

    testWidgets('설정을 읽었으면 문구가 없다', (tester) async {
      await start(tester, enable: true);
      await openSettings(tester);
      expect(find.byKey(const ValueKey('settings-unread')), findsNothing);
    });

    testWidgets('기본값은 알림 켜짐·진동 켜짐·동승자 모드 꺼짐이고, 바꾸면 기기에 저장한다', (tester) async {
      await start(tester, enable: true);
      await openSettings(tester);
      bool value(String key) => tester.widget<SwitchListTile>(find.byKey(ValueKey(key))).value;
      expect(value('setting-notifications'), isTrue);
      expect(value('setting-vibration'), isTrue);
      expect(value('setting-passenger'), isFalse);
      expect(find.textContaining("'투어 안내 중' 알림은 위치 안내에 필요해 끌 수 없습니다"), findsOneWidget);
      expect(find.textContaining('안내를 시작하지 못했을 때의 상태 알림은 따로 뜹니다'), findsOneWidget,
          reason: "시작 실패 알림('안내 상태' 채널)은 알림 끔과 상관없이 뜬다 (리더 결정)");
      expect(find.textContaining('음성 안내'), findsWidgets, reason: '알림을 끄면 음성도 없다');

      await tester.tap(find.byKey(const ValueKey('setting-notifications')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('setting-vibration')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('setting-passenger')));
      await tester.pumpAndSettle();
      expect(await tester.runAsync(store.loadSettings),
          const AppSettings(notifications: false, vibration: false, passengerMode: true));
      expect(value('setting-passenger'), isTrue);
    });

    testWidgets('본 지점 기록 초기화는 확인한 뒤 spot_last_shown을 지운다', (tester) async {
      await start(tester, enable: true);
      await tester.runAsync(() => store.saveLastShown({id('9'): DateTime.utc(2026, 12, 13, 10)}));
      await tester.runAsync(state.reloadTourState);
      await openSettings(tester);
      await tester.tap(find.byKey(const ValueKey('reset-shown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('취소'));
      await tester.pumpAndSettle();
      expect(await tester.runAsync(store.loadLastShown), isNotEmpty, reason: '취소하면 그대로');
      await tester.tap(find.byKey(const ValueKey('reset-shown')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('reset-shown-confirm')));
      await tester.pumpAndSettle();
      expect(await tester.runAsync(store.loadLastShown), isEmpty);
      expect(state.lastShown, isEmpty);
    });

    testWidgets('디버그 오버레이는 저장하지 않고 켜고, 디버그 화면은 설정에서 연다', (tester) async {
      await start(tester, enable: true);
      await openSettings(tester);
      await tester.scrollUntilVisible(find.byKey(const ValueKey('setting-debug-overlay')), 100, scrollable: find.byType(Scrollable).last);
      await tester.ensureVisible(find.byKey(const ValueKey('setting-debug-overlay')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('setting-debug-overlay')));
      await tester.pumpAndSettle();
      expect(overlay.enabled, isTrue);
      expect(kv.values.keys.toSet(), isNot(contains(contains('overlay'))));
      await tester.scrollUntilVisible(find.byKey(const ValueKey('open-debug')), 100, scrollable: find.byType(Scrollable).last);
      await tester.ensureVisible(find.byKey(const ValueKey('open-debug')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('open-debug')));
      await tester.pumpAndSettle();
      expect(find.text('디버그'), findsOneWidget);
      overlay.setEnabled(false);
    });
  });

  group('설정의 효과 (화면 쪽)', () {
    SpotOffer offer(String code, {ShowKind kind = ShowKind.headsUp, double? speed}) => SpotOffer(
        spotIds: [id(code)], title: bspot(code).name, body: '', kind: kind, sensorSpeedMps: speed);

    testWidgets('진동을 끄면 토스트는 뜨지만 진동은 울리지 않는다', (tester) async {
      await start(tester, enable: true);
      await tester.runAsync(() => state.updateSettings(const AppSettings(vibration: false)));
      presenter.handleGranted(offer('9', speed: kmh(40)));
      await tester.pump();
      expect(presenter.toastShownCount, 1);
      expect(vibrations, 0);
    });

    testWidgets('동승자 모드면 주행 중이거나 속도를 몰라도 카드를 자동으로 연다 (끄면 열지 않는다)', (tester) async {
      await start(tester, enable: true);
      presenter.handleGranted(offer('9', speed: kmh(40)));
      await tester.pumpAndSettle();
      expect(cardFinder, findsNothing, reason: '기본(꺼짐): 주행 중에는 열지 않는다');
      presenter.clearToastsForTest();

      await tester.runAsync(() => state.updateSettings(const AppSettings(passengerMode: true)));
      presenter.handleGranted(offer('8', speed: kmh(40)));
      await tester.pumpAndSettle();
      expect(inCard(heading('8')), findsOneWidget);
      Navigator.of(tester.element(cardFinder)).pop();
      await tester.pumpAndSettle();
      presenter.handleGranted(offer('7'));
      await tester.pumpAndSettle();
      expect(inCard(heading('7')), findsOneWidget, reason: '속도를 몰라도');
    });

    testWidgets('알림을 끄면 줄을 선 토스트가 뒤로 갈 때 알림 없이 끝난다 (의도한 0건), 켜면 알림', (tester) async {
      await start(tester, enable: true);
      await tester.runAsync(() => state.updateSettings(const AppSettings(notifications: false)));
      for (final c in ['9', '8', '7']) {
        presenter.handleGranted(offer(c, speed: kmh(40)));
      }
      await tester.pump();
      foreground = false;
      presenter.flushPendingToNotifications();
      expect(uiNotifier.shown, isEmpty);
      expect(presenter.suppressedNotificationCount, 2);
      // grant 뒤 뒤로 간 경우도 같다.
      presenter.handleGranted(offer('6-1'));
      expect(uiNotifier.shown, isEmpty);
      expect(presenter.suppressedNotificationCount, 3);

      await tester.runAsync(() => state.updateSettings(const AppSettings(vibration: false)));
      presenter.handleGranted(offer('4'));
      expect(uiNotifier.shown.map((n) => codeOf(n.spotId)), ['4']);
      expect(uiNotifier.vibrations, [false], reason: '진동 끔이면 진동 없는 알림');
      foreground = true;
    });
  });

  test('방위 이름', () {
    expect(compassName(0), '북');
    expect(compassName(44), '북동');
    expect(compassName(180), '남');
    expect(compassName(271), '서');
    expect(compassName(359), '북');
  });
}

/// 목적지 저장만 실패시킬 수 있는 저장소.
class _FailDestinationStore extends MemoryStore {
  bool fail = false;
  @override
  Future<void> setString(String key, String value) => fail && key == LocalStore.keyDestination
      ? Future.error(StateError('저장 실패'))
      : super.setString(key, value);
}

/// 설정(알림 키) 읽기만 실패하는 저장소.
class _FailSettingsReadStore extends MemoryStore {
  @override
  Future<String?> getString(String key) =>
      key == LocalStore.keyNotifications ? Future.error(StateError('읽기 실패')) : super.getString(key);
}
