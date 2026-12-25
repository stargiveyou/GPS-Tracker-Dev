// 헤드리스 판정 쪽 시험. 네이티브 채널을 모킹한다:
//   네이티브 → Dart: handlePlatformMessage로 onWake/onLocation을 보낸다 (실제 채널 코덱을 거친다).
//   Dart → 네이티브: setMockMethodCallHandler로 stopLocationService, registerZone 호출을 받는다.
// 알림은 가짜 SpotNotifier로 받는다 (flutter_local_notifications를 부르는 실제 구현은 notifications_test.dart).
//
// [합성] 위치 열은 test/judge/synth.dart로 만든다. Husky 시나리오(docs/scenarios/)를 대신하지 않는다.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:proximity_guide/background/background_main.dart';
import 'package:proximity_guide/background/background_runner.dart';
import 'package:proximity_guide/background/channels.dart';
import 'package:proximity_guide/background/notifications.dart';
import 'package:proximity_guide/background/tour_zone.dart';
import 'package:proximity_guide/background/wake_log.dart';
import 'package:proximity_guide/data/local_store.dart';
import 'package:proximity_guide/judge/models.dart';

import '../judge/judge_test.dart' show inOrderDrive;
import '../judge/synth.dart';

class FakeNotifier implements SpotNotifier {
  final shown = <({String spotId, String title, String body, ShowKind kind})>[];

  /// 띄운 알림마다 다음 목적지 이름 (없으면 null).
  final nextDestinations = <String?>[];

  /// showSpot이 돌려줄 결과 (앱이 앞에 있었는지).
  SpotShowResult result = SpotShowResult.background;

  /// 띄운 알림마다 진동 설정.
  final vibrations = <bool>[];

  /// notify가 거짓으로 온 호출 수 (띄우는 쪽이 알림 끔을 지키면 0이어야 한다. 아래 shown에는 넣지 않는다).
  var notifyFalseCalls = 0;
  var preciseRequired = 0;
  @override
  Future<void> init() async {}
  @override
  Future<SpotShowResult> showSpot({
    required String spotId,
    required String title,
    required String body,
    required ShowKind kind,
    List<String>? spotIds,
    double? sensorSpeedMps,
    bool notify = true,
    bool vibrate = true,
    String? nextDestination,
  }) async {
    if (!notify) {
      notifyFalseCalls++;
      return result;
    }
    shown.add((spotId: spotId, title: title, body: body, kind: kind));
    vibrations.add(vibrate);
    nextDestinations.add(nextDestination);
    return result;
  }
  @override
  Future<void> showPreciseRequired() async => preciseRequired++;
}

const channel = MethodChannel(backgroundChannelName);
const codec = StandardMethodCodec();

Map<String, Object?> sampleMap(LocationSample s) => {
      't': s.t,
      'lat': s.lat,
      'lng': s.lng,
      'accuracy': s.accuracyM,
      'speed': s.speedMps,
      'heading': s.headingDeg,
      'precise': s.precise,
    };

/// 네이티브가 Dart로 메시지를 보낸 것처럼 한다. Dart 처리가 끝나면 돌아온다.
Future<void> fromNative(String method, [Object? args]) {
  final done = Completer<void>();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
    backgroundChannelName,
    codec.encodeMethodCall(MethodCall(method, args)),
    (_) => done.complete(),
  );
  return done.future;
}

class Harness {
  Harness({bool courseOn = true, bool debugLog = true}) : kv = MemoryStore() {
    store = LocalStore(kv);
    wakeLog = debugLog ? WakeLog(kv) : null;
    _courseOn = courseOn;
  }

  final MemoryStore kv;
  late final LocalStore store;
  late final WakeLog? wakeLog;
  late final bool _courseOn;
  final notifier = FakeNotifier();
  final nativeCalls = <MethodCall>[];
  late BackgroundRunner runner;

  Future<void> setUp() async {
    await store.saveBundle(exampleBundle);
    if (_courseOn) {
      await store.saveActiveCourseId(exampleCourse.id);
      await store.saveDestination(exampleCourse.firstSpotId);
    }
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      nativeCalls.add(call);
      return null;
    });
    runner = BackgroundRunner(
      store: store,
      rules: rules,
      host: MethodChannelBackgroundHost(channel),
      notifier: notifier,
      wakeLog: wakeLog,
      now: () => DateTime.utc(2026, 12, 13, 10),
    );
    await runner.start();
    bindBackgroundChannel(channel, runner);
  }

  Future<void> wake(WakeCause c, {TourZone? zone}) =>
      fromNative('onWake', {'cause': c.wire, if (zone != null) 'zone': zone.toMap()});

  Future<void> feed(Iterable<LocationSample> samples) async {
    for (final s in samples) {
      await fromNative('onLocation', sampleMap(s));
    }
  }

  int get stopCalls => nativeCalls.where((c) => c.method == 'stopLocationService').length;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  group('위치 → Judge → 알림', () {
    test('켠 코스를 순서대로 지나면 지점마다 한 번 알리고, 30km/h는 헤드업이다', () async {
      final h = Harness();
      await h.setUp();
      await h.wake(WakeCause.geofenceEnter);
      await h.feed(inOrderDrive(kmh(30)));

      final codes = [for (final n in h.notifier.shown) codeOf(n.spotId)];
      expect(codes, ['9', '8', '7', '6-1', '5', '4']); // 묶음(6-2·5)은 가까운 지점 하나로 한 번
      expect(h.notifier.shown.every((n) => n.kind == ShowKind.headsUp), isTrue);
      // 알림 문구는 bundle의 지점 이름·요약
      final spot9 = exampleBundle.groups.single.spots.firstWhere((s) => s.code == '9');
      expect(h.notifier.shown.first.title, spot9.name);
      expect(h.notifier.shown.first.body, spot9.summary);
      // 묶음은 '외 n곳'
      expect(h.notifier.shown[4].title, endsWith('외 1곳'));
    });

    test('정지·저속(10km/h 미만)이면 toastAndPage 종류로 알린다 (페이지 자동 열림은 없음)', () async {
      final h = Harness();
      await h.setUp();
      await h.feed((PathBuilder()
            ..startAt('9', dx: -300)
            ..driveToSpot('9', kmh(5)))
          .samples);
      expect(h.notifier.shown.map((n) => n.kind), [ShowKind.toastAndPage]);
    });

    test('코스를 켜지 않았으면 알림도 목적지·표시 시각 저장도 없다', () async {
      final h = Harness(courseOn: false);
      await h.setUp();
      await h.wake(WakeCause.geofenceEnter);
      await h.feed(inOrderDrive(kmh(30)));
      expect(h.notifier.shown, isEmpty);
      expect(await h.store.loadLastShown(), isEmpty);
      expect(await h.store.loadDestination(), isNull);
    });

    test('대략적 위치면 정확한 위치 필요 알림을 한 번 띄운다', () async {
      final h = Harness();
      await h.setUp();
      final s = inOrderDrive(kmh(30)).take(5).map((s) => LocationSample(
            t: s.t,
            lat: s.lat,
            lng: s.lng,
            accuracyM: s.accuracyM,
            speedMps: s.speedMps,
            precise: false,
          ));
      await h.feed(s);
      expect(h.notifier.preciseRequired, 1);
    });
  });

  group('저장', () {
    test('표시하면 spot_last_shown을, 목적지가 넘어가면 nav_destination_spot을 저장한다', () async {
      final h = Harness();
      await h.setUp();
      // 지점 9만 지나간다.
      await h.feed((PathBuilder()
            ..startAt('9', dx: -400)
            ..driveToSpot('9', kmh(30))
            ..driveTo(-400, -100, kmh(30)))
          .samples);
      expect(await h.store.loadDestination(), id('8'));
      final last = await h.store.loadLastShown();
      expect(last.keys, [id('9')]);
    });

    test('저장 키는 정해진 다섯 개뿐이고, 디버그 기록 키(디버그 빌드 예외)만 더해진다', () async {
      final h = Harness();
      await h.setUp();
      await h.wake(WakeCause.geofenceEnter);
      await h.feed(inOrderDrive(kmh(30)));
      expect(h.kv.values.keys.toSet().difference(LocalStore.allowedKeys), {WakeLog.debugKey});

      // 디버그 기록이 없으면(릴리스와 같은 경로) 정해진 키만.
      final r = Harness(debugLog: false);
      await r.setUp();
      await r.wake(WakeCause.geofenceEnter);
      await r.feed(inOrderDrive(kmh(30)));
      expect(LocalStore.allowedKeys.containsAll(r.kv.values.keys), isTrue);
    });
  });

  group('투어 구역 이탈', () {
    final zone = tourZoneForCourse(exampleCourse, rules)!;
    final (cx, cy) = frame.toXY(zone.lat, zone.lng);

    test('구역 안을 본 뒤 구역 밖으로 나가면 네이티브에 위치 서비스 중지를 한 번 요청하고, 그 뒤 위치는 무시한다', () async {
      final h = Harness();
      await h.setUp();
      await h.wake(WakeCause.geofenceEnter, zone: zone);
      await h.feed((PathBuilder()
            ..start(cx, cy)
            ..driveTo(cx, cy + zone.radiusM + 500, kmh(60))
            ..driveTo(cx, cy + zone.radiusM + 1500, kmh(60)))
          .samples);
      expect(h.stopCalls, 1);
      expect(h.runner.stopRequested, isTrue);
    });

    test('지오펜스가 일찍 울려 첫 위치가 구역 밖이어도 안을 보기 전에는 멈추지 않는다', () async {
      final h = Harness();
      await h.setUp();
      await h.wake(WakeCause.geofenceEnter, zone: zone);
      await h.feed((PathBuilder()
            ..start(cx, cy + zone.radiusM + 200)
            ..driveTo(cx, cy + zone.radiusM - 100, kmh(30)))
          .samples);
      expect(h.stopCalls, 0);
    });

    test('OS가 구역 이탈을 알리면 멈추되, 마지막 정확한 위치가 구역 안이면 무시한다', () async {
      final h = Harness();
      await h.setUp();
      await h.wake(WakeCause.geofenceEnter, zone: zone);
      await h.feed((PathBuilder()..start(cx, cy)..stay(3)).samples);
      await h.wake(WakeCause.geofenceExit, zone: zone);
      expect(h.stopCalls, 0);

      final h2 = Harness();
      await h2.setUp();
      await h2.wake(WakeCause.geofenceEnter, zone: zone);
      await h2.wake(WakeCause.geofenceExit, zone: zone);
      expect(h2.stopCalls, 1);
    });

    test('서비스가 다시 만들어졌는데(START_STICKY) 켠 코스가 없으면 바로 멈춘다', () async {
      final h = Harness(courseOn: false);
      await h.setUp();
      await h.wake(WakeCause.serviceRestart);
      expect(h.stopCalls, 1);
      final log = await h.wakeLog!.load();
      expect(log.last.note, 'stop_requested:restart_no_course');
    });

    test('다시 만들어진 서비스는 코스 구역으로 판단하고, 안을 보기 전이라도 첫 정확한 위치가 구역 밖이면 멈춘다', () async {
      final h = Harness();
      await h.setUp();
      await h.wake(WakeCause.serviceRestart); // 구역 정보 없음 → 켠 코스에서 계산한 구역
      expect(h.runner.zone, isNotNull);
      expect(h.stopCalls, 0);
      await h.feed((PathBuilder()
            ..start(cx, cy + zone.radiusM + 200)
            ..stay(2))
          .samples);
      expect(h.stopCalls, 1);
    });

    test('다시 만들어진 서비스가 구역 안이면 계속 판정하고, 나가면 멈춘다', () async {
      final h = Harness();
      await h.setUp();
      await h.wake(WakeCause.serviceRestart);
      await h.feed((PathBuilder()..start(cx, cy)..stay(3)).samples);
      expect(h.stopCalls, 0);
      await h.feed((PathBuilder()
            ..start(cx, cy)
            ..driveTo(cx, cy + zone.radiusM + 500, kmh(60)))
          .samples);
      expect(h.stopCalls, 1);
    });

    test('정확도 컷보다 나쁜 위치로는 이탈을 판단하지 않는다', () async {
      final h = Harness();
      await h.setUp();
      await h.wake(WakeCause.geofenceEnter, zone: zone);
      await h.feed((PathBuilder()..start(cx, cy)..stay(3)).samples);
      final bad = PathBuilder(accuracy: rules.profile(exampleCourse.roadProfile).accuracyCutM + 1)
        ..start(cx, cy + zone.radiusM + 500)
        ..stay(5);
      await h.feed(bad.samples);
      expect(h.stopCalls, 0);
    });
  });

  group('디버그 기록', () {
    test('좌표(lat, lng)가 없다: 정해진 필드만 있고 위치 값이 숫자로도 들어가지 않는다', () async {
      final h = Harness();
      await h.setUp();
      final zone = tourZoneForCourse(exampleCourse, rules)!;
      await h.wake(WakeCause.geofenceEnter, zone: zone);
      final samples = inOrderDrive(kmh(30));
      await h.feed(samples);

      final raw = h.kv.values[WakeLog.debugKey]!;
      final list = jsonDecode(raw) as List;
      expect(list, isNotEmpty);
      const allowedFields = {'at', 'cause', 'acc', 'spd', 'dist', 'precise', 'ev', 'sp', 'note'};
      const allowedSpotFields = {'e', 'c', 'd'};
      final codes = {for (final s in exampleCourse.spots) s.code};
      var spotEvents = 0;
      for (final e in list) {
        expect(allowedFields.containsAll((e as Map).keys), isTrue, reason: '$e');
        for (final sp in (e['sp'] as List? ?? const [])) {
          spotEvents++;
          expect(allowedSpotFields.containsAll((sp as Map).keys), isTrue, reason: '$sp');
          expect(codes.containsAll((sp['c'] as List).cast<String>()), isTrue, reason: '지점 번호만: $sp');
          expect(sp['d'], anyOf(isNull, isA<int>()), reason: '거리는 정수 m: $sp');
        }
      }
      expect(spotEvents, greaterThan(0));
      // 좌표처럼 보이는 소수(2자리 이상)가 어디에도 없다. acc·spd는 소수 1자리다.
      expect(RegExp(r'\d\.\d{2,}').hasMatch(raw), isFalse, reason: raw);
      expect(raw.contains('lat'), isFalse);
      expect(raw.contains('lng'), isFalse);
      // 위경도 값(소수 넷째 자리까지)이 어떤 형태로도 들어가지 않는다. 구역 중심도 마찬가지.
      final coordTexts = {
        for (final s in samples) ...[s.lat.toStringAsFixed(4), s.lng.toStringAsFixed(4)],
        zone.lat.toStringAsFixed(4),
        zone.lng.toStringAsFixed(4),
      };
      for (final c in coordTexts) {
        expect(raw.contains(c), isFalse, reason: '좌표 $c가 기록에 있다');
      }
      // 깨운 원인, 구역 중심까지 거리, 판정 이벤트는 있다.
      final entries = await h.wakeLog!.load();
      expect(entries.first.cause, WakeCause.geofenceEnter);
      expect(entries.any((e) => e.cause == WakeCause.location && e.zoneDistanceM != null), isTrue);
      expect(entries.expand((e) => e.events).any((e) => e.startsWith('SpotShown')), isTrue);
    });

    test('개수 상한을 넘으면 오래된 것부터 버린다', () async {
      final log = WakeLog(MemoryStore());
      for (var i = 0; i < WakeLog.maxEntries + 5; i++) {
        await log.add(WakeLogEntry(at: DateTime.fromMillisecondsSinceEpoch(i * 1000), cause: WakeCause.location));
      }
      final all = await log.load();
      expect(all.length, WakeLog.maxEntries);
      expect(all.first.at, DateTime.fromMillisecondsSinceEpoch(5 * 1000));
    });

    test('디버그 기록 객체는 디버그 빌드에서만 만들어진다 (테스트는 디버그 모드)', () {
      expect(debugWakeLog(MemoryStore()), isNotNull);
    });
  });

  group('부팅 재등록', () {
    test('켠 코스가 있으면 rules.json 규칙으로 계산한 구역을 네이티브에 등록한다', () async {
      final kv = MemoryStore();
      final store = LocalStore(kv);
      await store.saveBundle(exampleBundle);
      await store.saveActiveCourseId(exampleCourse.id);
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      final r = await reregisterZoneAfterBoot(
        store: store,
        rules: rules,
        host: MethodChannelBackgroundHost(channel),
        wakeLog: WakeLog(kv),
      );
      final expected = tourZoneForCourse(exampleCourse, rules)!;
      expect(calls.single.method, 'registerZone');
      final args = calls.single.arguments as Map;
      expect(args['lat'], expected.lat);
      expect(args['lng'], expected.lng);
      expect(args['radiusM'], expected.radiusM);
      expect(args['restart'], false);
      expect(r.zone, isNotNull);
      expect(r.retry, isFalse);
      final log = await WakeLog(kv).load();
      expect(log.single.cause, WakeCause.boot);
      expect(log.single.note, 'zone_registered');
    });

    test('켠 코스가 없으면 등록하지 않는다', () async {
      final store = LocalStore(MemoryStore());
      await store.saveBundle(exampleBundle);
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      final r = await reregisterZoneAfterBoot(store: store, rules: rules, host: MethodChannelBackgroundHost(channel));
      expect(r.zone, isNull);
      expect(r.retry, isFalse, reason: '할 일이 없으니 다시 시도하지 않는다');
      expect(calls, isEmpty);
    });
  });

  group('투어 구역 계산', () {
    test('지점 범위 중앙, 반경 = 가장 먼 지점 거리 + tour_zone_margin_m', () {
      final z = tourZoneForCourse(exampleCourse, rules)!;
      final lats = exampleCourse.spots.map((s) => s.lat);
      final lngs = exampleCourse.spots.map((s) => s.lng);
      expect(z.lat, closeTo((lats.reduce((a, b) => a < b ? a : b) + lats.reduce((a, b) => a > b ? a : b)) / 2, 1e-12));
      expect(z.lng, closeTo((lngs.reduce((a, b) => a < b ? a : b) + lngs.reduce((a, b) => a > b ? a : b)) / 2, 1e-12));
      final far = exampleCourse.spots.map((s) => z.distanceM(s.lat, s.lng)).reduce((a, b) => a > b ? a : b);
      expect(z.radiusM, closeTo(far + rules.tourZoneMarginM, 1e-6));
      for (final s in exampleCourse.spots) {
        expect(z.contains(s.lat, s.lng), isTrue);
      }
    });
  });

  group('채널 메시지 형식', () {
    test('onLocation: accuracy가 없으면 무한대(정확도 컷에서 빠짐), 음수 속도·방향은 모름', () {
      final s = locationFromMap({'t': 10, 'lat': 36.6, 'lng': 126.6, 'speed': -1, 'heading': -1, 'precise': false})!;
      expect(s.accuracyM, double.infinity);
      expect(s.speedMps, isNull);
      expect(s.headingDeg, isNull);
      expect(s.precise, isFalse);
      expect(locationFromMap({'t': 1}), isNull);
    });

    test('onWake 원인 이름', () {
      expect(WakeCause.values.map((c) => c.wire),
          ['geofence_enter', 'geofence_exit', 'boot', 'app_updated', 'location', 'service_restart']);
    });
  });
}
