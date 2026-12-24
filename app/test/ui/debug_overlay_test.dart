// 디버그 오버레이 (M3 B3, lib/ui/debug_overlay.dart).
//   - 값은 헤드리스 판정기(Judge.snapshot)에서 ui_bridge로 온다. 화면은 그리기만 한다.
//   - 꺼져 있으면 아무것도 그리지 않고 받은 값을 버린다. 저장하지 않는다. 좌표를 문자열에 넣지 않는다.
// [합성] 위치 열은 test/judge/synth.dart로 만든다. Husky 시나리오(docs/scenarios/)를 대신하지 않는다.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:proximity_guide/app_state.dart';
import 'package:proximity_guide/background/background_main.dart';
import 'package:proximity_guide/background/background_runner.dart';
import 'package:proximity_guide/background/channels.dart';
import 'package:proximity_guide/background/ui_bridge.dart';
import 'package:proximity_guide/config/rules_loader.dart';
import 'package:proximity_guide/data/local_store.dart';
import 'package:proximity_guide/judge/judge.dart';
import 'package:proximity_guide/judge/models.dart';
import 'package:proximity_guide/main.dart';
import 'package:proximity_guide/ui/debug_overlay.dart';
import 'package:proximity_guide/ui/debug_screen.dart';
import 'package:proximity_guide/ui/spot_presenter.dart';

import '../background/background_test.dart' show FakeNotifier, channel, fromNative, sampleMap;
import '../judge/synth.dart';

/// 9로 천천히 다가가 머문 뒤, 정확도 컷에 걸리는 위치 하나.
List<LocationSample> approachNine() {
  final b = PathBuilder()
    ..startAt('9', dx: -300)
    ..driveToSpot('9', kmh(30))
    ..stay(3);
  final last = b.samples.last;
  final cut = rules.profile(exampleCourse.roadProfile).accuracyCutM;
  return [
    ...b.samples,
    LocationSample(t: last.t + 1, lat: last.lat, lng: last.lng, accuracyM: cut + 10, speedMps: 0),
  ];
}

/// 오버레이 문구 전부 (화면에 그려진 Text).
List<String> overlayTexts(WidgetTester tester) => [
      for (final e in find
          .descendant(of: find.byKey(const ValueKey('debug-overlay')), matching: find.byType(Text))
          .evaluate())
        (e.widget as Text).data ?? '',
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('헤드리스 판정기 → 화면 오버레이 값', () {
    tearDown(() =>
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

    /// backgroundMain과 같은 연결: UiHandoffNotifier + 위치 넘기기 + 디버그 넘기기.
    Future<MemoryStore> headless(MemoryPortDirectory ports) async {
      final kv = MemoryStore();
      final store = LocalStore(kv);
      await store.saveBundle(exampleBundle);
      await store.saveActiveCourseId(exampleCourse.id);
      await store.saveDestination(exampleCourse.firstSpotId);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async => null);
      final ui = UiHandoffNotifier(inner: FakeNotifier(), ports: ports);
      final runner = BackgroundRunner(
        store: store,
        rules: rules,
        host: MethodChannelBackgroundHost(channel),
        notifier: ui,
        onDebugFrame: ui.forwardDebug,
      );
      await runner.start();
      bindBackgroundChannel(channel, runner, onLocationForUi: ui.forwardLocation);
      return kv;
    }

    Future<void> feed(List<LocationSample> samples) async {
      await fromNative('onWake', {'cause': WakeCause.geofenceEnter.wire});
      for (final s in samples) {
        await fromNative('onLocation', sampleMap(s));
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }

    test('위치마다 온 오버레이 값이 같은 위치를 넣은 판정기 상태와 같다 (ENTERING 확인 수, INSIDE 뒤 쿨다운)', () async {
      final ports = MemoryPortDirectory();
      final kv = await headless(ports);
      final overlay = DebugOverlayController()..setEnabled(true);
      final frames = <DebugFrame>[];
      final receiver = UiSpotReceiver(
        isForeground: () => true,
        onGranted: (_) {},
        onPosition: (_) {},
        onDebug: (f) {
          frames.add(f);
          overlay.onFrame(f);
        },
        ports: ports,
      )..start();
      final samples = approachNine();
      await feed(samples);
      receiver.stop();

      // 같은 저장 상태에서 만든 판정기에 같은 위치를 넣은 상태 (기준).
      final ref = Judge(JudgeSetup(rules: rules, course: exampleCourse, destinationSpotId: exampleCourse.firstSpotId));
      expect(frames, hasLength(samples.length), reason: '위치마다 한 장');
      var sawEntering = false, sawInsideCooldown = false;
      for (final (i, s) in samples.indexed) {
        ref.update(s);
        final want = ref.snapshot()!, got = frames[i].judge!;
        expect(frames[i].mode, TrackingMode.high);
        expect(frames[i].accuracyM, s.accuracyM);
        expect(got.t, want.t);
        expect(got.speedMps, want.speedMps);
        for (final (k, w) in want.spots.indexed) {
          final g = got.spots[k];
          expect(g.spotId, w.spotId);
          expect(g.state, w.state);
          expect(g.confirm, w.confirm);
          expect(g.distanceM, w.distanceM);
          expect(g.enterRadiusM, w.enterRadiusM);
          expect(g.exitRadiusM, w.exitRadiusM);
          expect(g.cooldownLeftS, w.cooldownLeftS);
        }
        final nine = got.spots.firstWhere((x) => x.spotId == id('9'));
        if (nine.state == ZoneState.entering && nine.confirm == 1) sawEntering = true;
        if (nine.state == ZoneState.inside && nine.cooldownLeftS != null) sawInsideCooldown = true;
      }
      expect(sawEntering, isTrue);
      expect(sawInsideCooldown, isTrue);
      expect(frames.last.skipped, SkipReason.poorAccuracy, reason: '정확도 컷에 걸린 위치');
      expect(overlay.frame!.skipped, SkipReason.poorAccuracy);
      // 저장 키는 정해진 다섯 가지뿐 (오버레이 값·위치·거리를 저장하지 않는다).
      expect(kv.values.keys.toSet().difference(LocalStore.allowedKeys), isEmpty);
    });

    test('오버레이가 꺼져 있으면 화면은 받은 값을 버린다', () async {
      final ports = MemoryPortDirectory();
      await headless(ports);
      final overlay = DebugOverlayController();
      final receiver = UiSpotReceiver(
        isForeground: () => true,
        onGranted: (_) {},
        onPosition: (_) {},
        onDebug: overlay.onFrame,
        ports: ports,
      )..start();
      await feed(approachNine().take(5).toList());
      receiver.stop();
      expect(overlay.frame, isNull);
      expect(overlay.dropped, 5);
    });

    test('넘기는 메시지에 좌표가 없다', () {
      final judge = Judge(JudgeSetup(rules: rules, course: exampleCourse));
      final samples = approachNine();
      for (final s in samples) {
        judge.update(s);
      }
      final s = samples.last;
      final m = DebugFrame(mode: TrackingMode.high, accuracyM: s.accuracyM, judge: judge.snapshot()).toMap();
      final text = m.toString();
      expect(text.contains(s.lat.toString()), isFalse);
      expect(text.contains(s.lng.toString()), isFalse);
      expect(text.contains(spot('9').lat.toString()), isFalse);
      expect(text.contains(spot('9').lng.toString()), isFalse);
      // 돌려 읽어도 같다.
      final back = DebugFrame.fromMap(m)!;
      expect(back.judge!.spots.map((x) => x.state), judge.snapshot()!.spots.map((x) => x.state));
    });
  });

  group('오버레이 그리기', () {
    late AppState state;
    late SpotPresenter presenter;
    late DebugOverlayController overlay;
    late Duration now;
    late MemoryStore kv;

    Future<void> start(WidgetTester tester) async {
      kv = MemoryStore();
      final store = LocalStore(kv);
      await store.saveBundle(exampleBundle);
      state = AppState(store: store, sync: null, loadRules: loadRules, appVersion: '1.0.0');
      presenter = SpotPresenter(
        isForeground: () => true,
        rules: () => state.rules,
        bundle: () => state.bundle,
        activeCourseId: () => state.activeCourseId,
        vibrate: () {},
      );
      now = Duration.zero;
      overlay = DebugOverlayController(clock: () => now);
      await tester.pumpWidget(ProximityGuideApp(state: state, presenter: presenter, debugOverlay: overlay));
      await tester.runAsync(state.init);
      await tester.pumpAndSettle();
      addTearDown(() {
        presenter.clearToastsForTest();
        overlay.setEnabled(false);
        expect(kv.values.keys.toSet().difference(LocalStore.allowedKeys), isEmpty, reason: '새 저장 키 없음');
      });
    }

    /// 9에 들어가는 중(ENTERING 1/2), 8은 쿨다운 중인 판정기 상태. 마지막 위치는 정확도 컷에 걸렸다.
    DebugFrame sampleFrame({SkipReason? skipped = SkipReason.poorAccuracy}) => DebugFrame(
          mode: TrackingMode.high,
          accuracyM: 63,
          sensorSpeedMps: kmh(36),
          skipped: skipped,
          judge: JudgeSnapshot(
            t: 100,
            speedMps: kmh(36),
            accuracyCutM: 50,
            enterConfirmCount: 2,
            renotifyWaitS: 600,
            precisePaused: false,
            spots: [
              for (final s in exampleCourse.spots)
                SpotSnapshot(
                  spotId: s.id,
                  clusterKey: s.clusterKey,
                  distanceM: s.code == '9' ? 83.4 : 640,
                  enterRadiusM: 120,
                  exitRadiusM: 180,
                  state: s.code == '9' ? ZoneState.entering : ZoneState.outside,
                  confirm: s.code == '9' ? 1 : 0,
                  cooldownLeftS: s.code == '8' ? 125.2 : null,
                ),
            ],
          ),
        );

    testWidgets('꺼져 있으면 아무것도 그리지 않는다', (tester) async {
      await start(tester);
      overlay.onFrame(sampleFrame());
      await tester.pump();
      expect(find.byKey(const ValueKey('debug-overlay')), findsNothing);
      expect(overlay.frame, isNull);
    });

    testWidgets('켜면 추적 모드·정확도·신호 약함·속도·지점별 상태를 그린다', (tester) async {
      await start(tester);
      overlay.setEnabled(true);
      await tester.pump();
      expect(overlayTexts(tester).first, contains('추적: 정보 없음'));

      overlay.onFrame(sampleFrame());
      await tester.pump();
      final texts = overlayTexts(tester);
      expect(texts[0], '추적: 고정밀 (구역 안) · 마지막 위치 0초 전');
      expect(texts[1], '정확도 63m (컷 50m) · 신호 약함 (이 위치는 판정에 안 씀)');
      expect(texts[2], '속도 36km/h (센서)');
      expect(texts, contains('9 ENTERING 1/2 · 83m / 진입 120m · 이탈 180m'));
      expect(texts, contains('8 OUTSIDE · 640m / 진입 120m · 이탈 180m · 쿨다운 2:06'));
      expect(texts.length, 3 + exampleCourse.spots.length);

      // 지난 시간은 1초마다 다시 그린다.
      now = const Duration(seconds: 3);
      await tester.pump(const Duration(seconds: 1));
      expect(overlayTexts(tester).first, endsWith('마지막 위치 3초 전'));
    });

    testWidgets('좌표가 화면 문자열에 없다', (tester) async {
      await start(tester);
      overlay.setEnabled(true);
      overlay.onFrame(sampleFrame(skipped: null));
      presenter.updatePosition(UiPosition(lat: spot('9').lat, lng: spot('9').lng)); // 카드용 위치가 있어도
      await tester.pump();
      final all = [
        for (final e in find.byType(Text).evaluate()) (e.widget as Text).data ?? '',
      ].join('\n');
      for (final s in exampleCourse.spots) {
        expect(all.contains(s.lat.toStringAsFixed(3)), isFalse);
        expect(all.contains(s.lng.toStringAsFixed(3)), isFalse);
      }
      expect(RegExp(r'\d+\.\d{3,}').hasMatch(overlayTexts(tester).join('\n')), isFalse);
    });

    testWidgets('카드가 열려 있으면 요약만 그리고, 토스트는 오버레이 위에서 눌린다', (tester) async {
      await start(tester);
      overlay.setEnabled(true);
      overlay.onFrame(sampleFrame());
      presenter.handleGranted(SpotOffer(spotIds: [id('8')], title: '여덟', body: '', kind: ShowKind.headsUp));
      await tester.pump();
      // 토스트가 오버레이 위에 있어 눌린다 (오버레이는 입력을 막지 않는다).
      await tester.tap(find.byKey(const ValueKey('spot-toast')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('spot-card')), findsOneWidget);
      final texts = overlayTexts(tester);
      expect(texts, hasLength(3), reason: '카드가 열려 있으면 지점 줄은 그리지 않는다');
      // 오버레이는 화면 위쪽 15% 안에 있어 카드(85%까지)와 겹치지 않는다.
      final box = tester.getRect(find.byKey(const ValueKey('debug-overlay')));
      final h = tester.view.physicalSize.height / tester.view.devicePixelRatio;
      expect(box.bottom, lessThanOrEqualTo(h * 0.15), reason: "위쪽 여백 4px까지 빼서 15% 안");
    });

    testWidgets('디버그 화면에서 켜고 끈다 (저장하지 않는다)', (tester) async {
      await start(tester);
      navigatorKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => const DebugScreen()));
      await tester.pumpAndSettle();
      final sw = find.byKey(const ValueKey('debug-overlay-switch'));
      expect(sw, findsOneWidget);
      await tester.tap(sw);
      await tester.pumpAndSettle();
      expect(overlay.enabled, isTrue);
      expect(find.byKey(const ValueKey('debug-overlay')), findsOneWidget);
      await tester.tap(sw);
      await tester.pumpAndSettle();
      expect(overlay.enabled, isFalse);
      expect(find.byKey(const ValueKey('debug-overlay')), findsNothing);
    });
  });
}
