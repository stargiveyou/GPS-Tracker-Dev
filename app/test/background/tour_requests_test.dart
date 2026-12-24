// 화면 → 헤드리스 요청(목적지 고르기, 본 지점 기록 초기화)과 경합 (M3 B4 후속, 리더 결정).
//   - 요청을 위치 하나를 처리하는 도중 저장소 연산마다 끼워 넣어도: 지운 기록이 되살아나지 않고, 고른 목적지가 남는다.
//   - ack가 없으면 화면이 직접 쓴다 (헤드리스 포트 없음, 답 없는 포트, 헤드리스 저장 실패).
//   - 늦은 ack: 화면이 직접 쓴 값이 그 사이 헤드리스가 넘긴 목적지·새 표시 기록을 잠깐 덮어도 sync로 바로잡는다.
//   - 초기화 기준은 헤드리스가 요청을 처리하는 순간이다 (같은 줄의 처리 순서. 기기 시계를 쓰지 않는다).
// [합성] 위치 열은 test/judge/synth.dart로 만든다. Husky 시나리오(docs/scenarios/)를 대신하지 않는다.
import 'dart:async';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:proximity_guide/background/background_main.dart';
import 'package:proximity_guide/background/background_runner.dart';
import 'package:proximity_guide/background/channels.dart';
import 'package:proximity_guide/background/ui_bridge.dart';
import 'package:proximity_guide/config/display_policy.dart';
import 'package:proximity_guide/data/local_store.dart';
import 'package:proximity_guide/judge/judge.dart';
import 'package:proximity_guide/judge/models.dart';

import '../judge/judge_test.dart' show inOrderDrive;
import '../judge/synth.dart';
import 'background_test.dart' show FakeNotifier, channel;

/// 연산마다 [onOp]을 부르고 이벤트 루프를 한 번 돌리는 저장소 (그 사이 포트 메시지가 들어올 수 있게).
/// [gate]가 Future를 주면 그 쓰기를 그동안 붙잡는다.
class HookStore extends MemoryStore {
  int ops = 0;
  void Function(int n, String key)? onOp;
  Future<void>? Function(String key)? gate;

  Future<void> _op(String key) async {
    ops++;
    onOp?.call(ops, key);
    await Future<void>.delayed(Duration.zero);
  }

  @override
  Future<String?> getString(String key) async {
    await _op(key);
    return super.getString(key);
  }

  @override
  Future<void> setString(String key, String value) async {
    await _op(key);
    final g = gate?.call(key);
    if (g != null) await g;
    return super.setString(key, value);
  }

  @override
  Future<void> remove(String key) async {
    await _op(key);
    return super.remove(key);
  }
}

class Headless {
  Headless(this.kv, this.store, this.runner, this.inner);
  final HookStore kv;
  final LocalStore store;
  final BackgroundRunner runner;
  final FakeNotifier inner;

  Future<void> feed(Iterable<LocationSample> samples) async {
    for (final s in samples) {
      await runner.onLocation(s);
    }
  }

  void stop() => runner.requests?.stop();
}

final _engines = <Headless>[];

/// backgroundMain과 같은 연결 (startBackground가 요청 포트를 연다). [reuse]를 주면 그 저장소로 다시 뜬 엔진.
Future<Headless> headless(MemoryPortDirectory ports, {HookStore? reuse}) async {
  final kv = reuse ?? HookStore();
  final store = LocalStore(kv);
  if (reuse == null) {
    await store.saveBundle(exampleBundle);
    await store.saveActiveCourseId(exampleCourse.id);
    await store.saveDestination(exampleCourse.firstSpotId);
  }
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async => null);
  final inner = FakeNotifier();
  final runner = await startBackground(
    channel: channel,
    kv: kv,
    notifier: inner,
    loadRules: () async => rules,
    requestPorts: ports,
  );
  expect(runner, isNotNull);
  expect(ports.lookup(headlessPortName), isNotNull, reason: '헤드리스가 요청 포트를 연다');
  final h = Headless(kv, store, runner!, inner);
  _engines.add(h);
  return h;
}

Judge refJudge() =>
    Judge(JudgeSetup(rules: rules, course: exampleCourse, destinationSpotId: exampleCourse.firstSpotId));

/// 기준 판정기(목적지 9로 시작)로 [code]를 처음 표시하는 위치의 순번.
int firstShow(List<LocationSample> samples, String code) {
  final ref = refJudge();
  for (final (i, s) in samples.indexed) {
    if (ref.update(s).whereType<SpotShown>().any((e) => e.spotIds.contains(id(code)))) return i;
  }
  throw StateError('$code 표시 없음');
}

/// [at] 위치를 처리하는 동안의 저장소 연산 수.
Future<int> opsDuring(List<LocationSample> samples, int at) async {
  final ports = MemoryPortDirectory();
  final h = await headless(ports);
  await h.feed(samples.take(at));
  h.kv.ops = 0;
  await h.runner.onLocation(samples[at]);
  return h.kv.ops;
}

Future<void> waitFor(bool Function() cond) async {
  for (var i = 0; i < 400 && !cond(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(cond(), isTrue);
}

int ms(double t) => (t * 1000).round();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() {
    for (final h in _engines) {
      h.stop();
    }
    _engines.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  final samples = inOrderDrive(kmh(30));

  test('기다림 시간은 위치 하나 처리(화면 넘기기 포함)보다 길다', () {
    expect(DisplayPolicy.headlessRequestTimeout, greaterThan(DisplayPolicy.uiHandoffTimeout * 2));
  });

  group('요청을 위치 처리 중 저장소 연산마다 끼워 넣기', () {
    test('초기화: 8을 표시하는 위치를 처리하는 중 어느 연산 사이에 요청해도 지운 9가 되살아나지 않는다', () async {
      final at8 = firstShow(samples, '8');
      final n = await opsDuring(samples, at8);
      expect(n, greaterThan(2), reason: '표시·저장이 있는 위치');
      for (var k = 1; k <= n; k++) {
        final ports = MemoryPortDirectory();
        final h = await headless(ports);
        await h.feed(samples.take(at8));
        expect((await h.store.loadLastShown()).keys, [id('9')]);
        final req = HeadlessRequester(ports: ports);
        Future<TourRequestResult>? pending;
        var direct = 0;
        h.kv.ops = 0;
        h.kv.onOp = (i, _) {
          if (i == k && pending == null) {
            pending = req.resetShown(writeDirect: () async {
              direct++;
              await h.store.saveLastShown(const {});
            });
          }
        };
        await h.runner.onLocation(samples[at8]);
        h.kv.onOp = null;
        expect(pending, isNotNull);
        expect(await pending, TourRequestResult.applied, reason: 'k=$k');
        expect(direct, 0, reason: 'k=$k: 헤드리스가 답했으므로 화면은 쓰지 않는다');
        expect(await h.store.loadLastShown(), isEmpty, reason: 'k=$k: 요청 전 표시(9, 8)를 모두 지웠다');
        expect(h.inner.shown.map((s) => codeOf(s.spotId)), ['9', '8']);

        await h.feed(samples.skip(at8 + 1));
        final stored = await h.store.loadLastShown();
        expect(stored.keys, isNot(contains(id('9'))), reason: 'k=$k: 지운 9가 되살아나지 않는다');
        expect(stored.values.every((t) => t.millisecondsSinceEpoch > ms(samples[at8].t)), isTrue,
            reason: 'k=$k: 남은 기록은 모두 초기화를 처리한 뒤의 표시');
        expect(stored.keys.map(codeOf).toSet(), containsAll(['7', '6-1', '5', '6-2', '4']),
            reason: 'k=$k: 초기화 뒤 표시는 남는다');
        h.stop();
      }
    });

    test('목적지: 9를 표시해 목적지를 8로 넘기는 위치를 처리하는 중 어느 연산 사이에 4를 골라도 4가 이긴다', () async {
      final at9 = firstShow(samples, '9');
      final n = await opsDuring(samples, at9);
      expect(n, greaterThan(2));
      // 기준: 9 표시 위치까지 원래 목적지로, 그 뒤부터 4로.
      final ref = refJudge();
      for (final s in samples.take(at9 + 1)) {
        ref.update(s);
      }
      expect(ref.destinationSpotId, id('8'), reason: '헤드리스가 그 위치에서 8로 넘긴다');
      ref.destinationSpotId = id('4');
      for (final s in samples.skip(at9 + 1)) {
        ref.update(s);
      }
      for (var k = 1; k <= n; k++) {
        final ports = MemoryPortDirectory();
        final h = await headless(ports);
        await h.feed(samples.take(at9));
        final req = HeadlessRequester(ports: ports);
        Future<TourRequestResult>? pending;
        var direct = 0;
        h.kv.ops = 0;
        h.kv.onOp = (i, _) {
          if (i == k && pending == null) {
            pending = req.setDestination(id('4'), writeDirect: () async {
              direct++;
              await h.store.saveDestination(id('4'));
            });
          }
        };
        await h.runner.onLocation(samples[at9]);
        h.kv.onOp = null;
        expect(await pending, TourRequestResult.applied, reason: 'k=$k');
        expect(direct, 0);
        expect(await h.store.loadDestination(), id('4'), reason: 'k=$k: 헤드리스가 넘긴 8로 덮이지 않는다');
        await h.feed(samples.skip(at9 + 1));
        expect(await h.store.loadDestination(), ref.destinationSpotId,
            reason: 'k=$k: 그 뒤 넘기기는 4를 기준으로 한 판정기와 같다');
        h.stop();
      }
    });
  });

  group('ack가 없으면 화면이 직접 쓴다', () {
    test('헤드리스 포트가 없으면(안내 꺼짐) 기다리지 않고 바로 쓴다', () async {
      final req = HeadlessRequester(ports: MemoryPortDirectory());
      var direct = 0;
      final sw = Stopwatch()..start();
      expect(await req.setDestination(id('4'), writeDirect: () async => direct++), TourRequestResult.wroteDirectly);
      expect(await req.resetShown(writeDirect: () async => direct++), TourRequestResult.wroteDirectly);
      expect(direct, 2);
      expect(sw.elapsed, lessThan(const Duration(milliseconds: 200)));
    });

    test('포트는 있는데 답이 없으면(헤드리스 멈춤·죽음) 기다림이 끝난 뒤 쓴다', () async {
      final ports = MemoryPortDirectory();
      final dead = ReceivePort(); // 받기만 하고 답하지 않는다
      final got = <Object?>[];
      dead.listen(got.add);
      ports.register(dead.sendPort, headlessPortName);
      final req = HeadlessRequester(
          ports: ports, timeout: const Duration(milliseconds: 100), lateAckWait: const Duration(milliseconds: 100));
      var direct = 0;
      final sw = Stopwatch()..start();
      expect(await req.setDestination(id('4'), writeDirect: () async => direct++), TourRequestResult.wroteDirectly);
      expect(sw.elapsed, greaterThanOrEqualTo(const Duration(milliseconds: 100)));
      expect(direct, 1);
      expect(got, hasLength(1), reason: '요청은 보냈다');
      expect(req.syncsSent, 0);
      dead.close();
    });

    test('헤드리스가 저장하지 못했다고 답하면(ok=false) 화면이 직접 쓴다', () async {
      final ports = MemoryPortDirectory();
      final rx = HeadlessRequestReceiver(
        onSetDestination: (_) async => throw StateError('저장 실패'),
        onReset: () async => throw StateError('저장 실패'),
        onSync: () async {},
        ports: ports,
      )..start();
      final req = HeadlessRequester(ports: ports);
      var direct = 0;
      expect(await req.setDestination(id('4'), writeDirect: () async => direct++), TourRequestResult.wroteDirectly);
      expect(await req.resetShown(writeDirect: () async => direct++), TourRequestResult.wroteDirectly);
      expect(direct, 2);
      rx.stop();
    });

    test('직접 쓰기도 실패하면 예외를 부른 쪽에 넘긴다 (AppState가 안내한다)', () async {
      final req = HeadlessRequester(ports: MemoryPortDirectory());
      await expectLater(
          req.setDestination(id('4'), writeDirect: () async => throw StateError('x')), throwsA(isA<StateError>()));
    });

    test('직접 쓰는 사이 헤드리스가 새로 떴으면 그쪽에도 같은 요청을 보낸다', () async {
      final ports = MemoryPortDirectory();
      final fresh = ReceivePort();
      final got = <Object?>[];
      fresh.listen(got.add);
      final req = HeadlessRequester(ports: ports);
      await req.setDestination(id('4'), writeDirect: () async => ports.register(fresh.sendPort, headlessPortName));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(req.resends, 1);
      expect(got.single, {'type': 'setDestination', 'spotId': id('4')});
      fresh.close();
    });

    test('헤드리스가 위치 서비스 중지를 요청하면 요청 포트를 닫는다 (화면이 답 없는 포트를 기다리지 않게)', () async {
      final ports = MemoryPortDirectory();
      final h = await headless(ports);
      await h.runner.onWake(WakeCause.geofenceExit);
      expect(h.runner.stopRequested, isTrue);
      expect(ports.lookup(headlessPortName), isNull);
    });
  });

  group('늦은 요청이 새 진행을 되돌리지 않는다', () {
    test('목적지: 화면이 직접 쓴 7이 그 사이 헤드리스가 넘긴 목적지를 덮어도 sync로 바로잡는다', () async {
      final at9 = firstShow(samples, '9');
      final ports = MemoryPortDirectory();
      final h = await headless(ports);
      await h.feed(samples.take(at9));
      // 9를 표시한 위치의 표시 기록 저장을 붙잡아 헤드리스를 멈춘다.
      final hold = Completer<void>();
      var held = false;
      h.kv.gate = (key) {
        if (key != LocalStore.keyLastShown || held) return null;
        held = true;
        return hold.future;
      };
      final loc = h.runner.onLocation(samples[at9]);
      await waitFor(() => held);

      final advanced = Completer<void>();
      String? afterDirect;
      final req = HeadlessRequester(
          ports: ports, timeout: const Duration(milliseconds: 100), lateAckWait: const Duration(seconds: 5));
      final pending = req.setDestination(id('7'), writeDirect: () async {
        // 화면의 쓰기가 늦게 닿는다: 헤드리스가 7을 표시하고 넘긴 뒤.
        await advanced.future;
        await h.store.saveDestination(id('7'));
        afterDirect = await h.store.loadDestination();
      });
      await Future<void>.delayed(const Duration(milliseconds: 20)); // 요청이 헤드리스 줄에 선다 (9 위치 뒤)
      final rest = [for (final s in samples.skip(at9 + 1)) h.runner.onLocation(s)];
      await Future<void>.delayed(const Duration(milliseconds: 150)); // 화면 기다림이 끝났다
      hold.complete();
      await loc;
      await Future.wait(rest);
      advanced.complete();
      expect(await pending, TourRequestResult.wroteDirectly);
      await waitFor(() => req.syncsSent == 1);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final ref = refJudge();
      for (final s in samples.take(at9 + 1)) {
        ref.update(s);
      }
      ref.destinationSpotId = id('7');
      for (final s in samples.skip(at9 + 1)) {
        ref.update(s);
      }
      expect(ref.destinationSpotId, isNot(id('7')), reason: '전제: 7을 표시하고 넘겼다');
      expect(afterDirect, id('7'), reason: '전제: 직접 쓰기가 잠깐 되돌렸다');
      expect(await h.store.loadDestination(), ref.destinationSpotId, reason: 'sync 뒤에는 헤드리스가 넘긴 목적지');
    });

    test('초기화: 화면이 직접 쓴 빈 기록이 그 사이 새로 표시한 기록을 지워도 sync로 되살리고, 지운 9·8은 남지 않는다', () async {
      final at8 = firstShow(samples, '8');
      final ports = MemoryPortDirectory();
      final h = await headless(ports);
      await h.feed(samples.take(at8));
      final hold = Completer<void>();
      var held = false;
      h.kv.gate = (key) {
        if (key != LocalStore.keyLastShown || held) return null;
        held = true;
        return hold.future;
      };
      final loc = h.runner.onLocation(samples[at8]);
      await waitFor(() => held);

      final advanced = Completer<void>();
      Map<String, DateTime>? afterDirect;
      final req = HeadlessRequester(
          ports: ports, timeout: const Duration(milliseconds: 100), lateAckWait: const Duration(seconds: 5));
      final pending = req.resetShown(writeDirect: () async {
        await advanced.future;
        await h.store.saveLastShown(const {});
        afterDirect = await h.store.loadLastShown();
      });
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final rest = [for (final s in samples.skip(at8 + 1)) h.runner.onLocation(s)];
      await Future<void>.delayed(const Duration(milliseconds: 150));
      hold.complete();
      await loc;
      await Future.wait(rest);
      advanced.complete();
      expect(await pending, TourRequestResult.wroteDirectly);
      await waitFor(() => req.syncsSent == 1);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(afterDirect, isEmpty, reason: '전제: 직접 쓰기가 새 기록까지 지웠다');
      final stored = await h.store.loadLastShown();
      expect(stored.keys, isNot(contains(id('9'))));
      expect(stored.values.every((t) => t.millisecondsSinceEpoch > ms(samples[at8].t)), isTrue,
          reason: '요청보다 먼저 처리한 위치(9, 8 표시)의 기록은 되살아나지 않는다');
      expect(stored.keys.map(codeOf).toSet(), containsAll(['7', '6-1', '5', '6-2', '4']),
          reason: 'sync가 초기화 뒤 표시를 되살린다');
    });
  });

  group('초기화 기준은 헤드리스가 요청을 처리하는 순간', () {
    test('같은 줄에서 요청보다 먼저 처리한 위치의 표시는 지우고, 뒤에 처리한 위치의 표시는 남긴다', () async {
      final at8 = firstShow(samples, '8');
      final ports = MemoryPortDirectory();
      final h = await headless(ports);
      await h.feed(samples.take(at8));
      // 줄 순서: 8을 표시하는 위치 → 초기화 → 나머지 위치. 위치 시각과 기기 시계는 쓰지 않는다.
      final first = h.runner.onLocation(samples[at8]);
      final reset = h.runner.resetShownFromUser();
      final rest = [for (final s in samples.skip(at8 + 1)) h.runner.onLocation(s)];
      await first;
      await reset;
      await Future.wait(rest);
      final stored = await h.store.loadLastShown();
      expect(stored.keys, isNot(contains(id('9'))));
      expect(stored.values.every((t) => t.millisecondsSinceEpoch > ms(samples[at8].t)), isTrue,
          reason: '초기화 전에 처리한 표시(9, 8)는 남지 않는다');
      expect(stored.keys.map(codeOf).toSet(), containsAll(['7', '6-1', '5', '6-2', '4']),
          reason: '초기화 뒤에 처리한 표시는 남는다');
    });

    test('ack 없음: 화면이 직접 지운 뒤 헤드리스가 다시 떠도 지운 기록이 되살아나지 않고, 그 뒤 표시는 남는다', () async {
      final at8 = firstShow(samples, '8');
      final ports = MemoryPortDirectory();
      final h1 = await headless(ports);
      await h1.feed(samples.take(at8 + 1));
      expect((await h1.store.loadLastShown()).keys.map(codeOf).toSet(), {'9', '8'});
      // 헤드리스가 죽었는데 포트 이름은 남았다 (받기만 하고 답하지 않는다).
      h1.stop();
      final dead = ReceivePort();
      dead.listen((_) {});
      ports.register(dead.sendPort, headlessPortName);
      final req = HeadlessRequester(
          ports: ports, timeout: const Duration(milliseconds: 100), lateAckWait: const Duration(milliseconds: 100));
      expect(await req.resetShown(writeDirect: () => h1.store.saveLastShown(const {})), TourRequestResult.wroteDirectly);
      expect(await h1.store.loadLastShown(), isEmpty);

      // OS가 다시 깨워 새 헤드리스가 뜬다: 저장소(직접 지운 값)에서 시작한다.
      final h2 = await headless(ports, reuse: h1.kv);
      await h2.feed(samples.skip(at8 + 1));
      final stored = await h2.store.loadLastShown();
      expect(stored.keys, isNot(contains(id('9'))));
      expect(stored.values.every((t) => t.millisecondsSinceEpoch > ms(samples[at8].t)), isTrue);
      expect(stored.keys.map(codeOf).toSet(), containsAll(['7', '6-1', '5', '6-2', '4']));
      expect(req.syncsSent, 0);
      dead.close();
    });
  });
}
