// 코스 끄기·바꾸기 뒤의 '본문 듣기' 버튼 (M6 D1 검수 권고 1, 2026-12-17).
// 코스 끄기·바꾸기에서 네이티브는 헤드리스 엔진을 지운다(Android onDestroy, iOS stopTracking). Dart의 stop이 돌지 않아
// 헤드리스 요청 포트 이름이 남는다. 화면은 멈추기 전에 있던 포트를 기억해(AppState.retiredHeadlessPort) 그 포트면 추적하지
// 않는 것으로 본다. 이름은 지우지 않는다: 새 헤드리스의 이름을 지우는 경쟁이 없게.
//
// 화면 위치 채널을 모킹해 네이티브를 흉내 낸다: registerZone(restart)·unregisterZone이 돌고 있던 헤드리스를 지우고
// (이름은 남김), 새 구역 안이면 새 헤드리스가 뜬다(HeadlessRequestReceiver.start와 같이 이름을 바꿔 단다).
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:proximity_guide/app_state.dart';
import 'package:proximity_guide/background/channels.dart';
import 'package:proximity_guide/background/ui_bridge.dart';
import 'package:proximity_guide/config/rules_loader.dart';
import 'package:proximity_guide/data/bundle.dart';
import 'package:proximity_guide/data/local_store.dart';
import 'package:proximity_guide/ui/body_reader.dart';
import 'package:proximity_guide/ui/spot_presenter.dart';

import 'body_reader_test.dart' show FakeBodyEngine;

const channel = MethodChannel(locationChannelName);

/// 홍성 묶음에 코스 하나를 더 붙인다 (코스 바꾸기용).
Bundle twoCourses() {
  final j = jsonDecode(File('test/fixtures/hongseong_bundle.json').readAsStringSync()) as Map<String, dynamic>;
  final groups = (j['groups'] as List).cast<Map<String, dynamic>>();
  final second = jsonDecode(jsonEncode(groups.first)) as Map<String, dynamic>;
  second['id'] = 'course-second';
  second['title'] = '두 번째 코스';
  for (final s in (second['spots'] as List).cast<Map<String, dynamic>>()) {
    s['id'] = '${s['id']}-2';
    s['cluster_key'] = null;
  }
  second['route_legs'] = [];
  j['groups'] = [...groups, second];
  return Bundle.fromJson(j);
}

/// 네이티브 위치 서비스 흉내.
class FakeNative {
  FakeNative(this.ports);
  final PortDirectory ports;

  /// 다음 등록(restart) 때 차가 새 구역 안에 있다 (새 헤드리스가 뜬다).
  bool insideZone = false;

  /// 새 헤드리스가 등록 응답 뒤에 뜬다 (Android: 지오펜스 INITIAL_TRIGGER_ENTER가 나중에 온다).
  bool startLater = false;
  ReceivePort? _engine;
  final _all = <ReceivePort>[];
  final calls = <String>[];

  SendPort? get running => _engine?.sendPort;

  void install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'getPermissionStatus':
          return {'location': 'always', 'precise': true, 'serviceEnabled': true};
        case 'registerZone':
          if ((call.arguments as Map)['restart'] == true) _destroy();
          if (insideZone) {
            if (startLater) {
              Timer.run(startHeadless);
            } else {
              startHeadless();
            }
          }
          return null;
        case 'unregisterZone':
          _destroy();
          return null;
        default:
          return null;
      }
    });
  }

  /// 헤드리스 엔진이 떴다: HeadlessRequestReceiver.start처럼 남은 이름을 지우고 새 포트를 단다.
  void startHeadless() {
    final p = ReceivePort();
    _all.add(p);
    _engine = p;
    ports.remove(headlessPortName);
    ports.register(p.sendPort, headlessPortName);
  }

  /// 네이티브가 엔진을 지운다. Dart의 stop이 돌지 않아 이름은 남는다.
  void _destroy() {
    _engine?.close();
    _engine = null;
  }

  void dispose() {
    for (final p in _all) {
      p.close();
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late MemoryPortDirectory ports;
  late FakeNative native;
  late AppState app;
  late SpotPresenter presenter;
  late int notified;

  setUp(() async {
    ports = MemoryPortDirectory();
    native = FakeNative(ports)..install();
    final store = LocalStore(MemoryStore());
    await store.saveBundle(twoCourses());
    app = AppState(
      store: store,
      sync: null,
      loadRules: loadRules,
      appVersion: '1.0.0',
      platform: MethodChannelLocationPlatform(channel),
      headlessPorts: ports,
    );
    await app.init();
    presenter = SpotPresenter.forApp(app, isForeground: () => true, bodyEngine: FakeBodyEngine());
    notified = 0;
    presenter.addListener(() => notified++);
  });

  tearDown(() {
    presenter.dispose();
    native.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  BodyButtonState button() => presenter.bodyReader!.buttonState('spot');

  test('코스를 끈 뒤 투어 구역 밖에서 다시 켜면 버튼이 바로 켜진다 (남은 이름은 멈춘 헤드리스의 것)', () async {
    native.insideZone = true;
    await app.enableCourse('course-hongseong');
    expect(presenter.tourTracking, isTrue);
    expect(button(), BodyButtonState.driving, reason: '추적 중, 위치 모름');

    await app.disableCourse();
    final stale = ports.lookup(headlessPortName);
    expect(stale, isNotNull, reason: '네이티브가 엔진을 지워 이름이 남았다');
    expect(native.running, isNull);
    expect(presenter.tourTracking, isFalse);

    native.insideZone = false; // 집: 구역 밖이라 새 헤드리스가 뜨지 않는다
    final before = notified;
    await app.enableCourse('course-hongseong');
    expect(app.activeCourseId, 'course-hongseong');
    expect(ports.lookup(headlessPortName), stale, reason: '이름은 지우지 않는다');
    expect(app.retiredHeadlessPort, stale);
    expect(presenter.tourTracking, isFalse);
    expect(button(), BodyButtonState.ready);
    expect(notified, greaterThan(before), reason: '코스가 바뀌면 카드를 다시 그린다');
  });

  test('코스를 바꾸고 새 구역 안이라 새 헤드리스가 뜨면, 새 포트는 남기고 추적 중으로 본다', () async {
    native.insideZone = true;
    await app.enableCourse('course-hongseong');
    final first = ports.lookup(headlessPortName);

    await app.enableCourse('course-second');
    final second = ports.lookup(headlessPortName);
    expect(second, isNotNull);
    expect(second, isNot(first), reason: '새 헤드리스의 포트');
    expect(second, native.running, reason: '새 포트를 지우지 않았다');
    expect(app.retiredHeadlessPort, first);
    expect(presenter.tourTracking, isTrue);
    expect(button(), BodyButtonState.driving);
  });

  test('코스를 바꾼 뒤 새 헤드리스가 늦게 떠도(등록 응답 뒤) 새 포트를 추적 중으로 본다', () async {
    native.insideZone = true;
    await app.enableCourse('course-hongseong');
    final first = ports.lookup(headlessPortName);

    native.startLater = true;
    await app.enableCourse('course-second');
    expect(ports.lookup(headlessPortName), first, reason: '아직 이전 이름');
    expect(presenter.tourTracking, isFalse, reason: '멈춘 헤드리스의 이름');
    await pumpEventQueue();
    final second = ports.lookup(headlessPortName);
    expect(second, native.running);
    expect(second, isNot(first));
    expect(presenter.tourTracking, isTrue);
    expect(button(), BodyButtonState.driving);
  });

  test('코스를 끄기 전부터 헤드리스가 없었으면(구역 밖) 기억할 포트도 없다', () async {
    await app.enableCourse('course-hongseong');
    expect(ports.lookup(headlessPortName), isNull);
    await app.disableCourse();
    expect(app.retiredHeadlessPort, isNull);
  });
}
