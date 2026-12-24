// 음성 엔진이 멈추거나 실패했을 때 (M4 C4 후속, reviewer 권고 2~4)와 Android 알림의 '다음 목적지' 줄 (권고 1).
//
// flutter_tts Android 플러그인(FlutterTtsPlugin.kt 4.2.5)의 동작을 메서드 채널 가짜([AndroidTtsModel])로 흉내 내고, 실제
// FlutterTtsEngine과 SpeechQueue를 그 위에서 돌린다. 흉내 낸 동작 (플러그인 소스에서 확인):
//   - speak: awaitSpeakCompletion이면 speaking=true로 두고 끝 신호(onDone)에서 1을 돌려준다. speaking이 true인 채로
//     speak가 오면 바로 0을 돌려준다 (304~309줄). 끝 신호가 오지 않으면 speaking이 true로 남는다.
//   - onError(id, code): speaking=false, 'speak.onError'를 Dart로 보낸다. 기다리던 speak를 끝내지 않는다 (185~199줄).
//   - stop: speaking=false, 기다리던 speak에 0, TextToSpeech.stop() (373~380, 689~693줄).
// 오디오 포커스는 플러그인이 아니라 SpeechAudioFocus 채널이 다룬다 (speak(focus: false), speech_focus_test.dart).
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:proximity_guide/background/background_runner.dart';
import 'package:proximity_guide/background/channels.dart';
import 'package:proximity_guide/background/notifications.dart';
import 'package:proximity_guide/background/speech.dart';
import 'package:proximity_guide/config/speech_policy.dart';
import 'package:proximity_guide/data/local_store.dart';
import 'package:proximity_guide/judge/models.dart';

import '../judge/synth.dart';
import 'background_test.dart' show FakeNotifier, channel;

const ttsChannel = MethodChannel('flutter_tts');

class AndroidTtsModel {
  var speaking = false;
  var stops = 0;
  final audible = <String>[];

  /// 이 문구는 끝 신호가 오지 않는다 (엔진이 멈춤).
  final hangOn = <String>{};

  /// 이 문구는 onError(id, code)로 끝난다.
  final errorOn = <String>{};
  Completer<Object?>? _speakResult;

  Future<Object?> handle(MethodCall c) async {
    switch (c.method) {
      case 'isLanguageAvailable':
        return true;
      case 'speak':
        final args = c.arguments;
        final text = args is Map ? args['text'] as String : args as String;
        if (speaking) return 0;
        speaking = true;
        if (hangOn.remove(text)) return (_speakResult = Completer<Object?>()).future;
        if (errorOn.remove(text)) {
          speaking = false;
          scheduleMicrotask(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
              ttsChannel.name,
              const StandardMethodCodec().encodeMethodCall(const MethodCall('speak.onError', 'Error - -8')),
              (_) {}));
          return (_speakResult = Completer<Object?>()).future;
        }
        audible.add(text);
        speaking = false;
        return 1;
      case 'stop':
        stops++;
        speaking = false;
        _speakResult?.complete(0);
        _speakResult = null;
        return 1;
      default:
        return 1;
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AndroidTtsModel tts;
  setUp(() {
    tts = AndroidTtsModel();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ttsChannel, tts.handle);
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ttsChannel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  SpeechQueue queue({Duration utteranceTimeout = const Duration(milliseconds: 50)}) =>
      SpeechQueue(engine: FlutterTtsEngine(), utteranceTimeout: utteranceTimeout);

  group('권고 2: 끝 신호가 오지 않으면 시간이 넘을 때 stop()으로 엔진 상태를 푼다', () {
    test('멈춘 문구 뒤의 문구가 소리 없이 넘어가지 않고 실제로 읽힌다', () async {
      tts.hangOn.add('A');
      final q = queue();
      await q.speak('A');
      await q.speak('B');
      await q.idle;
      expect(tts.stops, 1, reason: 'A가 시간을 넘긴 뒤 stop()');
      expect(tts.audible, ['B'], reason: 'stop()이 speaking을 풀어 B가 바로 0으로 끝나지 않는다');
      expect(q.spoken, ['B'], reason: 'A는 읽은 것으로 치지 않는다');
    });

    test('stop()이 없으면 생기는 일: speaking이 남은 채 speak는 0, 엔진은 이를 읽지 못한 것으로 본다', () async {
      tts.hangOn.add('A');
      final e = FlutterTtsEngine();
      expect(await e.init(), SpeechStatus.ready);
      unawaited(e.speakOne('A').catchError((Object _) {}));
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await expectLater(e.speakOne('B'), throwsA(isA<SpeechNotSpoken>()));
      expect(tts.audible, isEmpty, reason: '플러그인은 0을 돌려주고 읽지 않았다');
      await e.stop();
      await e.speakOne('C');
      expect(tts.audible, ['C']);
    });
  });

  group('권고 3: 오류 콜백·시간 초과·헤드리스 멈춤에 stop()을 부른다', () {
    test('읽기 오류 콜백: 기다리던 speak가 끝나지 않아도 실패로 끝내고 stop()을 부른 뒤 다음 문구를 읽는다', () async {
      tts.errorOn.add('A');
      final q = queue(utteranceTimeout: const Duration(seconds: 5));
      final sw = Stopwatch()..start();
      await q.speak('A');
      await q.speak('B');
      await q.idle;
      expect(sw.elapsed, lessThan(const Duration(seconds: 2)), reason: '시간 초과를 기다리지 않고 오류 콜백으로 끝난다');
      expect(tts.stops, 1);
      expect(tts.audible, ['B']);
      expect(q.spoken, ['B']);
    });

    test('SpeechQueue.stop: 줄을 비우고 읽는 중인 문구를 멈추며, 그 뒤 문구는 받지 않는다', () async {
      tts.hangOn.add('A');
      final q = queue(utteranceTimeout: const Duration(seconds: 5));
      await q.speak('A');
      await q.speak('B');
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await q.stop();
      await q.idle;
      expect(tts.stops, 1);
      await q.speak('C');
      await q.idle;
      expect(tts.audible, isEmpty, reason: 'B는 버리고 C는 받지 않는다');
    });

    test('SpeechQueue.stop: 엔진을 쓴 적이 없으면 엔진을 건드리지 않는다', () async {
      final q = queue();
      await q.stop();
      expect(tts.stops, 0);
    });

    test('SpeechQueue.stop: 엔진 stop()이 돌아오지 않아도 시간 제한 안에 돌아온다', () async {
      final e = _StuckStopEngine();
      final q = SpeechQueue(engine: e, stopTimeout: const Duration(milliseconds: 30));
      await q.speak('A');
      await q.idle;
      final sw = Stopwatch()..start();
      await q.stop();
      expect(sw.elapsed, lessThan(const Duration(seconds: 1)));
    });

    for (final (name, wake) in [
      ('OS 구역 이탈', WakeCause.geofenceExit),
      ('켠 코스 없이 서비스 재시작', WakeCause.serviceRestart),
    ]) {
      test('헤드리스가 멈출 때($name): 음성을 먼저 멈추고 위치 서비스 중지를 요청한다', () async {
        final order = <String>[];
        final kv = MemoryStore();
        final store = LocalStore(kv);
        if (wake == WakeCause.geofenceExit) {
          await store.saveBundle(exampleBundle);
          await store.saveActiveCourseId(exampleCourse.id);
          await store.saveDestination(exampleCourse.firstSpotId);
        }
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (c) async {
          order.add(c.method);
          return null;
        });
        final runner = BackgroundRunner(
          store: store,
          rules: rules,
          host: MethodChannelBackgroundHost(channel),
          notifier: FakeNotifier(),
          speech: _RecordingSpeech(order),
        );
        await runner.start();
        await runner.onWake(wake);
        expect(runner.stopRequested, isTrue);
        expect(order, containsAllInOrder(['speech.stop', 'stopLocationService']));
      });
    }
  });

  group('권고 4: 엔진 초기화가 failed면 정한 시간 뒤 한 번만 다시 준비한다', () {
    test('부팅 직후 연결이 늦은 경우: 기다리는 동안 온 문구는 버리고, 시간이 지난 뒤 다시 준비해 읽는다', () async {
      var now = DateTime.utc(2026, 12, 14, 9);
      final e = _SequenceEngine([null, SpeechStatus.ready]);
      final statuses = <SpeechStatus>[];
      final q = SpeechQueue(engine: e, now: () => now, onStatus: statuses.add);
      await q.speak('A');
      await q.idle;
      expect(q.status, SpeechStatus.failed);
      now = now.add(SpeechPolicy.initRetryDelay - const Duration(seconds: 1));
      await q.speak('B');
      await q.idle;
      expect(e.inits, 1, reason: '아직 기다리는 중');
      now = now.add(const Duration(seconds: 1));
      await q.speak('C');
      await q.idle;
      expect(e.inits, 2);
      expect(q.status, SpeechStatus.ready);
      expect(e.spoken, ['C'], reason: 'A·B는 늦게 읽지 않는다');
      expect(statuses, [SpeechStatus.failed, SpeechStatus.ready]);
    });

    test('다시 해도 failed면 더는 하지 않는다 (한 번만)', () async {
      var now = DateTime.utc(2026, 12, 14, 9);
      final e = _SequenceEngine([null, null, SpeechStatus.ready]);
      final q = SpeechQueue(engine: e, now: () => now);
      await q.speak('A');
      await q.idle;
      now = now.add(SpeechPolicy.initRetryDelay);
      await q.speak('B');
      await q.idle;
      now = now.add(SpeechPolicy.initRetryDelay * 10);
      await q.speak('C');
      await q.idle;
      expect(e.inits, 2);
      expect(q.status, SpeechStatus.failed);
      expect(e.spoken, isEmpty);
    });

    test('한국어 음성 없음(noKorean)은 다시 하지 않는다', () async {
      var now = DateTime.utc(2026, 12, 14, 9);
      final e = _SequenceEngine([SpeechStatus.noKorean, SpeechStatus.ready]);
      final q = SpeechQueue(engine: e, now: () => now);
      await q.speak('A');
      await q.idle;
      now = now.add(SpeechPolicy.initRetryDelay * 2);
      await q.speak('B');
      await q.idle;
      expect(e.inits, 1);
      expect(q.status, SpeechStatus.noKorean);
    });

    test('대기 시간은 정책 파일에 있다', () {
      expect(SpeechPolicy.initRetryDelay, greaterThan(Duration.zero));
      expect(SpeechQueue(engine: _SequenceEngine([])).initRetryDelay, SpeechPolicy.initRetryDelay);
      expect(SpeechQueue(engine: _SequenceEngine([])).stopTimeout, SpeechPolicy.stopTimeout);
    });
  });

  group('권고 1: Android 알림의 다음 목적지', () {
    for (final kind in ShowKind.values) {
      test('$kind: 펼치면 본문 전체(BigText), 접힌 상태·헤드업에서도 subText로 다음 목적지가 보인다', () {
        final body = spotNotificationBody('아주 긴 등록 문구가 한 줄을 넘어가는 경우', '홍주성');
        final d = spotNotificationDetails(kind, body: body, nextDestination: '홍주성').android!;
        final style = d.styleInformation;
        expect(style, isA<BigTextStyleInformation>());
        expect((style! as BigTextStyleInformation).bigText, '아주 긴 등록 문구가 한 줄을 넘어가는 경우\n다음 목적지: 홍주성');
        expect(d.subText, '다음: 홍주성');
      });

      test('$kind: 목적지가 넘어가지 않았으면 subText 없음, 본문은 그대로 펼쳐진다', () {
        final d = spotNotificationDetails(kind, body: '문구').android!;
        expect(d.subText, isNull);
        expect((d.styleInformation! as BigTextStyleInformation).bigText, '문구');
      });
    }

    test('본문이 비면 스타일 없음 (채널·중요도는 그대로)', () {
      final d = spotNotificationDetails(ShowKind.headsUp, body: '').android!;
      expect(d.styleInformation, isNull);
      expect(d.importance, Importance.high);
    });
  });
}

class _RecordingSpeech implements SpeechOutput {
  _RecordingSpeech(this.order);
  final List<String> order;
  @override
  Future<void> speak(String text, {int? maxQueued}) async {}
  @override
  Future<void> stop() async => order.add('speech.stop');
  @override
  SpeechStatus get status => SpeechStatus.ready;
}

/// init 결과를 차례로 돌려준다. null이면 던진다 (failed).
class _SequenceEngine implements SpeechEngine {
  _SequenceEngine(this.results);
  final List<SpeechStatus?> results;
  var inits = 0;
  final spoken = <String>[];

  @override
  Future<SpeechStatus> init() async {
    final r = results[inits++];
    if (r == null) throw StateError('TTS 서비스 연결 전');
    return r;
  }

  @override
  Future<void> speakOne(String text) async => spoken.add(text);
  @override
  Future<void> stop() async {}
}

class _StuckStopEngine implements SpeechEngine {
  @override
  Future<SpeechStatus> init() async => SpeechStatus.ready;
  @override
  Future<void> speakOne(String text) async {}
  @override
  Future<void> stop() => Completer<void>().future;
}
