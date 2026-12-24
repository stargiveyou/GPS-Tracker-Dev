// 헤드리스 판정이 설정과 화면의 투어 상태 변경을 따르는지 (M3 B4).
//   - 알림 끔: 화면이 맡지 않은 표시는 알림 없이 끝난다 (의도한 0건). 앱이 앞이면 토스트는 그대로.
//     B1의 '토스트와 알림 중 정확히 하나'는 알림이 켜져 있을 때의 규칙이다. 꺼져 있으면 '토스트 하나 또는 의도한 0건'.
//   - 진동 끔: 알림을 진동 없는 채널로 띄운다.
//   - 본 지점 기록 초기화: 화면이 헤드리스에 요청하면(ui_bridge 'reset') 헤드리스가 옛 표시 시각을 지우고, 같은 지점을
//     다시 표시할 수 있다. 위치 처리 도중 끼어드는 경우는 tour_requests_test.dart.
//   - 다시 보기에서 고른 목적지: 요청('setDestination')으로 판정기의 목적지가 되고, 그 뒤 넘기기도 판정기와 같다.
//     바뀌면 화면에 'tour'로 알린다.
// [합성] 위치 열은 test/judge/synth.dart로 만든다. Husky 시나리오(docs/scenarios/)를 대신하지 않는다.
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:proximity_guide/background/background_main.dart';
import 'package:proximity_guide/background/background_runner.dart';
import 'package:proximity_guide/background/channels.dart';
import 'package:proximity_guide/background/ui_bridge.dart';
import 'package:proximity_guide/background/wake_log.dart';
import 'package:proximity_guide/data/local_store.dart';
import 'package:proximity_guide/judge/judge.dart';
import 'package:proximity_guide/judge/models.dart';

import '../judge/judge_test.dart' show inOrderDrive;
import '../judge/synth.dart';
import 'background_test.dart' show FakeNotifier, channel, fromNative, sampleMap;
import 'ui_bridge_test.dart' show Screen, handoffTimeout, settle;

class Headless {
  Headless(this.kv, this.store, this.inner, this.handoff);
  late final BackgroundRunner runner;
  final MemoryStore kv;
  final LocalStore store;
  final FakeNotifier inner;
  final UiHandoffNotifier handoff;
  var tourChanges = 0;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final engines = <Headless>[];
  tearDown(() {
    for (final h in engines) {
      h.runner.requests?.stop();
    }
    engines.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  /// backgroundMain과 같은 연결. [settings]는 저장소에 넣는다 (화면의 설정 화면이 쓴 값).
  Future<Headless> headless(MemoryPortDirectory ports, {AppSettings settings = const AppSettings(), String? dest}) async {
    final kv = MemoryStore();
    final store = LocalStore(kv);
    await store.saveBundle(exampleBundle);
    await store.saveActiveCourseId(exampleCourse.id);
    await store.saveDestination(dest ?? exampleCourse.firstSpotId);
    await store.saveSettings(settings);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async => null);
    final inner = FakeNotifier();
    final ui = UiHandoffNotifier(inner: inner, ports: ports, timeout: handoffTimeout);
    final h = Headless(kv, store, inner, ui);
    final runner = await startBackground(
      channel: channel,
      kv: kv,
      notifier: ui,
      loadRules: () async => rules,
      onLocationForUi: ui.forwardLocation,
      onTourChangedForUi: () {
        h.tourChanges++;
        ui.forwardTourChanged();
      },
      requestPorts: ports,
    );
    h.runner = runner!;
    engines.add(h);
    return h;
  }

  Future<void> feed(Iterable<LocationSample> samples) async {
    await fromNative('onWake', {'cause': WakeCause.geofenceEnter.wire});
    for (final s in samples) {
      await fromNative('onLocation', sampleMap(s));
    }
    await settle();
  }

  group('알림 설정', () {
    test('알림을 끄고 앱이 뒤에 있으면 지점 알림은 의도적으로 0건이다 (토스트도 0건)', () async {
      final ports = MemoryPortDirectory();
      final h = await headless(ports, settings: const AppSettings(notifications: false));
      final screen = Screen(ports, foreground: false, settings: const AppSettings(notifications: false));
      await feed(inOrderDrive(kmh(30)));
      expect(h.inner.shown, isEmpty, reason: '알림 끔: 의도한 0건');
      expect(h.inner.notifyFalseCalls, 0, reason: '알림 객체를 부르지도 않는다');
      expect(screen.toasts, 0);
      expect(h.handoff.suppressedCount, 6, reason: '지점 6곳(묶음 하나)이 모두 알림 없이 끝났다');
      // startBackground는 디버그 빌드에서 깨우기 기록(WakeLog.debugKey, 디버그 전용 예외)을 남긴다.
      expect(h.kv.values.keys.toSet().difference({...LocalStore.allowedKeys, WakeLog.debugKey}), isEmpty);
      screen.dispose();
    });

    test('알림을 꺼도 앱이 앞에 있으면 토스트는 그대로 뜬다', () async {
      final ports = MemoryPortDirectory();
      final h = await headless(ports, settings: const AppSettings(notifications: false));
      final screen = Screen(ports, settings: const AppSettings(notifications: false));
      await feed(inOrderDrive(kmh(30)));
      expect(screen.toasts, 6);
      expect(h.inner.shown, isEmpty);
      expect(h.handoff.suppressedCount, 0);
      screen.dispose();
    });

    test('알림을 끄면 앞뒤가 수시로 바뀌어도 토스트 + 의도한 0건 = 표시 수, 알림은 0건', () async {
      final ports = MemoryPortDirectory();
      final h = await headless(ports, settings: const AppSettings(notifications: false));
      final rnd = math.Random(11);
      final screen = Screen(ports, settings: const AppSettings(notifications: false));
      screen.foregroundForClaim = () {
        screen.foreground = rnd.nextBool(); // grant 받을 때
        return rnd.nextBool(); // claim 정할 때
      };
      await feed(inOrderDrive(kmh(30)));
      screen.presenter.flushPendingToNotifications();
      expect(h.inner.shown, isEmpty);
      expect(screen.uiNotifier.shown, isEmpty);
      expect(screen.presenter.toastShownCount + screen.presenter.pendingToasts.length + h.handoff.suppressedCount +
              screen.presenter.suppressedNotificationCount,
          6);
      screen.dispose();
    });

    test('알림을 켜 두면 같은 흐름에서 토스트+알림 = 표시 수 (정확히 하나 규칙)', () async {
      final ports = MemoryPortDirectory();
      final h = await headless(ports);
      final rnd = math.Random(11);
      final screen = Screen(ports);
      screen.foregroundForClaim = () {
        screen.foreground = rnd.nextBool();
        return rnd.nextBool();
      };
      await feed(inOrderDrive(kmh(30)));
      expect(screen.toasts + screen.fallback + h.inner.shown.length, 6);
      expect(h.handoff.suppressedCount, 0);
      screen.dispose();
    });
  });

  test('진동을 끄면 헤드리스 알림을 진동 없이 띄운다', () async {
    final ports = MemoryPortDirectory();
    final h = await headless(ports, settings: const AppSettings(vibration: false));
    await feed(inOrderDrive(kmh(30)));
    expect(h.inner.shown, hasLength(6));
    expect(h.inner.vibrations, everyElement(isFalse));
  });

  group('본 지점 기록 초기화', () {
    // 9에 들어갔다 나와서(이탈 반경 밖) 쿨다운 안에 다시 들어간다.
    List<LocationSample> leg(PathBuilder b) => b.samples;
    PathBuilder visitNine(PathBuilder b) => b
      ..driveToSpot('9', kmh(30))
      ..driveToSpot('9', kmh(30), dx: -400);

    Future<int> run({required bool reset}) async {
      final ports = MemoryPortDirectory();
      final h = await headless(ports, settings: const AppSettings());
      final b = PathBuilder()..startAt('9', dx: -400);
      visitNine(b);
      final first = leg(b).length;
      visitNine(b);
      final all = leg(b);
      await feed(all.take(first));
      expect(h.inner.shown, hasLength(1), reason: '처음 들어가면 표시');
      if (reset) {
        // 설정 화면의 초기화 (AppState.clearLastShown → 안내 중이면 헤드리스에 요청).
        final r = await HeadlessRequester(ports: ports).resetShown(writeDirect: () => h.store.saveLastShown(const {}));
        expect(r, TourRequestResult.applied);
        expect(await h.store.loadLastShown(), isEmpty);
      }
      await feed(all.skip(first));
      if (reset) {
        // 헤드리스가 옛 표시 시각으로 덮어쓰지 않았다: 저장소에는 다시 표시한 시각 하나만.
        final stored = await h.store.loadLastShown();
        expect(stored.keys, [id('9')]);
        expect(stored[id('9')]!.millisecondsSinceEpoch, greaterThan((all[first - 1].t * 1000).round()),
            reason: '두 번째로 들어갔을 때의 시각');
      }
      return h.inner.shown.length;
    }

    test('초기화하지 않으면 쿨다운 안에 다시 들어가도 표시하지 않는다', () async {
      expect(await run(reset: false), 1);
    });

    test('초기화하면 헤드리스가 계속 돌고 있어도 쿨다운이 풀려 같은 지점을 다시 표시한다', () async {
      expect(await run(reset: true), 2);
    });
  });

  group('다시 보기에서 고른 목적지', () {
    test('처음에 고른 목적지(7)로 판정기가 시작하고, 넘기기도 같은 저장 상태의 판정기와 같다', () async {
      final ports = MemoryPortDirectory();
      final h = await headless(ports, dest: id('7'));
      final samples = inOrderDrive(kmh(30));
      await feed(samples);
      final ref = runJudge(
          JudgeSetup(rules: rules, course: exampleCourse, destinationSpotId: id('7')), samples);
      final last = ref.whereType<DestinationChanged>().last.toSpotId;
      expect(await h.store.loadDestination(), last);
      // 9를 먼저 지났지만 목적지는 7로 남았다가, 7을 표시한 뒤 넘어간다.
      expect(codeOf(ref.whereType<DestinationChanged>().first.fromSpotId), '7');
    });

    test('도중에 고른 목적지를 판정기가 다음 위치부터 쓰고, 바뀌면 화면에 알린다', () async {
      final ports = MemoryPortDirectory();
      final h = await headless(ports);
      var uiReloads = 0;
      final receiver = UiSpotReceiver(
        isForeground: () => false,
        onGranted: (_) {},
        onPosition: (_) {},
        onTourChanged: () => uiReloads++,
        ports: ports,
      )..start();
      final samples = inOrderDrive(kmh(30));
      // 9를 표시하고 목적지가 8로 넘어간 직후까지.
      final refJudge = Judge(JudgeSetup(rules: rules, course: exampleCourse, destinationSpotId: exampleCourse.firstSpotId));
      var cut = 0;
      for (final (i, s) in samples.indexed) {
        if (refJudge.update(s).whereType<DestinationChanged>().isNotEmpty) {
          cut = i + 1;
          break;
        }
      }
      await feed(samples.take(cut));
      expect(await h.store.loadDestination(), id('8'));
      expect(uiReloads, greaterThan(0), reason: '헤드리스가 목적지를 넘기면 화면에 알린다');

      // 사용자가 다시 보기에서 4를 고른다 (AppState.chooseDestination → 안내 중이면 헤드리스에 요청).
      final before = uiReloads;
      final r = await HeadlessRequester(ports: ports)
          .setDestination(id('4'), writeDirect: () => h.store.saveDestination(id('4')));
      expect(r, TourRequestResult.applied);
      expect(await h.store.loadDestination(), id('4'));
      await settle();
      expect(uiReloads, greaterThan(before), reason: '요청을 반영하면 화면에 알린다');
      refJudge.destinationSpotId = id('4');
      final rest = samples.skip(cut).toList();
      for (final s in rest) {
        refJudge.update(s);
      }
      await feed(rest);
      expect(await h.store.loadDestination(), refJudge.destinationSpotId);
      receiver.stop();
    });
  });
}
