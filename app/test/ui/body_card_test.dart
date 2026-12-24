// 지점 설명 카드의 '본문 듣기' 버튼 (M6 D1). 카드(다시 보기에서 연 카드 포함)에 지점마다 버튼, 주행 중 꺼짐과 안내,
// 이유 표시, 카드 닫기·앱이 뒤로 가면 멈춤. 재생 로직은 test/ui/body_reader_test.dart가 본다.
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:proximity_guide/app_state.dart';
import 'package:proximity_guide/background/speech.dart';
import 'package:proximity_guide/background/ui_bridge.dart';
import 'package:proximity_guide/config/rules_loader.dart';
import 'package:proximity_guide/data/local_store.dart';
import 'package:proximity_guide/main.dart';
import 'package:proximity_guide/ui/body_reader.dart';
import 'package:proximity_guide/ui/spot_list_screen.dart';
import 'package:proximity_guide/ui/spot_presenter.dart';

import '../background/background_test.dart' show FakeNotifier;
import '../judge/synth.dart';
import 'body_reader_test.dart' show FakeBodyEngine;

void main() {
  late AppState state;
  late SpotPresenter presenter;
  late FakeBodyEngine engine;
  late bool foreground;
  late MemoryPortDirectory ports;

  Future<void> start(WidgetTester tester, {FakeBodyEngine? withEngine, bool tracking = true}) async {
    // 위치 추적 중: 헤드리스 요청 포트가 등록돼 있다 (startBackground).
    ports = MemoryPortDirectory();
    if (tracking) {
      final headless = ReceivePort();
      addTearDown(headless.close);
      ports.register(headless.sendPort, headlessPortName);
    }
    final kv = MemoryStore();
    final store = LocalStore(kv);
    await store.saveBundle(exampleBundle);
    await store.saveActiveCourseId(exampleCourse.id);
    state = AppState(store: store, sync: null, loadRules: loadRules, appVersion: '1.0.0');
    foreground = true;
    engine = withEngine ?? FakeBodyEngine(autoFinish: false);
    presenter = SpotPresenter(
      isForeground: () => foreground,
      notifier: FakeNotifier(),
      rules: () => state.rules,
      bundle: () => state.bundle,
      activeCourseId: () => state.activeCourseId,
      settings: () => state.settings,
      vibrate: () {},
      bodyEngine: engine,
      courseChanges: state,
      headlessPorts: ports,
    );
    await tester.pumpWidget(ProximityGuideApp(state: state, presenter: presenter));
    await tester.runAsync(state.init);
    await tester.pumpAndSettle();
    addTearDown(() {
      presenter.clearToastsForTest();
      expect(kv.values.keys.toSet().difference(LocalStore.allowedKeys), isEmpty, reason: '새 저장 키 없음');
    });
  }

  void stoppedHere() => presenter.updatePosition(UiPosition(lat: spot('9').lat, lng: spot('9').lng, speedMps: 0));

  Finder button(String code) => find.byKey(ValueKey('body-listen-${id(code)}'));
  Finder notice(String code) => find.byKey(ValueKey('body-notice-${id(code)}'));

  testWidgets('투어 구역 밖(위치 추적 안 함)이면 위치를 몰라도 버튼이 켜져 있다', (tester) async {
    await start(tester, tracking: false);
    presenter.openCardForSpot(id('9'));
    await tester.pumpAndSettle();
    expect(tester.widget<OutlinedButton>(button('9')).onPressed, isNotNull);
    expect(notice('9'), findsNothing);
    presenter.cardClosed();
  });

  testWidgets('추적 중 위치를 모르면(주행으로 봄) 버튼이 꺼지고 "차가 멈추면 들을 수 있어요"를 보인다', (tester) async {
    await start(tester);
    presenter.openCardForSpot(id('9'));
    await tester.pumpAndSettle();
    expect(button('9'), findsOneWidget);
    expect(tester.widget<OutlinedButton>(button('9')).onPressed, isNull);
    expect(tester.widget<Text>(notice('9')).data, '차가 멈추면 들을 수 있어요');
    presenter.cardClosed();
  });

  testWidgets('멈춘 위치가 오면 켜지고, 누르면 읽으며 버튼이 멈춤으로 바뀌고, 카드를 닫으면 멈춘다', (tester) async {
    await start(tester);
    presenter.openCardForSpot(id('9'));
    await tester.pumpAndSettle();
    stoppedHere();
    await tester.pump();
    expect(tester.widget<OutlinedButton>(button('9')).onPressed, isNotNull);
    expect(notice('9'), findsNothing);
    await tester.tap(button('9'));
    await tester.pump();
    await tester.pump();
    expect(engine.log, ['init', 'activate', 'say:홍성 예제 코스 지점 9의 설명 (판정 시험용 예제 데이터).']);
    expect(find.descendant(of: button('9'), matching: find.text('멈춤')), findsOneWidget);
    // 바텀시트를 내린다 (뒤로 가기).
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(presenter.bodyReader!.lastStop, BodyStopReason.cardClosed);
    expect(engine.log.last, 'stopSpeaking');
  });

  testWidgets('듣는 중 앱이 뒤로 가면 멈춘다', (tester) async {
    await start(tester);
    presenter.openCardForSpot(id('9'));
    await tester.pumpAndSettle();
    stoppedHere();
    await tester.pump();
    await tester.tap(button('9'));
    await tester.pump();
    await tester.pump();
    expect(presenter.bodyReader!.speaking, isTrue);
    foreground = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(presenter.bodyReader!.lastStop, BodyStopReason.background);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    presenter.cardClosed();
  });

  testWidgets('묶음 카드는 지점마다 버튼이 있다 (6-2, 5)', (tester) async {
    await start(tester);
    presenter.openCardForSpot(id('5'));
    await tester.pumpAndSettle();
    expect(button('6-2'), findsOneWidget);
    expect(button('5'), findsOneWidget);
    presenter.cardClosed();
  });

  testWidgets('다시 보기에서 연 카드에도 버튼이 있다', (tester) async {
    await start(tester);
    navigatorKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => const SpotListScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('spot-row-${id('7')}')));
    await tester.pumpAndSettle();
    expect(button('7'), findsOneWidget);
    presenter.cardClosed();
  });

  testWidgets('동승자 모드면 위치를 몰라도 켠다', (tester) async {
    await start(tester);
    await state.updateSettings(const AppSettings(passengerMode: true));
    presenter.openCardForSpot(id('9'));
    await tester.pumpAndSettle();
    expect(tester.widget<OutlinedButton>(button('9')).onPressed, isNotNull);
    presenter.cardClosed();
  });

  testWidgets('한국어 음성이 없으면 이유를 보이고 버튼을 끈다. 카드와 앱은 그대로', (tester) async {
    await start(tester, withEngine: FakeBodyEngine(initResult: SpeechStatus.noKorean));
    presenter.openCardForSpot(id('9'));
    await tester.pumpAndSettle();
    stoppedHere();
    await tester.pump();
    await tester.tap(button('9'));
    await tester.pumpAndSettle();
    expect(tester.widget<OutlinedButton>(button('9')).onPressed, isNull);
    expect(tester.widget<Text>(notice('9')).data, contains('한국어 음성이 없어'));
    expect(find.byKey(const ValueKey('spot-card')), findsOneWidget);
    presenter.cardClosed();
  });

  testWidgets('위치가 더 오지 않으면 유효 시간 뒤 버튼이 꺼진다', (tester) async {
    var now = DateTime(2026, 12, 17, 10);
    final kv = MemoryStore();
    final store = LocalStore(kv);
    await store.saveBundle(exampleBundle);
    await store.saveActiveCourseId(exampleCourse.id);
    state = AppState(store: store, sync: null, loadRules: loadRules, appVersion: '1.0.0');
    final ports = MemoryPortDirectory();
    final headless = ReceivePort();
    addTearDown(headless.close);
    ports.register(headless.sendPort, headlessPortName);
    presenter = SpotPresenter(
      isForeground: () => true,
      notifier: FakeNotifier(),
      rules: () => state.rules,
      bundle: () => state.bundle,
      activeCourseId: () => state.activeCourseId,
      vibrate: () {},
      bodyEngine: FakeBodyEngine(),
      now: () => now,
      headlessPorts: ports,
    );
    await tester.pumpWidget(ProximityGuideApp(state: state, presenter: presenter));
    await tester.runAsync(state.init);
    await tester.pumpAndSettle();
    presenter.openCardForSpot(id('9'));
    await tester.pumpAndSettle();
    stoppedHere();
    await tester.pump();
    expect(tester.widget<OutlinedButton>(button('9')).onPressed, isNotNull);
    now = now.add(const Duration(seconds: 11));
    await tester.pump(const Duration(seconds: 11));
    expect(tester.widget<OutlinedButton>(button('9')).onPressed, isNull);
    presenter.cardClosed();
    await tester.pumpAndSettle();
  });

  testWidgets('주행 중 구역을 막 벗어나면 버튼이 꺼져 있다가 유효 시간 뒤 저절로 켜진다 (검수 권고 2)', (tester) async {
    var now = DateTime(2026, 12, 17, 10);
    final kv = MemoryStore();
    final store = LocalStore(kv);
    await store.saveBundle(exampleBundle);
    await store.saveActiveCourseId(exampleCourse.id);
    state = AppState(store: store, sync: null, loadRules: loadRules, appVersion: '1.0.0');
    final ports = MemoryPortDirectory();
    final headless = ReceivePort();
    addTearDown(headless.close);
    ports.register(headless.sendPort, headlessPortName);
    presenter = SpotPresenter(
      isForeground: () => true,
      notifier: FakeNotifier(),
      rules: () => state.rules,
      bundle: () => state.bundle,
      activeCourseId: () => state.activeCourseId,
      vibrate: () {},
      bodyEngine: FakeBodyEngine(),
      now: () => now,
      headlessPorts: ports,
    );
    await tester.pumpWidget(ProximityGuideApp(state: state, presenter: presenter));
    await tester.runAsync(state.init);
    await tester.pumpAndSettle();
    presenter.openCardForSpot(id('9'));
    await tester.pumpAndSettle();
    presenter.updatePosition(UiPosition(lat: spot('9').lat, lng: spot('9').lng, speedMps: state.rules!.drivingSpeedMps * 3));
    ports.remove(headlessPortName); // 구역 이탈로 헤드리스가 멈췄다 (BackgroundRunner._requestStop)
    await tester.pump();
    expect(presenter.tourTracking, isFalse);
    expect(tester.widget<OutlinedButton>(button('9')).onPressed, isNull, reason: '방금 받은 속도는 주행');
    now = now.add(const Duration(seconds: 11));
    await tester.pump(const Duration(seconds: 11));
    expect(tester.widget<OutlinedButton>(button('9')).onPressed, isNotNull);
    presenter.cardClosed();
    await tester.pumpAndSettle();
  });
}
