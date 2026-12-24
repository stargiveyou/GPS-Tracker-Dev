// 화면 ↔ 헤드리스 넘기기 (M3 B1, lib/background/ui_bridge.dart).
//   - 판정은 헤드리스 쪽 BackgroundRunner(Judge 하나)만 한다. 화면은 넘겨받은 표시만 보여 준다.
//   - 같은 이벤트로 토스트와 알림이 둘 다 뜨거나 둘 다 안 뜨지 않는다 (앞뒤가 바뀌는 순간 포함).
// 실제 ReceivePort/SendPort를 쓰고, 포트 이름 목록만 메모리 구현으로 바꾼다 (테스트끼리 섞이지 않게).
//
// [합성] 위치 열은 test/judge/synth.dart로 만든다. Husky 시나리오(docs/scenarios/)를 대신하지 않는다.
import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:proximity_guide/background/background_main.dart';
import 'package:proximity_guide/background/background_runner.dart';
import 'package:proximity_guide/background/channels.dart';
import 'package:proximity_guide/background/ui_bridge.dart';
import 'package:proximity_guide/data/local_store.dart';
import 'package:proximity_guide/judge/models.dart';
import 'package:proximity_guide/ui/spot_presenter.dart';

import '../judge/judge_test.dart' show inOrderDrive;
import '../judge/synth.dart';
import 'background_test.dart' show FakeNotifier, channel, fromNative, sampleMap;

/// 넘기기 시간 제한 (테스트용). 병렬 실행으로 느려져도 claim이 늦지 않게 넉넉히 둔다.
const handoffTimeout = Duration(milliseconds: 500);

/// 메시지가 오가기를 기다리는 짧은 시간.
const tick = Duration(milliseconds: 50);

SpotOffer offer(String code, {ShowKind kind = ShowKind.headsUp, double? speed}) =>
    SpotOffer(spotIds: [id(code)], title: code, body: '', kind: kind, sensorSpeedMps: speed);

/// 화면 쪽 한 벌: presenter + receiver. 앞뒤 상태는 [foreground]로 바꾼다.
class Screen {
  Screen(this.ports,
      {this.foreground = true,
      Duration grantWait = const Duration(milliseconds: 2000),
      Duration timeout = handoffTimeout,
      this.settings = const AppSettings()}) {
    presenter = SpotPresenter(
      isForeground: () => foreground,
      rules: () => rules,
      bundle: () => exampleBundle,
      activeCourseId: () => exampleCourse.id,
      notifier: uiNotifier,
      vibrate: () => vibrations++,
      settings: () => settings,
    );
    receiver = UiSpotReceiver(
      isForeground: () => foregroundForClaim?.call() ?? foreground,
      onGranted: presenter.handleGranted,
      onPosition: presenter.updatePosition,
      ports: ports,
      grantWait: grantWait,
      handoffTimeout: timeout,
    )..start();
  }

  final PortDirectory ports;
  bool foreground;

  /// 화면 쪽 앱 설정 (AppState.settings 대신).
  AppSettings settings;

  /// claim을 정하는 순간에만 다른 값을 쓰고 싶을 때 (앞뒤가 바뀌는 순간 흉내).
  bool Function()? foregroundForClaim;
  final uiNotifier = FakeNotifier();
  var vibrations = 0;
  late final SpotPresenter presenter;
  late final UiSpotReceiver receiver;

  /// 토스트로 맡은 수: 이미 보였거나 줄을 서 있는 것 (줄을 선 것은 나중에 보이거나 알림으로 넘어간다, 둘 중 하나).
  int get toasts => presenter.toastShownCount + presenter.pendingToasts.length;
  int get fallback => presenter.fallbackNotificationCount;

  void dispose() {
    receiver.stop();
    presenter.dispose();
  }
}

Future<void> settle() => Future<void>.delayed(tick * 2);

/// 멈춘 횟수. 메시지에 실린 프록시는 클로저째 복사되므로 지역 변수가 아니라 최상위 변수로 센다.
var stalls = 0;

/// isolate의 이벤트 루프를 [d]만큼 동기적으로 멈춘다 (실기기에서 엔진이 잠깐 멈추는 상황 흉내).
void stall(Duration d) {
  stalls++;
  final sw = Stopwatch()..start();
  while (sw.elapsed < d) {}
}

/// 보내는 메시지를 가로채 바꾸거나, 보낸 뒤에 무언가를 하는 SendPort.
class ProxyPort implements SendPort {
  ProxyPort(this.target, {this.rewrite, this.after});
  final SendPort target;
  final Object? Function(Object? m)? rewrite;
  final void Function(Object? m)? after;

  @override
  void send(Object? message) {
    target.send(rewrite?.call(message) ?? message);
    after?.call(message);
  }
}

/// 메시지 종류.
String? typeOf(Object? m) => m is Map ? m['type'] as String? : null;

/// 화면 포트를 프록시로 바꿔, 화면이 offer에 답할 때 쓰는 reply 포트와 grant 포트에 끼어든다.
/// [afterClaim]: 화면이 claim을 보낸 직후 (헤드리스가 claim을 처리하기 전). [afterGrant]: 헤드리스가 grant를 보낸
/// 직후 (화면이 grant를 처리하기 전).
void interpose(MemoryPortDirectory ports, {void Function()? afterClaim, void Function()? afterGrant}) {
  final real = ports.lookup(uiPortName)!;
  ports.remove(uiPortName);
  ports.register(
    ProxyPort(real, rewrite: (m) {
      if (typeOf(m) != 'offer') return null;
      final offer = Map<Object?, Object?>.of(m! as Map);
      final reply = offer['reply']! as SendPort;
      offer['reply'] = ProxyPort(
        reply,
        rewrite: (c) {
          if (typeOf(c) != 'claim' || afterGrant == null) return null;
          final claim = Map<Object?, Object?>.of(c! as Map);
          claim['grant'] = ProxyPort(claim['grant']! as SendPort, after: (g) {
            if (typeOf(g) == 'grant') afterGrant();
          });
          return claim;
        },
        after: (c) {
          if (typeOf(c) == 'claim') afterClaim?.call();
        },
      );
      return offer;
    }),
    uiPortName,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('넘기기 약속', () {
    late MemoryPortDirectory ports;
    late FakeNotifier inner;
    late UiHandoffNotifier handoff;
    setUp(() {
      ports = MemoryPortDirectory();
      inner = FakeNotifier();
      handoff = UiHandoffNotifier(inner: inner, ports: ports, timeout: handoffTimeout);
    });

    Future<void> show(SpotOffer o) => handoff.showSpot(
        spotId: o.spotId, title: o.title, body: o.body, kind: o.kind, spotIds: o.spotIds, sensorSpeedMps: o.sensorSpeedMps);

    test('화면이 앞이면 토스트 1번·알림 0번 (진동 1번)', () async {
      final screen = Screen(ports);
      await show(offer('9'));
      await settle();
      expect(screen.toasts, 1);
      expect(screen.vibrations, 1);
      expect(inner.shown, isEmpty);
      expect(screen.fallback, 0);
      screen.dispose();
    });

    test('화면이 뒤면 알림 1번·토스트 0번', () async {
      final screen = Screen(ports, foreground: false);
      await show(offer('9'));
      await settle();
      expect(inner.shown, hasLength(1));
      expect(screen.toasts, 0);
      expect(screen.fallback, 0);
      screen.dispose();
    });

    test('화면 엔진이 없으면 바로 알림', () async {
      await show(offer('9'));
      expect(inner.shown, hasLength(1));
    });

    test('화면 엔진이 죽었는데 포트 이름이 남았으면 시간 초과 뒤 알림 (못 정하면 알림 쪽)', () async {
      final dead = ReceivePort();
      ports.register(dead.sendPort, uiPortName);
      dead.close();
      final sw = Stopwatch()..start();
      await show(offer('9'));
      expect(inner.shown, hasLength(1));
      expect(sw.elapsed, greaterThanOrEqualTo(handoffTimeout));
    });

    test('claim 순간에는 앞이었는데 grant 받을 때 뒤로 갔으면 화면 쪽이 알림을 띄운다 (한 번만)', () async {
      final screen = Screen(ports)..foregroundForClaim = (() => true);
      screen.foreground = false; // grant를 받아 보여 줄 때는 뒤
      await show(offer('9'));
      await settle();
      expect(inner.shown, isEmpty, reason: '헤드리스는 화면에 맡겼다');
      expect(screen.fallback, 1);
      expect(screen.uiNotifier.shown.single.spotId, id('9'));
      expect(screen.toasts, 0);
      screen.dispose();
    });

    test('시간이 넘은 뒤 온 claim에는 grant를 보내지 않아 화면은 보여 주지 않는다', () async {
      final ui = ReceivePort();
      ports.register(ui.sendPort, uiPortName);
      final grants = <Object?>[];
      ui.listen((m) async {
        if (m is! Map || m['type'] != 'offer') return;
        await Future<void>.delayed(handoffTimeout * 2); // 늦게 답한다
        final grant = ReceivePort()..listen(grants.add);
        (m['reply'] as SendPort).send({'type': 'claim', 'id': m['id'], 'grant': grant.sendPort});
        Timer(handoffTimeout * 2, grant.close);
      });
      await show(offer('9'));
      expect(inner.shown, hasLength(1));
      await Future<void>.delayed(handoffTimeout * 3);
      expect(grants, isEmpty);
      ui.close();
    });

    test('앞뒤가 수시로 바뀌어도 표시마다 정확히 한 번 (토스트+화면 쪽 알림+헤드리스 알림 = 표시 수)', () async {
      final rnd = math.Random(7);
      final screen = Screen(ports);
      // claim 순간과 grant 순간에 각각 무작위로 앞뒤를 정한다.
      screen.foregroundForClaim = () {
        screen.foreground = rnd.nextBool();
        return rnd.nextBool();
      };
      const n = 40;
      for (var i = 0; i < n; i++) {
        await show(offer('9'));
      }
      await settle();
      expect(screen.toasts + screen.fallback + inner.shown.length, n);
      screen.dispose();
    });

    // 멈춤 회귀 (B1 반려 1). 시간은 짧게 줄이고 비율은 앱과 같게 둔다: 결정 T < 화면 기다림 G, 멈춤 > G.
    const t = Duration(milliseconds: 150), g = Duration(milliseconds: 450), longStall = Duration(milliseconds: 700);

    test('헤드리스가 claim을 큐에 받은 채 화면 기다림보다 오래 멈추면 grant 대신 알림 (둘 다 0이 아니다)', () async {
      handoff = UiHandoffNotifier(inner: inner, ports: ports, timeout: t);
      final screen = Screen(ports, grantWait: g, timeout: t);
      stalls = 0;
      // 화면이 claim을 보낸 직후 isolate를 멈춘다. 깨어나면 큐에는 claim이 Timer들보다 먼저 있다.
      interpose(ports, afterClaim: () => stall(longStall));
      await show(offer('9'));
      await Future<void>.delayed(g * 2);
      expect(stalls, greaterThanOrEqualTo(1));
      expect(inner.shown, hasLength(1), reason: '시간이 넘은 claim에는 grant를 보내지 않고 알림');
      expect(screen.toasts, 0);
      expect(screen.fallback, 0);
      screen.dispose();
    });

    test('헤드리스가 결정 시간 안에서 잠깐 멈추면 그대로 화면이 맡는다', () async {
      handoff = UiHandoffNotifier(inner: inner, ports: ports, timeout: t * 4);
      final screen = Screen(ports, grantWait: g * 4, timeout: t * 4);
      interpose(ports, afterClaim: () => stall(t));
      await show(offer('9'));
      await settle();
      expect(screen.toasts, 1);
      expect(inner.shown, isEmpty);
      screen.dispose();
    });

    test('grant가 도착한 뒤 화면 isolate가 기다림보다 오래 멈춰도 grant를 버리지 않는다 (둘 다 0이 아니다)', () async {
      // 헤드리스가 제때 grant를 보내야 하는 경우라, 병렬 실행으로 느려져도 결정 시간을 넘지 않게 넉넉히 둔다.
      const t = handoffTimeout, g = Duration(milliseconds: 1200), longStall = Duration(milliseconds: 1500);
      handoff = UiHandoffNotifier(inner: inner, ports: ports, timeout: t);
      final screen = Screen(ports, grantWait: g, timeout: t);
      stalls = 0;
      interpose(ports, afterGrant: () => stall(longStall));
      // 멈추기 전에 이미 큐에 들어간 Timer 깨우기가 하나 있으면, 깨어난 뒤 그 처리에서 기한이 지난 Timer가 모두 돈다
      // (VM은 한 번 깨울 때 기한이 지난 Timer를 몰아서 돌린다). 화면의 grant 기다림 Timer도 grant 메시지보다 먼저 돈다.
      interpose(ports, afterClaim: () {
        Timer(const Duration(milliseconds: 1), () {});
        stall(const Duration(milliseconds: 20));
      });
      await show(offer('9'));
      await Future<void>.delayed(g * 2);
      expect(stalls, 2, reason: 'claim 뒤 짧게, grant 뒤 길게');
      expect(inner.shown, isEmpty, reason: '헤드리스는 화면에 맡겼다');
      expect(screen.toasts, 1, reason: 'grant를 받았으면 화면이 꼭 보여 준다');
      expect(screen.fallback, 0);
      screen.dispose();
    });

    test('화면 isolate가 offer를 받기 전에 멈추면 claim이 늦어 알림 (둘 다 1이 아니다)', () async {
      handoff = UiHandoffNotifier(inner: inner, ports: ports, timeout: t);
      final screen = Screen(ports, grantWait: g, timeout: t);
      final real = ports.lookup(uiPortName)!;
      ports.remove(uiPortName);
      ports.register(ProxyPort(real, after: (m) {
        if (typeOf(m) == 'offer') stall(longStall);
      }), uiPortName);
      await show(offer('9'));
      await Future<void>.delayed(g * 2);
      expect(inner.shown, hasLength(1));
      expect(screen.toasts, 0);
      expect(screen.fallback, 0);
      screen.dispose();
    });

    test('같은 위치 갱신에서 묶음이 아닌 지점 3개가 오면 셋 다 화면에 맡겨지고 차례로 줄을 선다', () async {
      final screen = Screen(ports);
      await Future.wait([show(offer('9')), show(offer('8')), show(offer('7'))]);
      await settle();
      expect(inner.shown, isEmpty);
      expect(screen.toasts, 3);
      expect([screen.presenter.toast!.title, for (final p in screen.presenter.pendingToasts) p.title], ['9', '8', '7']);
      screen.dispose();
    });
  });

  group('헤드리스 판정 → 화면 (위치 흐름 전체)', () {
    tearDown(() =>
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

    /// 헤드리스 판정 한 벌 (backgroundMain과 같은 연결: UiHandoffNotifier + 위치 넘기기).
    Future<(MemoryStore, FakeNotifier)> headless(MemoryPortDirectory ports) async {
      final kv = MemoryStore();
      final store = LocalStore(kv);
      await store.saveBundle(exampleBundle);
      await store.saveActiveCourseId(exampleCourse.id);
      await store.saveDestination(exampleCourse.firstSpotId);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async => null);
      final inner = FakeNotifier();
      final ui = UiHandoffNotifier(inner: inner, ports: ports, timeout: handoffTimeout);
      final runner = BackgroundRunner(store: store, rules: rules, host: MethodChannelBackgroundHost(channel), notifier: ui);
      await runner.start();
      bindBackgroundChannel(channel, runner, onLocationForUi: ui.forwardLocation);
      return (kv, inner);
    }

    Future<void> feed(Iterable<LocationSample> samples) async {
      await fromNative('onWake', {'cause': WakeCause.geofenceEnter.wire});
      for (final s in samples) {
        await fromNative('onLocation', sampleMap(s));
      }
      await settle();
    }

    test('화면이 앞이면 지점마다 토스트 1번·알림 0번, 묶음(6-2·5)은 한 번', () async {
      final ports = MemoryPortDirectory();
      final (kv, inner) = await headless(ports);
      final screen = Screen(ports);
      await feed(inOrderDrive(kmh(30)));
      expect(screen.toasts, 6);
      expect(inner.shown, isEmpty);
      expect(screen.fallback, 0);
      expect(screen.presenter.position, isNotNull, reason: '현재 거리용 위치가 화면에 온다');
      // 저장 키는 정해진 다섯 가지뿐 (위치·거리를 저장하지 않는다).
      expect(kv.values.keys.toSet().difference(LocalStore.allowedKeys), isEmpty);
      screen.dispose();
    });

    test('화면이 뒤면 같은 흐름으로 알림 6번·토스트 0번', () async {
      final ports = MemoryPortDirectory();
      final (_, inner) = await headless(ports);
      final screen = Screen(ports, foreground: false);
      await feed(inOrderDrive(kmh(30)));
      expect([for (final n in inner.shown) codeOf(n.spotId)], ['9', '8', '7', '6-1', '5', '4']);
      expect(screen.toasts, 0);
      screen.dispose();
    });

    test('흐름 중간에 앞뒤가 바뀌어도 지점마다 정확히 한 번', () async {
      final ports = MemoryPortDirectory();
      final (_, inner) = await headless(ports);
      final screen = Screen(ports);
      final samples = inOrderDrive(kmh(30));
      await fromNative('onWake', {'cause': WakeCause.geofenceEnter.wire});
      for (final (i, s) in samples.indexed) {
        if (i % 37 == 0) screen.foreground = !screen.foreground;
        await fromNative('onLocation', sampleMap(s));
      }
      await settle();
      expect(screen.toasts + screen.fallback + inner.shown.length, 6);
      screen.dispose();
    });

    test('저속(센서 속도가 주행 기준 미만)이면 카드가 자동으로 열리고, 센서 속도가 없으면 열리지 않는다', () async {
      final ports = MemoryPortDirectory();
      await headless(ports);
      final screen = Screen(ports);
      final slow = (PathBuilder()
            ..startAt('9', dx: -300)
            ..driveToSpot('9', rules.drivingSpeedMps / 2))
          .samples;
      await feed(slow);
      expect(screen.toasts, 1);
      expect(screen.presenter.cardSpotIds, [id('9')]);
      screen.dispose();

      final ports2 = MemoryPortDirectory();
      await headless(ports2);
      final screen2 = Screen(ports2);
      final noSpeed = [
        for (final s in slow)
          LocationSample(t: s.t, lat: s.lat, lng: s.lng, accuracyM: s.accuracyM, headingDeg: s.headingDeg),
      ];
      await feed(noSpeed);
      expect(screen2.toasts, 1);
      expect(screen2.presenter.cardSpotIds, isNull, reason: '속도를 모르면 주행 중으로 본다');
      screen2.dispose();
    });
  });
}
