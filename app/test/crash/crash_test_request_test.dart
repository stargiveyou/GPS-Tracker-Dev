// '시험 오류 보내기' (M6 D3): 디버그 빌드 + SENTRY_IN_DEBUG=true일 때만 디버그 화면에 보인다. 헤드리스 시험은
// ui_bridge 요청 포트의 디버그 전용 요청(debugTestError)으로 보낸다. 시험 오류의 가짜 좌표는 거르기를 지나면 남지 않는다.
import 'dart:async';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:proximity_guide/app_state.dart';
import 'package:proximity_guide/background/ui_bridge.dart';
import 'package:proximity_guide/config/rules_loader.dart';
import 'package:proximity_guide/crash/crash_reporting.dart';
import 'package:proximity_guide/crash/crash_scrub.dart';
import 'package:proximity_guide/data/local_store.dart';
import 'package:proximity_guide/main.dart';
import 'package:proximity_guide/ui/debug_screen.dart';
import 'package:proximity_guide/ui/spot_presenter.dart';

HeadlessRequestReceiver receiver(MemoryPortDirectory ports, {Future<void> Function()? onTest}) =>
    HeadlessRequestReceiver(
      onSetDestination: (_) async {},
      onReset: () async {},
      onSync: () async {},
      onDebugTestError: onTest,
      ports: ports,
    )..start();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('헤드리스 요청 (debugTestError)', () {
    test('헤드리스가 시험을 켰으면 던지고 true', () async {
      final ports = MemoryPortDirectory();
      var thrown = 0;
      final r = receiver(ports, onTest: () async => thrown++);
      addTearDown(r.stop);
      expect(await HeadlessRequester(ports: ports).sendDebugTestError(), isTrue);
      expect(thrown, 1);
    });

    test('시험을 켜지 않은 헤드리스(릴리스 등)는 ok: false로 답한다', () async {
      final ports = MemoryPortDirectory();
      final r = receiver(ports);
      addTearDown(r.stop);
      expect(await HeadlessRequester(ports: ports).sendDebugTestError(), isFalse);
    });

    test('헤드리스가 없거나 답이 없으면 false (저장소는 건드리지 않는다)', () async {
      final ports = MemoryPortDirectory();
      expect(await HeadlessRequester(ports: ports).sendDebugTestError(), isFalse);
      final silent = ReceivePort();
      addTearDown(silent.close);
      ports.register(silent.sendPort, headlessPortName);
      final sw = Stopwatch()..start();
      expect(await HeadlessRequester(ports: ports, timeout: const Duration(milliseconds: 50)).sendDebugTestError(),
          isFalse);
      expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
    });
  });

  group('시험 오류', () {
    test('다음 이벤트 차례에 잡히지 않은 오류로 던진다', () async {
      final errors = <Object>[];
      final done = Completer<void>();
      runZonedGuarded(() => throwCrashTestErrorLater('headless'), (e, st) {
        errors.add(e);
        done.complete();
      });
      await done.future;
      expect(errors.single, isA<CrashTestError>());
      expect('${errors.single}', contains('headless'));
    });

    test('가짜 좌표가 든 메시지는 거르기를 지나면 숫자가 남지 않는다', () {
      final raw = '${CrashTestError('ui')}';
      expect(RegExp(r'\d\.\d{3,}').hasMatch(raw), isTrue, reason: '시험 메시지에는 가짜 좌표가 있다');
      final clean = scrubText(raw);
      expect(RegExp(r'\d\.\d{3,}').hasMatch(clean), isFalse, reason: clean);
    });
  });

  group('디버그 화면', () {
    late AppState state;

    Future<void> openDebug(WidgetTester tester, {CrashTestActions? actions}) async {
      final kv = MemoryStore();
      state = AppState(store: LocalStore(kv), sync: null, loadRules: loadRules, appVersion: '1.0.0');
      final presenter = SpotPresenter(
        isForeground: () => true,
        rules: () => state.rules,
        bundle: () => state.bundle,
        vibrate: () {},
      );
      await tester.pumpWidget(ProximityGuideApp(state: state, presenter: presenter));
      await tester.runAsync(state.init);
      await tester.pumpAndSettle();
      navigatorKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => DebugScreen(crashTest: actions)));
      await tester.pumpAndSettle();
      addTearDown(() {
        expect(kv.values.keys.toSet().difference(LocalStore.allowedKeys), isEmpty, reason: '새 저장 키 없음');
      });
    }

    testWidgets('SENTRY_IN_DEBUG·DSN이 없는 빌드에서는 버튼이 없다', (tester) async {
      await openDebug(tester);
      expect(find.byKey(const ValueKey('crash-test-ui')), findsNothing);
      expect(find.byKey(const ValueKey('crash-test-headless')), findsNothing);
    });

    testWidgets('시험을 켠 빌드: 화면·헤드리스 버튼이 있고 결과를 보인다', (tester) async {
      var ui = 0;
      var headlessOk = true;
      await openDebug(tester, actions: CrashTestActions(ui: () => ui++, headless: () async => headlessOk));
      final uiButton = find.byKey(const ValueKey('crash-test-ui'));
      await tester.scrollUntilVisible(uiButton, 200,
          scrollable: find.descendant(of: find.byType(DebugScreen), matching: find.byType(Scrollable)).first);
      await tester.pumpAndSettle();
      await tester.tap(uiButton);
      await tester.pump();
      expect(ui, 1);
      expect(find.text('화면 엔진에서 시험 오류를 던졌습니다'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('crash-test-headless')));
      await tester.pumpAndSettle();
      expect(find.text('헤드리스가 시험 오류를 던졌습니다'), findsOneWidget);
      headlessOk = false;
      await tester.tap(find.byKey(const ValueKey('crash-test-headless')));
      await tester.pumpAndSettle();
      expect(find.textContaining('헤드리스가 없거나'), findsOneWidget);
    });
  });
}
