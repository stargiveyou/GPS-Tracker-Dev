// 음성 안내의 Android 오디오 포커스 (M4 C4 후속, 리더 승인 2026-12-14).
//   - flutter_tts speak(focus: false). 포커스는 우리 채널(SpeechAudioFocus.kt)로 잡고 돌려준다.
//   - 줄 한 묶음에 한 번 잡고, 줄이 빌 때 한 번 돌려준다 (문장 사이에 내비 소리가 출렁이지 않게).
//   - 오류·시간 초과·멈춤에서도 반드시 돌려준다. 거절되면(통화 중 등) 그 문장은 버리고 디버그 기록에 남긴다.
//   - 채널은 판정 엔진에만 붙이고, TourLocationService.onDestroy가 한 번 더 돌려준다 (멱등).
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:proximity_guide/background/background_main.dart';
import 'package:proximity_guide/background/channels.dart';
import 'package:proximity_guide/background/speech.dart';
import 'package:proximity_guide/background/ui_bridge.dart' show MemoryPortDirectory;
import 'package:proximity_guide/background/wake_log.dart';
import 'package:proximity_guide/data/local_store.dart';

import '../judge/judge_test.dart' show inOrderDrive;
import '../judge/synth.dart';
import 'background_test.dart' show channel;
import 'boot_reregister_test.dart' show src;
import 'speech_test.dart' show FakeEngine, fakeNotifier;

/// 잡기·돌려주기를 [log]에 남긴다. [results]: 잡기마다 돌려줄 값 (bool, 또는 던질 예외). 다 쓰면 true.
class FakeFocus implements SpeechFocus {
  FakeFocus({List<Object>? results, List<String>? log}) : results = results ?? [], log = log ?? [];
  final List<Object> results;
  final List<String> log;
  var held = false;

  /// 지금 잡혀 있는 수와 그 최대값 (포커스는 한 번에 하나만 잡혀야 한다).
  var holding = 0;
  var maxHolding = 0;

  /// 있으면 돌려주기가 이것이 끝날 때까지 걸린다 (채널을 오가는 시간).
  Completer<void>? releaseGate;
  var releaseStarted = false;
  void Function()? _onLost;

  @override
  Future<bool> acquire() async {
    log.add('acquire');
    final r = results.isEmpty ? true : results.removeAt(0);
    if (r is! bool) throw r;
    if (r) {
      held = true;
      holding++;
      if (holding > maxHolding) maxHolding = holding;
    }
    return r;
  }

  @override
  Future<void> release() async {
    log.add('release');
    releaseStarted = true;
    final g = releaseGate;
    if (g != null) await g.future;
    if (held) holding--;
    held = false;
  }

  @override
  void listen(void Function() onLost) => _onLost = onLost;

  /// 네이티브 흉내: 통화 등으로 포커스를 잃음 (AUDIOFOCUS_LOSS·LOSS_TRANSIENT). 네이티브가 먼저 돌려주고 알린다.
  void lose() {
    if (!held) return;
    log.add('lost');
    held = false;
    holding--;
    _onLost?.call();
  }

  int get acquires => log.where((e) => e == 'acquire').length;
  int get releases => log.where((e) => e == 'release').length;
}

/// 읽은 문구를 [log]에 'say:문구'로 남기는 엔진. [hangOn]은 끝나지 않는다.
class LoggingEngine implements SpeechEngine {
  LoggingEngine(this.log, {this.failOn, this.hangOn, this.initResult = SpeechStatus.ready});
  final List<String> log;
  final String? failOn;
  final String? hangOn;
  final SpeechStatus initResult;
  Completer<void>? hold;
  var stops = 0;

  @override
  Future<SpeechStatus> init() async => initResult;

  Completer<void>? _cut;

  @override
  Future<void> speakOne(String text) async {
    if (text == hangOn) return Completer<void>().future;
    if (text == failOn) throw const SpeechNotSpoken('error_callback');
    final cut = _cut = Completer<void>();
    final h = hold;
    if (h != null) await Future.any([h.future, cut.future]);
    // stop()이 읽던 문구를 끊으면 플러그인은 0을 돌려준다 (FlutterTtsEngine은 읽지 못한 것으로 던진다).
    if (cut.isCompleted) throw const SpeechNotSpoken('result_0');
    log.add('say:$text');
  }

  @override
  Future<void> stop() async {
    stops++;
    log.add('engine.stop');
    final c = _cut;
    if (c != null && !c.isCompleted) c.complete();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('잡기와 돌려주기가 짝이 맞는다', () {
    test('줄이 이어지면 한 번 잡고, 줄이 빌 때 한 번 돌려준다', () async {
      final log = <String>[];
      final f = FakeFocus(log: log);
      final e = LoggingEngine(log)..hold = Completer<void>();
      final q = SpeechQueue(engine: e, focus: f);
      await q.speak('A');
      await q.speak('B');
      await q.speak('C');
      e.hold!.complete();
      await q.idle;
      expect(log, ['acquire', 'say:A', 'say:B', 'say:C', 'release']);
      expect(f.held, isFalse);
    });

    test('줄이 비었다가 다시 오면 묶음마다 잡고 돌려준다', () async {
      final log = <String>[];
      final f = FakeFocus(log: log);
      final q = SpeechQueue(engine: LoggingEngine(log), focus: f);
      await q.speak('A');
      await q.idle;
      await q.speak('B');
      await q.idle;
      expect(log, ['acquire', 'say:A', 'release', 'acquire', 'say:B', 'release']);
    });

    test('읽기 오류: 엔진을 멈추고 다음 문장을 읽은 뒤 한 번 돌려준다', () async {
      final log = <String>[];
      final f = FakeFocus(log: log);
      final q = SpeechQueue(
        engine: LoggingEngine(log, failOn: 'B'),
        focus: f,
      );
      await q.speak('A');
      await q.speak('B');
      await q.speak('C');
      await q.idle;
      expect(log, ['acquire', 'say:A', 'engine.stop', 'say:C', 'release']);
    });

    test('마지막 문장이 오류여도 돌려준다', () async {
      final log = <String>[];
      final f = FakeFocus(log: log);
      final q = SpeechQueue(
        engine: LoggingEngine(log, failOn: 'A'),
        focus: f,
      );
      await q.speak('A');
      await q.idle;
      expect(log, ['acquire', 'engine.stop', 'release']);
      expect(f.held, isFalse);
    });

    test('시간 초과: 엔진을 멈추고 돌려준다', () async {
      final log = <String>[];
      final f = FakeFocus(log: log);
      final q = SpeechQueue(
        engine: LoggingEngine(log, hangOn: 'A'),
        focus: f,
        utteranceTimeout: const Duration(milliseconds: 30),
      );
      await q.speak('A');
      await q.idle;
      expect(log, ['acquire', 'engine.stop', 'release']);
    });

    test('멈춤(헤드리스 중지): 읽는 중에 멈추면 바로 돌려주고, 줄이 끝날 때 두 번 돌려주지 않는다', () async {
      final log = <String>[];
      final f = FakeFocus(log: log);
      final q = SpeechQueue(
        engine: LoggingEngine(log, hangOn: 'A'),
        focus: f,
        utteranceTimeout: const Duration(milliseconds: 200),
      );
      await q.speak('A');
      await q.speak('B');
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await q.stop();
      expect(f.held, isFalse, reason: 'stop()이 돌아온 때 이미 돌려줬다');
      await q.idle;
      expect(log, ['acquire', 'engine.stop', 'release']);
    });

    test('돌려주기를 기다리는 중에 들어온 문장도 바로 읽는다 (포커스는 한 번에 하나)', () async {
      final log = <String>[];
      final f = FakeFocus(log: log)..releaseGate = Completer<void>();
      final q = SpeechQueue(engine: LoggingEngine(log), focus: f);
      await q.speak('A');
      while (!f.releaseStarted) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      await q.speak('B'); // A 묶음의 돌려주기가 끝나기 전
      f.releaseGate!.complete();
      await q.idle;
      expect(q.spoken, ['A', 'B']);
      expect(q.pending, 0, reason: 'B가 줄에 갇히지 않는다');
      expect(log, ['acquire', 'say:A', 'release', 'acquire', 'say:B', 'release']);
      expect(f.maxHolding, 1, reason: '돌려주기가 끝난 뒤 다시 잡는다');
      expect(f.held, isFalse);
    });

    test('멈춤: 포커스를 잡은 적이 없으면 돌려주지 않는다', () async {
      final f = FakeFocus();
      final q = SpeechQueue(engine: LoggingEngine([]), focus: f);
      await q.stop();
      expect(f.log, isEmpty);
    });

    test('거절(통화 중 등): 그 문장은 버리고 기록에 남기며, 다음 문장은 다시 요청한다', () async {
      final log = <String>[];
      final notes = <String>[];
      final f = FakeFocus(log: log, results: [false, true]);
      final q = SpeechQueue(engine: LoggingEngine(log), focus: f, onFocusIssue: notes.add);
      await q.speak('A');
      await q.speak('B');
      await q.idle;
      expect(log, ['acquire', 'acquire', 'say:B', 'release']);
      expect(q.focusDenied, 1);
      expect(q.spoken, ['B']);
      expect(notes, ['focus_denied']);
    });

    test('계속 거절되면 아무것도 읽지 않고, 잡은 것이 없으니 돌려주지도 않는다', () async {
      final log = <String>[];
      final f = FakeFocus(log: log, results: [false, false]);
      final q = SpeechQueue(engine: LoggingEngine(log), focus: f);
      await q.speak('A');
      await q.speak('B');
      await q.idle;
      expect(log, ['acquire', 'acquire']);
      expect(q.spoken, isEmpty);
    });

    test('채널 오류: 포커스 없이 읽고, 잡혔을 수 있으니 끝에 돌려준다', () async {
      final log = <String>[];
      final notes = <String>[];
      final f = FakeFocus(
        log: log,
        results: [PlatformException(code: 'x')],
      );
      final q = SpeechQueue(engine: LoggingEngine(log), focus: f, onFocusIssue: notes.add);
      await q.speak('A');
      await q.idle;
      expect(log, ['acquire', 'say:A', 'release']);
      expect(notes, ['focus_error']);
    });

    test('엔진을 준비하지 못하면 포커스를 잡지 않는다', () async {
      final f = FakeFocus();
      final q = SpeechQueue(
        engine: LoggingEngine([], initResult: SpeechStatus.noKorean),
        focus: f,
      );
      await q.speak('A');
      await q.idle;
      expect(f.log, isEmpty);
    });
  });

  group('읽는 중 포커스를 잃으면 (통화 등, 리더 결정 2026-12-14)', () {
    test('지금 문장을 멈추고 남은 줄을 버리며, 돌려준 것으로 정리하고 기록한다', () async {
      final log = <String>[];
      final notes = <String>[];
      final f = FakeFocus(log: log);
      final e = LoggingEngine(log)..hold = Completer<void>();
      final q = SpeechQueue(engine: e, focus: f, onFocusIssue: notes.add);
      await q.speak('A');
      await q.speak('B');
      await q.speak('C');
      await Future<void>.delayed(const Duration(milliseconds: 5));
      f.lose();
      await q.idle;
      expect(q.spoken, isEmpty, reason: 'A는 끊기고 B·C는 버린다');
      expect(q.pending, 0);
      expect(q.focusLost, 1);
      expect(notes, ['focus_lost']);
      expect(log.first, 'acquire');
      expect(log.where((x) => x == 'release'), isEmpty, reason: '네이티브가 이미 돌려줬다 (Dart가 또 돌려줄 것이 없다)');
      expect(log, contains('engine.stop'));
      expect(f.held, isFalse);
      expect(f.maxHolding, 1);
    });

    test('통화가 끝난 뒤에도 버린 문장은 다시 읽지 않고, 다음 문장은 새로 잡고 돌려준다', () async {
      final log = <String>[];
      final f = FakeFocus(log: log);
      final e = LoggingEngine(log)..hold = Completer<void>();
      final q = SpeechQueue(engine: e, focus: f);
      await q.speak('A');
      await q.speak('B');
      await Future<void>.delayed(const Duration(milliseconds: 5));
      f.lose();
      await q.idle;
      e.hold = null;
      await q.speak('D');
      await q.idle;
      expect(q.spoken, ['D']);
      expect(f.acquires, 2);
      expect(f.releases, 1, reason: '두 번째 묶음만 Dart가 돌려준다 (첫 묶음은 잃을 때 네이티브가 돌려줌)');
      expect(f.held, isFalse);
    });

    test('잡고 있지 않을 때 온 늦은 알림은 무시한다', () async {
      final log = <String>[];
      final notes = <String>[];
      final f = FakeFocus(log: log);
      final q = SpeechQueue(engine: LoggingEngine(log), focus: f, onFocusIssue: notes.add);
      await q.speak('A');
      await q.idle;
      f.held = true; // 네이티브와 어긋난 상황을 만든다
      f.holding = 1;
      f.lose();
      expect(notes, isEmpty);
      expect(q.focusLost, 0);
      expect(log.where((x) => x == 'engine.stop'), isEmpty);
    });

    test('ChannelSpeechFocus: 네이티브 onFocusLost를 받는다', () async {
      const ch = MethodChannel(audioFocusChannelName);
      var lost = 0;
      const ChannelSpeechFocus().listen(() => lost++);
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.handlePlatformMessage(
        ch.name,
        const StandardMethodCodec().encodeMethodCall(const MethodCall('onFocusLost', 'loss_transient')),
        (_) {},
      );
      expect(lost, 1);
      ch.setMethodCallHandler(null);
    });

    test('SpeechAudioFocus.kt: LOSS·LOSS_TRANSIENT만 알리고(CAN_DUCK은 계속 읽음), 먼저 돌려준 뒤 알린다', () {
      final k = src('SpeechAudioFocus.kt');
      // M6 D1: 리스너는 주인(Slot)마다 하나.
      final listener = k.substring(k.indexOf('val listener'), k.indexOf('private val judge'));
      expect(
        listener,
        contains('AudioManager.AUDIOFOCUS_LOSS, AudioManager.AUDIOFOCUS_LOSS_TRANSIENT -> SpeechAudioFocus.onLost(this, change)'),
      );
      expect(listener, isNot(contains('AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK ->')));
      final onLost = k.substring(k.indexOf('private fun onLost'), k.indexOf('fun attach('));
      expect(onLost.indexOf('release(ctx, s.owner)'), lessThan(onLost.indexOf('invokeMethod("onFocusLost"')));
      expect(onLost, contains('if (!release(ctx, s.owner)) return'));
      expect(onLost, contains('s.channel?.invokeMethod'), reason: '잃은 주인의 엔진에만 알린다');
      final svc = src('TourLocationService.kt');
      final onDestroy = svc.substring(svc.indexOf('override fun onDestroy'), svc.indexOf('super.onDestroy()'));
      expect(
        onDestroy.indexOf('SpeechAudioFocus.detach(SpeechAudioFocus.Owner.JUDGE, focusChannel)'),
        lessThan(onDestroy.indexOf('engine?.destroy()')),
      );
    });
  });

  group('Android 채널', () {
    const ch = MethodChannel(audioFocusChannelName);
    tearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, null),
    );

    test('ChannelSpeechFocus: request의 true/false, abandon', () async {
      final calls = <String>[];
      var grant = true;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, (c) async {
        calls.add(c.method);
        return c.method == 'request' ? grant : null;
      });
      const focus = ChannelSpeechFocus();
      expect(await focus.acquire(), isTrue);
      grant = false;
      expect(await focus.acquire(), isFalse);
      await focus.release();
      expect(calls, ['request', 'request', 'abandon']);
    });

    test('startBackground: 거절되면 깨우기 기록에 tts_focus_denied (좌표 없음)', () async {
      final kv = MemoryStore();
      final store = LocalStore(kv);
      await store.saveBundle(exampleBundle);
      await store.saveActiveCourseId(exampleCourse.id);
      await store.saveDestination(exampleCourse.firstSpotId);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (c) async => null,
      );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null),
      );
      final engine = FakeEngine();
      final runner = await startBackground(
        channel: channel,
        kv: kv,
        notifier: fakeNotifier(foreground: false),
        loadRules: () async => rules,
        requestPorts: MemoryPortDirectory(),
        speechEngine: engine,
        speechFocus: FakeFocus(results: List<Object>.filled(20, false, growable: true)),
      );
      for (final s in inOrderDrive(kmh(30))) {
        await runner!.onLocation(s);
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final entries = await WakeLog(kv).load();
      expect(entries.map((e) => e.note), contains('tts_focus_denied'));
      expect(engine.spoken, isEmpty, reason: '거절되면 읽지 않는다');
      expect(kv.values.keys.toSet().difference({...LocalStore.allowedKeys, WakeLog.debugKey}), isEmpty);
      runner!.requests?.stop();
    });
  });

  group('소스 검사', () {
    test('flutter_tts의 포커스는 쓰지 않는다 (speak(focus: false))', () {
      final code = File('lib/background/speech.dart')
          .readAsLinesSync()
          .where((l) => !l.trimLeft().startsWith('//'))
          .join('\n');
      expect(code, contains('_tts.speak(text, focus: false)'));
      expect(code, isNot(contains('focus: true')));
    });

    test('SpeechAudioFocus.kt: MAY_DUCK + 내비 안내 속성, API 26 미만은 옛 API, 돌려주기는 멱등', () {
      final k = src('SpeechAudioFocus.kt');
      expect(k, contains('AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)'));
      expect(k, contains('setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)'));
      expect(k, contains('setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)'));
      expect(k, contains('Build.VERSION.SDK_INT >= Build.VERSION_CODES.O'));
      expect(
        k,
        contains(
          'am.requestAudioFocus(s.listener, AudioManager.STREAM_MUSIC, AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)',
        ),
      );
      expect(k, contains('.setOnAudioFocusChangeListener(s.listener)'), reason: '주인마다 자기 리스너로 요청한다');
      expect(k, contains('== AudioManager.AUDIOFOCUS_REQUEST_GRANTED'));
      final release = k.substring(k.indexOf('fun release('));
      expect(release.indexOf('if (!s.held) return'), lessThan(release.indexOf('abandonAudioFocusRequest')));
      expect(release, contains('am.abandonAudioFocus(s.listener)'));
      expect(k, contains('Channels.AUDIO_FOCUS'));
    });

    test('채널 이름이 Dart와 같다', () {
      expect(src('Channels.kt'), contains('const val AUDIO_FOCUS = "$audioFocusChannelName"'));
    });

    test('iOS: stopTracking이 엔진을 내린 뒤 오디오 세션을 내리고, 새 투어가 시작됐으면 다시 시도하지 않는다', () {
      final swift = File('ios/Runner/AppDelegate.swift').readAsStringSync();
      expect(swift, contains('import AVFoundation'));
      final stop = swift.substring(
        swift.indexOf('func stopTracking()'),
        swift.indexOf('private func deactivateAudioSession'),
      );
      expect(
        stop.indexOf('deactivateAudioSession(generation: engineGeneration)'),
        greaterThan(stop.indexOf('engine?.destroyContext()')),
      );
      final deact = swift.substring(
        swift.indexOf('private func deactivateAudioSession'),
        swift.indexOf('private func startEngine'),
      );
      expect(
        RegExp(r'setActive\(false, options: \.notifyOthersOnDeactivation\)').allMatches(deact),
        hasLength(2),
        reason: '첫 시도와 한 번의 다시 시도',
      );
      expect(deact, contains('asyncAfter(deadline: .now() + audioSessionRetryDelayS)'));
      expect(
        deact.replaceAll(RegExp(r'\s+'), ' '),
        contains('guard let self = self, !self.tracking, self.engineGeneration == generation, '
            '!SpeechAudioSession.shared.bodyActive else { return }'),
      );
      expect(swift, contains('let audioSessionRetryDelayS: TimeInterval = 0.5'));
      expect(deact, isNot(contains('lat')), reason: '로그에 좌표 없음');
    });

    test('판정 엔진에만 붙이고(부팅 엔진 제외), 서비스 onDestroy에서 한 번 더 돌려준다', () {
      final svc = src('TourLocationService.kt');
      final startEngine = svc.substring(svc.indexOf('private fun startEngine'));
      expect(startEngine.indexOf('SpeechAudioFocus.attach('), greaterThan(startEngine.indexOf('registerForJudge(e)')));
      final onDestroy = svc.substring(svc.indexOf('override fun onDestroy'), svc.indexOf('super.onDestroy()'));
      expect(onDestroy, contains('SpeechAudioFocus.release(applicationContext, SpeechAudioFocus.Owner.JUDGE)'));
      expect(onDestroy, isNot(contains('Owner.BODY')), reason: '서비스는 화면의 본문 재생 포커스를 건드리지 않는다');
      expect(startEngine, contains('SpeechAudioFocus.Owner.JUDGE)'));
      expect(onDestroy, contains('focusChannel?.setMethodCallHandler(null)'));
      expect(src('HeadlessTask.kt'), isNot(contains('SpeechAudioFocus')));
      expect(src('BootReceiver.kt'), isNot(contains('SpeechAudioFocus')));
      expect(src('ZoneReregisterJob.kt'), isNot(contains('SpeechAudioFocus')));
    });
  });
}
