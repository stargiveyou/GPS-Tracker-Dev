// 화면 쪽 지점 표시 (M3 B1): 토스트, 자동 열기, 토스트·알림 탭으로 카드 열기, 묶음 카드, 현재 거리.
// 넘겨받는 부분(헤드리스 ↔ 화면)은 test/background/ui_bridge_test.dart가 본다. 여기서는 grant 뒤의 화면만 본다.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:proximity_guide/app_state.dart';
import 'package:proximity_guide/background/notifications.dart';
import 'package:proximity_guide/background/ui_bridge.dart';
import 'package:proximity_guide/config/rules_loader.dart';
import 'package:proximity_guide/data/bundle.dart';
import 'package:proximity_guide/data/local_store.dart';
import 'package:proximity_guide/judge/models.dart';
import 'package:proximity_guide/main.dart';
import 'package:proximity_guide/ui/spot_presenter.dart';

import '../background/background_test.dart' show FakeNotifier;
import '../judge/synth.dart';

BundleSpot bspot(String code) => exampleBundle.groups.single.spots.firstWhere((s) => s.code == code);

/// 카드에서 지점 머리글 (코드와 이름).
String heading(String code) => '$code  ${bspot(code).name}';

void main() {
  late AppState state;
  late SpotPresenter presenter;
  late int vibrations;
  late bool foreground;
  late FakeNotifier uiNotifier;

  Future<void> start(WidgetTester tester, {void Function()? beforeMount}) async {
    final kv = MemoryStore();
    final store = LocalStore(kv);
    await store.saveBundle(exampleBundle);
    state = AppState(store: store, sync: null, loadRules: loadRules, appVersion: '1.0.0');
    vibrations = 0;
    foreground = true;
    uiNotifier = FakeNotifier();
    presenter = SpotPresenter(
      isForeground: () => foreground,
      notifier: uiNotifier,
      rules: () => state.rules,
      bundle: () => state.bundle,
      activeCourseId: () => state.activeCourseId,
      vibrate: () => vibrations++,
    );
    beforeMount?.call();
    await tester.pumpWidget(ProximityGuideApp(state: state, presenter: presenter));
    await tester.runAsync(state.init);
    await tester.pumpAndSettle();
    addTearDown(() {
      presenter.clearToastsForTest();
      expect(kv.values.keys.toSet().difference(LocalStore.allowedKeys), isEmpty, reason: '새 저장 키 없음');
    });
  }

  SpotOffer offer(List<String> codes, {required ShowKind kind, double? speed}) => SpotOffer(
        spotIds: [for (final c in codes) id(c)],
        title: bspot(codes.first).name,
        body: bspot(codes.first).summary,
        kind: kind,
        sensorSpeedMps: speed,
      );

  final cardFinder = find.byKey(const ValueKey('spot-card'));
  final toastFinder = find.byKey(const ValueKey('spot-toast'));

  testWidgets('센서 속도가 주행 기준 미만이면 토스트·진동과 함께 카드가 자동으로 열린다', (tester) async {
    await start(tester);
    presenter.handleGranted(offer(['9'], kind: ShowKind.toastAndPage, speed: state.rules!.drivingSpeedMps / 2));
    await tester.pumpAndSettle();
    expect(toastFinder, findsOneWidget);
    expect(vibrations, 1);
    expect(cardFinder, findsOneWidget);
    expect(find.descendant(of: cardFinder, matching: find.text(heading('9'))), findsOneWidget);
    expect(find.text('현재 거리: 위치 정보 없음'), findsOneWidget);
  });

  testWidgets('주행 기준 이상이면 토스트만, 토스트를 누르면 카드가 열린다', (tester) async {
    await start(tester);
    presenter.handleGranted(offer(['8'], kind: ShowKind.headsUp, speed: state.rules!.drivingSpeedMps * 3));
    await tester.pumpAndSettle();
    expect(toastFinder, findsOneWidget);
    expect(cardFinder, findsNothing);

    await tester.tap(toastFinder);
    await tester.pumpAndSettle();
    expect(cardFinder, findsOneWidget);
    expect(toastFinder, findsNothing);
    expect(find.descendant(of: cardFinder, matching: find.text(heading('8'))), findsOneWidget);
  });

  testWidgets('센서 속도를 모르면 주행 중으로 보고 카드를 열지 않는다', (tester) async {
    await start(tester);
    presenter.handleGranted(offer(['9'], kind: ShowKind.toastAndPage));
    await tester.pumpAndSettle();
    expect(toastFinder, findsOneWidget);
    expect(cardFinder, findsNothing);
  });

  testWidgets('지점 알림을 누르면 카드가 열리고, 묶음이면 묶음 지점을 코스 순서로 보여 준다', (tester) async {
    await start(tester);
    // 묶음의 5를 눌렀다 (판정은 가까운 5를 먼저 냈다). 코스 순서는 6-2 → 5.
    openFromNotification(spotPayload(id('5')), presenter);
    await tester.pumpAndSettle();
    expect(cardFinder, findsOneWidget);
    final first = tester.getTopLeft(find.descendant(of: cardFinder, matching: find.text(heading('6-2'))));
    final second = tester.getTopLeft(find.descendant(of: cardFinder, matching: find.text(heading('5'))));
    expect(first.dy, lessThan(second.dy));
  });

  testWidgets('카드의 현재 거리는 넘겨받은 위치로 메모리에서 갱신한다', (tester) async {
    await start(tester);
    presenter.openCardForSpot(id('9'));
    await tester.pumpAndSettle();
    final s = bspot('9');
    presenter.updatePosition(UiPosition(lat: s.lat, lng: s.lng));
    await tester.pump();
    expect(find.text('현재 거리 약 0m'), findsOneWidget);
    final p = frame.toLatLng(0, 250);
    presenter.updatePosition(UiPosition(lat: p.$1, lng: p.$2));
    await tester.pump();
    expect(find.text('현재 거리 약 250m'), findsOneWidget);
  });

  testWidgets('토스트는 정해진 시간이 지나면 사라진다', (tester) async {
    await start(tester);
    presenter.handleGranted(offer(['9'], kind: ShowKind.headsUp, speed: 20));
    await tester.pump();
    expect(toastFinder, findsOneWidget);
    await tester.pump(presenter.toastDuration);
    await tester.pumpAndSettle();
    expect(toastFinder, findsNothing);
  });

  testWidgets('앱 루트가 그려지기 전에 들어온 알림 탭도 첫 프레임 뒤에 카드를 연다', (tester) async {
    await start(tester, beforeMount: () => presenter.openCardForSpot(id('7')));
    expect(cardFinder, findsOneWidget);
    expect(find.descendant(of: cardFinder, matching: find.text(heading('7'))), findsOneWidget);
  });

  testWidgets('카드가 열려 있을 때 다른 지점 요청은 시트를 겹치지 않고 내용만 바꾼다', (tester) async {
    await start(tester);
    presenter.openCardForSpot(id('9'));
    await tester.pumpAndSettle();
    presenter.openCardForSpot(id('8'));
    await tester.pumpAndSettle();
    expect(cardFinder, findsOneWidget);
    expect(find.descendant(of: cardFinder, matching: find.text(heading('8'))), findsOneWidget);
    expect(find.descendant(of: cardFinder, matching: find.text(heading('9'))), findsNothing);
  });

  /// 지금 보이는 토스트의 제목. 없으면 null.
  String? visibleToast(WidgetTester tester) {
    final f = find.descendant(of: toastFinder, matching: find.byType(Text));
    return f.evaluate().isEmpty ? null : (tester.widget<Text>(f.first)).data;
  }

  testWidgets('같은 갱신에서 묶음이 아닌 지점 3개가 들어오면 지우지 않고 모두 차례로 보여 준다', (tester) async {
    await start(tester);
    final fast = state.rules!.drivingSpeedMps * 3;
    for (final c in ['9', '8', '7']) {
      presenter.handleGranted(offer([c], kind: ShowKind.headsUp, speed: fast));
    }
    expect(vibrations, 1, reason: '줄에 넣을 때는 울리지 않는다. 보인 토스트 수만큼');
    final seen = <String>[];
    void look() {
      final v = visibleToast(tester);
      if (v != null && (seen.isEmpty || seen.last != v)) seen.add(v);
    }

    await tester.pump();
    look();
    // 줄이 있으면 짧은 시간마다 넘긴다. 마지막 것은 원래 시간만큼 보인다.
    for (var i = 0; i < 2; i++) {
      await tester.pump(presenter.toastQueuedDuration);
      look();
    }
    expect(seen, [bspot('9').name, bspot('8').name, bspot('7').name]);
    expect(vibrations, 3, reason: '진동은 보여 줄 때마다');
    expect(presenter.toastShownCount, 3);
    await tester.pump(presenter.toastDuration - const Duration(milliseconds: 1));
    expect(visibleToast(tester), bspot('7').name, reason: '마지막 토스트는 줄이 없으니 원래 시간만큼');
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pumpAndSettle();
    expect(toastFinder, findsNothing);
  });

  testWidgets('토스트를 누르면 다음 토스트로 넘어간다', (tester) async {
    await start(tester);
    final fast = state.rules!.drivingSpeedMps * 3;
    presenter.handleGranted(offer(['9'], kind: ShowKind.headsUp, speed: fast));
    presenter.handleGranted(offer(['8'], kind: ShowKind.headsUp, speed: fast));
    await tester.pump();
    await tester.tap(toastFinder);
    await tester.pumpAndSettle();
    expect(find.descendant(of: cardFinder, matching: find.text(heading('9'))), findsOneWidget);
    expect(visibleToast(tester), bspot('8').name);
  });

  testWidgets('카드가 열려 있으면 자동 열기로 바꾸지 않고, 토스트를 누르면 바뀐다', (tester) async {
    await start(tester);
    final slow = state.rules!.drivingSpeedMps / 2;
    // 자동으로 열린 카드
    presenter.handleGranted(offer(['9'], kind: ShowKind.toastAndPage, speed: slow));
    await tester.pumpAndSettle();
    expect(find.descendant(of: cardFinder, matching: find.text(heading('9'))), findsOneWidget);
    presenter.clearToastsForTest();
    await tester.pumpAndSettle();
    // 같은 조건의 다음 지점: 토스트만, 카드는 그대로
    presenter.handleGranted(offer(['8'], kind: ShowKind.toastAndPage, speed: slow));
    await tester.pumpAndSettle();
    expect(find.descendant(of: cardFinder, matching: find.text(heading('9'))), findsOneWidget);
    expect(find.descendant(of: cardFinder, matching: find.text(heading('8'))), findsNothing);
    expect(visibleToast(tester), bspot('8').name);
    await tester.tap(toastFinder);
    await tester.pumpAndSettle();
    expect(find.descendant(of: cardFinder, matching: find.text(heading('8'))), findsOneWidget);
    expect(find.descendant(of: cardFinder, matching: find.text(heading('9'))), findsNothing);
  });

  testWidgets('사용자가 연 카드도 자동 열기로 바뀌지 않는다', (tester) async {
    await start(tester);
    openFromNotification(spotPayload(id('7')), presenter);
    await tester.pumpAndSettle();
    presenter.handleGranted(offer(['8'], kind: ShowKind.toastAndPage, speed: state.rules!.drivingSpeedMps / 2));
    await tester.pumpAndSettle();
    expect(find.descendant(of: cardFinder, matching: find.text(heading('7'))), findsOneWidget);
    expect(find.descendant(of: cardFinder, matching: find.text(heading('8'))), findsNothing);
    expect(cardFinder, findsOneWidget);
  });

  group('앱이 뒤로 갈 때 줄을 선 토스트 (B1 후속)', () {
    // 생명주기는 정해진 순서로만 바뀐다 (resumed ↔ inactive ↔ hidden ↔ paused).
    void goBackground(WidgetTester tester) {
      foreground = false;
      for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
    }

    void goForeground(WidgetTester tester) {
      for (final s in [AppLifecycleState.hidden, AppLifecycleState.inactive, AppLifecycleState.resumed]) {
        tester.binding.handleAppLifecycleStateChanged(s);
      }
      foreground = true;
    }

    Future<void> queueThree(WidgetTester tester) async {
      final fast = state.rules!.drivingSpeedMps * 3;
      for (final c in ['9', '8', '7']) {
        presenter.handleGranted(offer([c], kind: ShowKind.headsUp, speed: fast));
      }
      await tester.pump();
    }

    testWidgets('뒤로 가면 남은 토스트가 알림으로 하나씩 나가고, 보이던 토스트는 다시 알리지 않는다', (tester) async {
      await start(tester);
      await queueThree(tester);
      expect(visibleToast(tester), bspot('9').name);

      goBackground(tester);
      await tester.pump();
      expect([for (final n in uiNotifier.shown) codeOf(n.spotId)], ['8', '7'], reason: '온 순서대로 하나씩');
      expect(presenter.pendingToasts, isEmpty);

      // 시간이 지나도 줄에서 나온 토스트가 따로 보이지 않는다 (토스트와 알림이 겹치지 않는다).
      await tester.pump(presenter.toastDuration * 3);
      expect(presenter.toastShownCount, 1);
      expect(vibrations, presenter.toastShownCount);
      expect(uiNotifier.shown, hasLength(2));
      // 표시 수 = 보인 토스트 + 알림
      expect(presenter.toastShownCount + uiNotifier.shown.length, 3);

      // 다시 앞으로 와도 이미 알림으로 나간 것은 토스트로 다시 나오지 않는다.
      goForeground(tester);
      await tester.pump(presenter.toastDuration);
      expect(presenter.toastShownCount, 1);
      expect(toastFinder, findsNothing);
    });

    testWidgets('생명주기 알림보다 토스트 타이머가 먼저 돌아도 뒤에서는 토스트로 보이지 않고 알림으로 나간다', (tester) async {
      await start(tester);
      await queueThree(tester);
      foreground = false; // 생명주기 알림은 아직 오지 않았다
      await tester.pump(presenter.toastQueuedDuration);
      expect(presenter.toastShownCount, 1);
      expect([for (final n in uiNotifier.shown) codeOf(n.spotId)], ['8', '7']);
      expect(toastFinder, findsNothing, reason: '보이던 토스트는 넘길 때 내려간다');
      // 뒤늦게 온 생명주기 알림은 할 일이 없다.
      goBackground(tester);
      await tester.pump();
      expect(uiNotifier.shown, hasLength(2));
      goForeground(tester);
    });

    testWidgets('토스트 줄의 상한은 켠 코스 지점 수이고, 넘치는 것은 버리지 않고 알림으로 보낸다', (tester) async {
      await start(tester);
      final limit = presenter.toastQueueLimit;
      expect(limit, exampleCourse.spots.length);
      final fast = state.rules!.drivingSpeedMps * 3;
      for (var i = 0; i < limit + 3; i++) {
        presenter.handleGranted(offer(['9'], kind: ShowKind.headsUp, speed: fast));
      }
      await tester.pump();
      expect(presenter.pendingToasts, hasLength(limit));
      expect(uiNotifier.shown, hasLength(2), reason: '1개는 보이고, 상한만큼 줄을 서고, 나머지 2개는 알림');
      expect(vibrations, 1);
    });
  });
}
