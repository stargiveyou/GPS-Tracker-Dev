// 헤드리스 판정 시작 실패 처리 (startBackground = backgroundMain의 본문).
//   알림 초기화·판정 상수 읽기·저장소 읽기 중 하나라도 실패하면 ready를 보내지 않고 stopLocationService를 요청한다.
//   깨진 저장 값(spot_last_shown)은 버리고 시작한다.
// 네이티브 쪽 안전장치(ready 대기 시간, 준비 전 구역 이탈)는 Kotlin/Swift에 있어 여기서 돌릴 수 없다.
// 실기기 확인 절차로 넘긴다 (리더 보고 참고).
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:proximity_guide/background/background_main.dart';
import 'package:proximity_guide/background/channels.dart';
import 'package:proximity_guide/data/local_store.dart';
import 'package:proximity_guide/judge/rules.dart';

import '../judge/synth.dart';
import 'background_test.dart' show FakeNotifier;

const channel = MethodChannel(backgroundChannelName);

class FailingInitNotifier extends FakeNotifier {
  @override
  Future<void> init() async => throw PlatformException(code: 'init', message: 'plugin missing');
}

class Native {
  final calls = <String>[];

  void install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return null;
    });
  }
}

Future<MemoryStore> courseStore() async {
  final kv = MemoryStore();
  final store = LocalStore(kv);
  await store.saveBundle(exampleBundle);
  await store.saveActiveCourseId(exampleCourse.id);
  await store.saveDestination(exampleCourse.firstSpotId);
  return kv;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

  test('정상: 판정을 준비하고 ready를 보낸다. 중지 요청은 없다', () async {
    final native = Native()..install();
    final runner = await startBackground(
      channel: channel,
      kv: await courseStore(),
      notifier: FakeNotifier(),
      loadRules: () async => rules,
    );
    expect(runner, isNotNull);
    expect(runner!.course?.id, exampleCourse.id);
    expect(native.calls, ['ready']);
  });

  test('판정 상수를 읽지 못하면 ready 없이 위치 서비스 중지를 요청한다', () async {
    final native = Native()..install();
    final runner = await startBackground(
      channel: channel,
      kv: await courseStore(),
      notifier: FakeNotifier(),
      loadRules: () async => throw const FormatException('rules.json'),
    );
    expect(runner, isNull);
    expect(native.calls, ['stopLocationService']);
  });

  test('알림 플러그인 초기화가 실패하면 위치 서비스 중지를 요청한다', () async {
    final native = Native()..install();
    final runner = await startBackground(
      channel: channel,
      kv: await courseStore(),
      notifier: FailingInitNotifier(),
      loadRules: () async => rules,
    );
    expect(runner, isNull);
    expect(native.calls, ['stopLocationService']);
  });

  test('저장소 읽기가 실패하면 위치 서비스 중지를 요청한다', () async {
    final native = Native()..install();
    final runner = await startBackground(
      channel: channel,
      kv: _ThrowingStore(),
      notifier: FakeNotifier(),
      loadRules: () async => rules,
    );
    expect(runner, isNull);
    expect(native.calls, ['stopLocationService']);
  });

  test('중지 요청마저 실패해도 예외가 밖으로 나가지 않는다 (네이티브 ready 대기 시간이 멈춘다)', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'gone');
    });
    final runner = await startBackground(
      channel: channel,
      kv: await courseStore(),
      notifier: FakeNotifier(),
      loadRules: () async => rules,
    );
    // ready가 실패해 시작 실패로 처리되고, 중지 요청도 실패하지만 조용히 끝난다.
    expect(runner, isNull);
  });

  test('깨진 spot_last_shown은 버리고 빈 값으로 시작한다', () async {
    final native = Native()..install();
    final kv = await courseStore();
    kv.values[LocalStore.keyLastShown] = '{not json';
    final runner = await startBackground(
      channel: channel,
      kv: kv,
      notifier: FakeNotifier(),
      loadRules: () async => rules,
    );
    expect(runner, isNotNull);
    expect(native.calls, ['ready']);
    expect(kv.values.containsKey(LocalStore.keyLastShown), isFalse);
    expect(await LocalStore(kv).loadLastShown(), isEmpty);
  });

  test('spot_last_shown이 JSON이지만 모양이 틀려도(배열) 버린다', () async {
    final kv = MemoryStore()..values[LocalStore.keyLastShown] = '[1,2,3]';
    expect(await LocalStore(kv).loadLastShown(), isEmpty);
    expect(kv.values.containsKey(LocalStore.keyLastShown), isFalse);
  });

  test('Rules 타입이 그대로 넘어간다 (startBackground가 판정 상수를 바꾸지 않는다)', () async {
    Native().install();
    Rules? seen;
    final runner = await startBackground(
      channel: channel,
      kv: await courseStore(),
      notifier: FakeNotifier(),
      loadRules: () async => seen = rules,
    );
    expect(identical(runner!.rules, seen), isTrue);
  });
}

class _ThrowingStore implements KeyValueStore {
  @override
  Future<String?> getString(String key) async => throw PlatformException(code: 'datastore');
  @override
  Future<void> setString(String key, String value) async => throw PlatformException(code: 'datastore');
  @override
  Future<void> remove(String key) async => throw PlatformException(code: 'datastore');
}
