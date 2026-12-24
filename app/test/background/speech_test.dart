// 음성 안내(M4 C4)와 '다음 지점 안내'(M4 C5).
//   - 읽을지: 알림 켬 그리고 (앱이 뒤 또는 주행 중). 주행 중 = 화면의 카드 자동 열기와 같은 함수(isDrivingForDisplay).
//   - 한 표시에 한 번, 묶음은 대표 한 번, 등록 문구만. 연달아 오면 차례로, 상한은 켠 코스 지점 수.
//   - TTS가 안 되면 음성 없이 알림만 (판정·알림은 그대로).
//   - 목적지가 넘어가면 시스템 알림 본문 끝에 '다음 목적지: 이름', 음성은 같은 문구 끝에 '다음 목적지는 ○○입니다'.
// [합성] 위치 열은 test/judge/synth.dart로 만든다. Husky 시나리오(docs/scenarios/)를 대신하지 않는다.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:proximity_guide/background/background_main.dart';
import 'package:proximity_guide/background/background_runner.dart';
import 'package:proximity_guide/background/channels.dart';
import 'package:proximity_guide/background/display_rules.dart';
import 'package:proximity_guide/background/notifications.dart';
import 'package:proximity_guide/background/speech.dart';
import 'package:proximity_guide/background/ui_bridge.dart';
import 'package:proximity_guide/background/wake_log.dart';
import 'package:proximity_guide/data/bundle.dart';
import 'package:proximity_guide/data/local_store.dart';
import 'package:proximity_guide/judge/judge.dart';
import 'package:proximity_guide/judge/models.dart';

import '../judge/judge_test.dart' show inOrderDrive;
import '../judge/synth.dart';
import 'background_test.dart' show FakeNotifier, channel;
import 'ui_bridge_test.dart' show Screen, handoffTimeout, settle;

/// 읽은 문구를 남기는 가짜 엔진. [hold]가 있으면 문구마다 그것이 끝날 때까지 읽는 중이다.
class FakeEngine implements SpeechEngine {
  FakeEngine({this.initResult = SpeechStatus.ready, this.initError, this.failOn});
  final SpeechStatus initResult;
  final Object? initError;
  final String? failOn;
  final spoken = <String>[];
  Completer<void>? hold;
  var inits = 0;
  var stops = 0;

  @override
  Future<void> stop() async => stops++;

  @override
  Future<SpeechStatus> init() async {
    inits++;
    if (initError != null) throw initError!;
    return initResult;
  }

  @override
  Future<void> speakOne(String text) async {
    if (text == failOn) throw StateError('읽기 실패');
    final h = hold;
    if (h != null) await h.future;
    spoken.add(text);
  }
}

BundleSpot bspot(String code) => exampleBundle.groups.single.spots.firstWhere((s) => s.code == code);

class Rig {
  Rig(this.kv, this.runner, this.notifier, this.speech, this.engine);
  final MemoryStore kv;
  final BackgroundRunner runner;
  final SpotNotifier notifier;
  final SpeechQueue speech;
  final FakeEngine engine;

  Future<void> feed(Iterable<LocationSample> samples) async {
    for (final s in samples) {
      await runner.onLocation(s);
    }
    await speech.idle;
  }
}

Future<Rig> rig({
  required SpotNotifier notifier,
  AppSettings settings = const AppSettings(),
  FakeEngine? engine,
}) async {
  final kv = MemoryStore();
  final store = LocalStore(kv);
  await store.saveBundle(exampleBundle);
  await store.saveActiveCourseId(exampleCourse.id);
  await store.saveDestination(exampleCourse.firstSpotId);
  await store.saveSettings(settings);
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async => null);
  final e = engine ?? FakeEngine();
  final speech = SpeechQueue(engine: e);
  final runner = BackgroundRunner(
    store: store,
    rules: rules,
    host: MethodChannelBackgroundHost(channel),
    notifier: notifier,
    speech: speech,
  );
  await runner.start();
  return Rig(kv, runner, notifier, speech, e);
}

FakeNotifier fakeNotifier({required bool foreground}) =>
    FakeNotifier()..result = SpotShowResult(appForeground: foreground);

/// 기준 판정기로 본 표시마다 (대표 지점 코드, 넘어간 다음 목적지 코드 또는 null).
List<(String, String?)> referenceShows(List<LocationSample> samples) {
  final events = runJudge(
      JudgeSetup(rules: rules, course: exampleCourse, destinationSpotId: exampleCourse.firstSpotId), samples);
  final out = <(String, String?)>[];
  for (final (i, e) in events.indexed) {
    if (e is! SpotShown) continue;
    final next = i + 1 < events.length ? events[i + 1] : null;
    final adv = next is DestinationChanged && e.spotIds.contains(next.fromSpotId) ? next.toSpotId : null;
    out.add((codeOf(e.spotId)!, adv == null ? null : codeOf(adv)));
  }
  return out;
}

String expectedText(String code, String? nextCode) =>
    BackgroundRunner.spokenText(bspot(code), nextCode == null ? null : bspot(nextCode).name);

List<LocationSample> withoutSpeed(List<LocationSample> s) => [
      for (final x in s)
        LocationSample(t: x.t, lat: x.lat, lng: x.lng, accuracyM: x.accuracyM, headingDeg: x.headingDeg),
    ];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

  group('음성 조건 표 (display_rules.dart)', () {
    // 앞/뒤 × 주행(30km/h, headsUp)/정지(0, toastAndPage)/속도 모름 × 동승자 모드 × 알림 켬/끔
    final speeds = <String, (double?, ShowKind)>{
      '주행': (kmh(30), ShowKind.headsUp),
      '정지': (0, ShowKind.toastAndPage),
      '모름': (null, ShowKind.toastAndPage),
    };
    for (final fg in [true, false]) {
      for (final sp in speeds.entries) {
        for (final passenger in [false, true]) {
          for (final notif in [true, false]) {
            final name = '${fg ? '앞' : '뒤'} ${sp.key} 동승자${passenger ? '켬' : '끔'} 알림${notif ? '켬' : '끔'}';
            test(name, () {
              final driving = isDrivingForDisplay(
                  rules: rules, kind: sp.value.$2, sensorSpeedMps: sp.value.$1, passengerMode: passenger);
              final drivingExpected = !passenger && sp.key != '정지';
              expect(driving, drivingExpected);
              final speak = shouldSpeakSpot(notificationsOn: notif, appForeground: fg, driving: driving);
              // plan.md 268~279: 앞에 있고 주행 중이 아니면 토스트(음성 없음), 아니면 알림 + 음성. 알림 끔이면 음성 없음.
              expect(speak, notif && !(fg && !drivingExpected));
            });
          }
        }
      }
    }

    test('판정 상수가 없거나 판정이 headsUp이면 주행 중으로 본다 (안전한 쪽)', () {
      expect(isDrivingForDisplay(rules: null, kind: ShowKind.toastAndPage, sensorSpeedMps: 0, passengerMode: false),
          isTrue);
      expect(isDrivingForDisplay(rules: rules, kind: ShowKind.headsUp, sensorSpeedMps: 0, passengerMode: false), isTrue);
    });

    test('센서 속도가 숫자가 아니면(NaN) 주행 중으로 본다 (안전한 쪽)', () {
      expect(
          isDrivingForDisplay(
              rules: rules, kind: ShowKind.toastAndPage, sensorSpeedMps: double.nan, passengerMode: false),
          isTrue);
      expect(
          isDrivingForDisplay(rules: rules, kind: ShowKind.toastAndPage, sensorSpeedMps: double.nan, passengerMode: true),
          isFalse,
          reason: '동승자 모드는 그대로');
    });
  });

  group('헤드리스가 표시마다 한 번 정한다', () {
    test('앱이 뒤: 지점마다 한 번(묶음은 대표 한 번), 등록 문구만, 목적지가 넘어가면 다음 목적지를 붙인다', () async {
      final samples = inOrderDrive(kmh(30));
      final r = await rig(notifier: fakeNotifier(foreground: false));
      await r.feed(samples);
      final ref = referenceShows(samples);
      expect(ref.first.$1, '9');
      expect(r.engine.spoken, [for (final (c, n) in ref) expectedText(c, n)]);
      expect(r.engine.spoken, hasLength(6), reason: '묶음(5·6-2)은 한 번');
      for (final sp in exampleBundle.groups.single.spots.where((s) => s.body.trim().isNotEmpty)) {
        expect(r.engine.spoken.any((t) => t.contains(sp.body.trim())), isFalse, reason: '설명 본문은 읽지 않는다');
      }
      expect(r.speech.status, SpeechStatus.ready);
    });

    test('앱이 앞이고 정지(센서 속도 < 주행 기준)면 읽지 않는다', () async {
      final r = await rig(notifier: fakeNotifier(foreground: true));
      await r.feed(inOrderDrive(kmh(5)));
      expect((r.notifier as FakeNotifier).shown, hasLength(6));
      expect(r.engine.spoken, isEmpty);
    });

    test('앱이 앞이어도 주행 중이면 읽고, 다음 목적지도 붙인다 (리더 결정 2026-12-14: 운전자는 길 안내 패널을 볼 수 없다)',
        () async {
      final samples = inOrderDrive(kmh(30));
      final r = await rig(notifier: fakeNotifier(foreground: true));
      await r.feed(samples);
      expect(r.engine.spoken, hasLength(6));
      expect(r.engine.spoken, [for (final (c, n) in referenceShows(samples)) expectedText(c, n)]);
      expect(r.engine.spoken.where((t) => t.contains('다음 목적지는')), isNotEmpty);
    });

    test('앱이 앞이고 센서 속도를 모르면 주행 중으로 보고 읽는다', () async {
      final r = await rig(notifier: fakeNotifier(foreground: true));
      await r.feed(withoutSpeed(inOrderDrive(kmh(5))));
      expect(r.engine.spoken, isNotEmpty);
      expect(r.engine.spoken.length, (r.notifier as FakeNotifier).shown.length);
    });

    test('동승자 모드: 앞이면 주행 중이어도 읽지 않고, 뒤면 읽는다', () async {
      final front = await rig(
          notifier: fakeNotifier(foreground: true), settings: const AppSettings(passengerMode: true));
      await front.feed(inOrderDrive(kmh(30)));
      expect(front.engine.spoken, isEmpty);
      final back = await rig(
          notifier: fakeNotifier(foreground: false), settings: const AppSettings(passengerMode: true));
      await back.feed(inOrderDrive(kmh(30)));
      expect(back.engine.spoken, hasLength(6));
    });

    test('알림을 끄면 음성도 없다 (앞·뒤 모두)', () async {
      for (final fg in [true, false]) {
        final r = await rig(
            notifier: fakeNotifier(foreground: fg), settings: const AppSettings(notifications: false));
        await r.feed(inOrderDrive(kmh(30)));
        expect(r.engine.spoken, isEmpty, reason: fg ? '앞' : '뒤');
        expect(r.engine.inits, 0, reason: '엔진을 깨우지도 않는다');
      }
    });

    test('화면 넘기기(B1)와 함께: 앞·주행이면 토스트 6번 + 음성 6번, 앞·정지면 토스트 6번 + 음성 0번, 알림 0번', () async {
      for (final (speed, voices) in [(kmh(30), 6), (kmh(5), 0)]) {
        final ports = MemoryPortDirectory();
        final inner = FakeNotifier();
        final ui = UiHandoffNotifier(inner: inner, ports: ports, timeout: handoffTimeout);
        final screen = Screen(ports);
        final r = await rig(notifier: ui);
        await r.feed(inOrderDrive(speed));
        await settle();
        expect(screen.toasts, 6);
        expect(inner.shown, isEmpty);
        expect(screen.toasts + screen.fallback + inner.shown.length, 6, reason: '토스트와 알림 중 정확히 하나');
        expect(r.engine.spoken, hasLength(voices));
        screen.presenter.clearToastsForTest();
        screen.dispose();
      }
    });

    test('화면 넘기기(B1)와 함께: 앱이 뒤면 알림 6번 + 음성 6번 (정지여도), 다음 목적지는 알림 본문에만', () async {
      final ports = MemoryPortDirectory();
      final inner = FakeNotifier();
      final ui = UiHandoffNotifier(inner: inner, ports: ports, timeout: handoffTimeout);
      final screen = Screen(ports, foreground: false);
      final samples = inOrderDrive(kmh(5));
      final r = await rig(notifier: ui);
      await r.feed(samples);
      await settle();
      expect(inner.shown, hasLength(6));
      expect(screen.toasts, 0);
      expect(r.engine.spoken, hasLength(6));
      final ref = referenceShows(samples);
      expect(inner.nextDestinations, [for (final (_, n) in ref) n == null ? null : bspot(n).name]);
      screen.dispose();
    });

    test('앞에 있어 화면이 맡은 표시에는 다음 목적지를 붙이지 않는다 (길 안내 패널이 바뀐다)', () async {
      final ports = MemoryPortDirectory();
      final inner = FakeNotifier();
      final ui = UiHandoffNotifier(inner: inner, ports: ports, timeout: handoffTimeout);
      final screen = Screen(ports);
      final r = await rig(notifier: ui);
      await r.feed(inOrderDrive(kmh(5)));
      await settle();
      expect(inner.nextDestinations, isEmpty);
      expect(screen.presenter.toastCount, 6);
      screen.presenter.clearToastsForTest();
      screen.dispose();
    });
  });

  group('다음 지점 안내 (C5)', () {
    test('목적지가 넘어간 표시에만 다음 목적지 이름을 붙이고, 마지막 지점이라 비면 붙이지 않는다', () async {
      final samples = inOrderDrive(kmh(30));
      final n = fakeNotifier(foreground: false);
      final r = await rig(notifier: n);
      await r.feed(samples);
      final ref = referenceShows(samples);
      expect(ref.last.$2, isNull, reason: '전제: 마지막 표시(4) 뒤에는 목적지가 빈다');
      expect(ref.first, ('9', '8'));
      expect(n.nextDestinations, [for (final (_, c) in ref) c == null ? null : bspot(c).name]);
      expect(r.engine.spoken.first, '${expectedText('9', null)}. 다음 목적지는 ${bspot('8').name}입니다.');
      expect(r.engine.spoken.last, expectedText('4', null));
    });

    test('알림 본문: 끝에 한 줄로 붙인다', () {
      expect(spotNotificationBody('문구', '홍주성'), '문구\n다음 목적지: 홍주성');
      expect(spotNotificationBody('', '홍주성'), '다음 목적지: 홍주성');
      expect(spotNotificationBody('문구', null), '문구');
    });

    test('알림을 끄면 다음 목적지 알림도 음성도 없다', () async {
      final n = fakeNotifier(foreground: false);
      final r = await rig(notifier: n, settings: const AppSettings(notifications: false));
      await r.feed(inOrderDrive(kmh(30)));
      expect(n.shown, isEmpty);
      expect(n.notifyFalseCalls, 6);
      expect(r.engine.spoken, isEmpty);
    });
  });

  group('읽는 줄 (SpeechQueue)', () {
    test('연달아 오면 온 순서대로 읽고 앞 문구를 끊지 않으며, 상한을 넘는 새 문구는 버린다', () async {
      final e = FakeEngine()..hold = Completer<void>();
      final q = SpeechQueue(engine: e);
      await q.speak('A', maxQueued: 2);
      await Future<void>.delayed(Duration.zero);
      await q.speak('B', maxQueued: 2);
      await q.speak('C', maxQueued: 2);
      await q.speak('D', maxQueued: 2);
      expect(q.pending, 2, reason: 'A를 읽는 중, B·C가 줄, D는 버림');
      expect(q.dropped, 1);
      expect(e.spoken, isEmpty, reason: 'A를 아직 끝까지 읽지 않았다 (끊지 않는다)');
      e.hold!.complete();
      e.hold = null;
      await q.idle;
      expect(e.spoken, ['A', 'B', 'C']);
    });

    test('헤드리스는 켠 코스 지점 수를 상한으로 넘긴다', () async {
      final e = FakeEngine()..hold = Completer<void>();
      final r = await rig(notifier: fakeNotifier(foreground: false), engine: e);
      final feeding = () async {
        for (final s in inOrderDrive(kmh(30))) {
          await r.runner.onLocation(s);
        }
      }();
      await feeding;
      expect(r.speech.pending, lessThanOrEqualTo(exampleCourse.spots.length));
      e.hold!.complete();
      e.hold = null;
      await r.speech.idle;
      expect(e.spoken, hasLength(6), reason: '지점 수(7)보다 적은 6개는 모두 읽는다');
    });

    test('문구 하나가 실패해도 다음 문구를 읽는다 (실패하면 엔진 상태를 푼다)', () async {
      final e = FakeEngine(failOn: 'B');
      final q = SpeechQueue(engine: e);
      await q.speak('A');
      await q.speak('B');
      await q.speak('C');
      await q.idle;
      expect(e.spoken, ['A', 'C']);
      expect(e.stops, 1, reason: 'B가 실패한 뒤 C 전에 stop()');
    });
  });

  group('TTS가 안 될 때', () {
    for (final (name, engine) in [
      ('한국어 음성 없음', FakeEngine(initResult: SpeechStatus.noKorean)),
      ('엔진 초기화 예외', FakeEngine(initError: StateError('bind 실패'))),
    ]) {
      test('$name: 음성 없이 알림은 그대로, 상태가 디버그 프레임에 실린다', () async {
        final n = fakeNotifier(foreground: false);
        final r = await rig(notifier: n, engine: engine);
        await r.feed(inOrderDrive(kmh(30)));
        expect(n.shown, hasLength(6), reason: '알림은 막지 않는다');
        expect(engine.spoken, isEmpty);
        expect(engine.inits, 1, reason: '한 번만 시도한다');
        expect(r.speech.status, isNot(SpeechStatus.ready));
        final frame = DebugFrame(mode: TrackingMode.high, speech: r.speech.status);
        expect(DebugFrame.fromMap(frame.toMap())!.speech, r.speech.status);
      });
    }

    test('엔진 초기화가 시간 안에 끝나지 않으면 failed', () async {
      final q = SpeechQueue(engine: _HangingEngine(), initTimeout: const Duration(milliseconds: 50));
      await q.speak('A');
      await q.idle;
      expect(q.status, SpeechStatus.failed);
    });

    test('startBackground: 상태가 안 좋으면 깨우기 기록에 tts_<상태>를 남긴다 (좌표 없음)', () async {
      final kv = MemoryStore();
      final store = LocalStore(kv);
      await store.saveBundle(exampleBundle);
      await store.saveActiveCourseId(exampleCourse.id);
      await store.saveDestination(exampleCourse.firstSpotId);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (c) async => null);
      final runner = await startBackground(
        channel: channel,
        kv: kv,
        notifier: fakeNotifier(foreground: false),
        loadRules: () async => rules,
        requestPorts: MemoryPortDirectory(),
        speechEngine: FakeEngine(initResult: SpeechStatus.noKorean),
      );
      for (final s in inOrderDrive(kmh(30))) {
        await runner!.onLocation(s);
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final notes = (await WakeLog(kv).load()).map((e) => e.note).toList();
      expect(notes, contains('tts_noKorean'));
      expect(kv.values.keys.toSet().difference({...LocalStore.allowedKeys, WakeLog.debugKey}), isEmpty);
      expect(LocalStore.allowedKeys, hasLength(8), reason: '새 저장 키 없음');
      runner!.requests?.stop();
    });
  });

  test('저장 키 회귀: 음성·다음 목적지를 거쳐도 정해진 8개 키 밖은 쓰지 않는다', () async {
    final r = await rig(notifier: fakeNotifier(foreground: false));
    await r.feed(inOrderDrive(kmh(30)));
    expect(LocalStore.allowedKeys, hasLength(8));
    expect(r.kv.values.keys.toSet().difference(LocalStore.allowedKeys), isEmpty);
  });
}

class _HangingEngine implements SpeechEngine {
  @override
  Future<SpeechStatus> init() => Completer<SpeechStatus>().future;
  @override
  Future<void> speakOne(String text) async {}
  @override
  Future<void> stop() async {}
}
