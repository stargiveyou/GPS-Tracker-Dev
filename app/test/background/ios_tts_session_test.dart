// iOS 오디오 세션을 언제 올리는지 (M6 D1 검수 R1·권고 4, 2026-12-17).
// flutter_tts iOS(SwiftFlutterTtsPlugin.swift 4.2.5): setSharedInstance(b) = AVAudioSession.setActive(b),
// setIosAudioCategory = setCategory(세션을 올리지 않음), autoStopSharedSession이면 다 읽은 뒤(didFinish) setActive(false).
// 메서드 채널 가짜([IosTtsModel])로 세션 올림·내림을 세어, 두 엔진(헤드리스 근접 안내, 화면 본문) 모두
//   - init에서 세션을 올리지 않고(읽지 않고 끝나면 아무도 내리지 않는다: 네이티브는 잡지 않은 주인의 abandon을 무시),
//   - 포커스를 잡은 뒤에만 올리고,
//   - 종류(playback, duckOthers)를 정한 뒤에 올리는지 본다 (먼저 올리면 기본 종류 soloAmbient로 올라가 음악이 멈춘다).
// 본문 쪽 세션 내리기는 네이티브(SpeechAudioSession.abandon → deactivateIfIdle)가 하므로 여기서는 '올렸으면 포커스를
// 돌려줬다'로 본다.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:proximity_guide/background/speech.dart';
import 'package:proximity_guide/ui/body_reader.dart';

const ttsChannel = MethodChannel('flutter_tts');

/// flutter_tts iOS 플러그인 흉내. 모든 호출과 포커스 요청을 한 줄([log])에 적는다.
class IosTtsModel {
  final log = <String>[];
  var active = false;
  var ups = 0;
  var downs = 0;
  var autoStop = true;
  var categorySet = false;

  /// 있으면 isLanguageAvailable(init 첫 호출)이 이것이 끝날 때까지 걸린다.
  Completer<void>? initGate;

  /// 참이면 isLanguageAvailable이 끝나지 않는다 (init 시간 초과).
  bool initHangs = false;

  /// 참이면 speak가 stop까지 끝나지 않는다 (읽는 중).
  bool holdSpeak = false;
  Completer<void>? _speaking;

  Future<Object?> handle(MethodCall c) async {
    switch (c.method) {
      case 'isLanguageAvailable':
        if (initHangs) await Completer<void>().future;
        final g = initGate;
        if (g != null) await g.future;
        return true;
      case 'setSharedInstance':
        final on = c.arguments == true;
        log.add(on ? 'up' : 'down');
        if (on) {
          if (!categorySet) log.add('up-before-category');
          ups++;
        } else {
          downs++;
        }
        active = on;
        return 1;
      case 'autoStopSharedSession':
        autoStop = c.arguments == true;
        return 1;
      case 'speak':
        log.add('speak');
        if (holdSpeak) {
          await (_speaking = Completer<void>()).future;
          return 0; // stop으로 끝남 (didCancel: 세션은 그대로)
        }
        await Future<void>.delayed(const Duration(milliseconds: 2));
        if (autoStop && active) {
          log.add('auto-down');
          downs++;
          active = false;
        }
        return 1;
      case 'stop':
        log.add('stop');
        final c = _speaking;
        if (c != null && !c.isCompleted) c.complete();
        return 1;
      default:
        return 1;
    }
  }
}

/// setIosAudioCategory는 Dart 쪽이 dart:io Platform.isIOS를 보고 채널을 부르지 않으므로(테스트 기기는 iOS가 아님)
/// 이 메서드만 가로채 같은 줄에 적는다.
class RecordingTts extends FlutterTts {
  RecordingTts(this.model);
  final IosTtsModel model;
  @override
  Future<dynamic> setIosAudioCategory(IosTextToSpeechAudioCategory category,
      List<IosTextToSpeechAudioCategoryOptions> options,
      [IosTextToSpeechAudioMode mode = IosTextToSpeechAudioMode.defaultMode]) async {
    expect(category, IosTextToSpeechAudioCategory.playback);
    expect(options, contains(IosTextToSpeechAudioCategoryOptions.duckOthers));
    model.log.add('category');
    model.categorySet = true;
  }
}

/// 포커스(네이티브 주인별 중재) 흉내: 요청·돌려주기를 같은 줄에 적는다.
class ModelFocus implements SpeechFocus {
  ModelFocus(this.model, {this.grant = true});
  final IosTtsModel model;
  bool grant;
  @override
  Future<bool> acquire() async {
    model.log.add('acquire');
    return grant;
  }

  @override
  Future<void> release() async => model.log.add('release');
  @override
  void listen(void Function() onLost) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late IosTtsModel tts;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    tts = IosTtsModel();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ttsChannel, tts.handle);
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ttsChannel, null);
  });

  /// 올린 세션은 모두 뒤에 포커스를 돌려줬다 (본문: 네이티브가 그때 내린다).
  void expectUpsReleased() {
    final lastUp = tts.log.lastIndexOf('up');
    if (lastUp < 0) return;
    expect(tts.log.indexOf('release', lastUp), greaterThan(lastUp), reason: '${tts.log}');
  }

  group('화면 본문 엔진 (FlutterTtsEngine.forBody)', () {
    BodyReader reader(ModelFocus focus, {Duration initTimeout = const Duration(seconds: 1)}) => BodyReader(
          engine: FlutterTtsEngine.forBody(RecordingTts(tts)),
          focus: focus,
          isDriving: () => false,
          isForeground: () => true,
          initTimeout: initTimeout,
        );

    test('init에서는 세션을 올리지 않고 종류만 정한다', () async {
      final status = await FlutterTtsEngine.forBody(RecordingTts(tts)).init();
      expect(status, SpeechStatus.ready);
      expect(tts.ups, 0);
      expect(tts.active, isFalse);
      expect(tts.log, contains('category'));
      expect(tts.autoStop, isFalse, reason: '본문은 덩어리마다 세션을 내리지 않는다');
    });

    test('준비 중에 취소하면 세션을 한 번도 올리지 않는다 (R1)', () async {
      tts.initGate = Completer<void>();
      final r = reader(ModelFocus(tts));
      final p = r.play('s1', '본문 하나. 둘.');
      await pumpEventQueue();
      expect(r.buttonState('s1'), BodyButtonState.starting);
      await r.toggle('s1', '본문 하나. 둘.'); // '준비 중 (누르면 취소)'
      tts.initGate!.complete();
      expect(await p, isFalse);
      await pumpEventQueue();
      expect(tts.ups, 0, reason: '${tts.log}');
      expect(tts.active, isFalse);
      expect(tts.log, isNot(contains('acquire')));
    });

    test('준비가 시간을 넘기면 세션을 한 번도 올리지 않는다 (R1)', () async {
      tts.initHangs = true;
      final r = reader(ModelFocus(tts), initTimeout: const Duration(milliseconds: 20));
      expect(await r.play('s1', '본문'), isFalse);
      expect(r.buttonState('s1'), BodyButtonState.failed);
      expect(tts.ups, 0, reason: '${tts.log}');
      expect(tts.active, isFalse);
    });

    test('포커스가 거절되면(근접 안내 중) 세션을 올리지 않는다', () async {
      final r = reader(ModelFocus(tts, grant: false));
      expect(await r.play('s1', '본문'), isFalse);
      expect(tts.ups, 0, reason: '${tts.log}');
      expect(r.buttonState('s1'), BodyButtonState.busy);
    });

    test('들을 때: 종류 → 포커스 → 세션 올림 → 읽기 → 포커스 돌려주기 순서, 올림은 한 번 (권고 4)', () async {
      final r = reader(ModelFocus(tts));
      expect(await r.play('s1', '본문 하나.'), isTrue);
      final l = tts.log;
      expect(l, isNot(contains('up-before-category')));
      expect(l.indexOf('category'), lessThan(l.indexOf('acquire')));
      expect(l.indexOf('acquire'), lessThan(l.indexOf('up')));
      expect(l.indexOf('up'), lessThan(l.indexOf('speak')));
      expect(tts.ups, 1);
      expect(l, isNot(contains('down')), reason: '본문은 세션을 직접 내리지 않는다 (네이티브가 abandon에서 내린다)');
      expectUpsReleased();
    });
  });

  group('헤드리스 근접 안내 엔진 (FlutterTtsEngine)', () {
    SpeechQueue queue(ModelFocus focus, {Duration initTimeout = const Duration(seconds: 1)}) => SpeechQueue(
          engine: FlutterTtsEngine(RecordingTts(tts)),
          focus: focus,
          initTimeout: initTimeout,
        );

    test('init에서는 세션을 올리지 않고 종류만 정한다', () async {
      expect(await FlutterTtsEngine(RecordingTts(tts)).init(), SpeechStatus.ready);
      expect(tts.ups, 0);
      expect(tts.log, contains('category'));
      expect(tts.autoStop, isTrue);
    });

    test('읽을 때: 종류 → 포커스 → 세션 올림 → 읽기, 다 읽으면 내려가 있다 (권고 4)', () async {
      final q = queue(ModelFocus(tts));
      await q.speak('근접 안내');
      await q.idle;
      final l = tts.log;
      expect(l, isNot(contains('up-before-category')));
      expect(l.indexOf('category'), lessThan(l.indexOf('acquire')));
      expect(l.indexOf('acquire'), lessThan(l.indexOf('up')));
      expect(l.indexOf('up'), lessThan(l.indexOf('speak')));
      expect(tts.active, isFalse);
      expect(tts.ups, tts.downs);
      expectUpsReleased();
    });

    test('준비 중에 멈추면(구역 이탈) 세션을 한 번도 올리지 않는다 (R1과 같은 경우)', () async {
      tts.initGate = Completer<void>();
      final q = queue(ModelFocus(tts));
      await q.speak('근접 안내');
      await pumpEventQueue();
      await q.stop();
      tts.initGate!.complete();
      await q.idle;
      expect(tts.ups, 0, reason: '${tts.log}');
      expect(tts.active, isFalse);
    });

    test('준비가 시간을 넘기면 세션을 한 번도 올리지 않는다', () async {
      tts.initHangs = true;
      final q = queue(ModelFocus(tts), initTimeout: const Duration(milliseconds: 20));
      await q.speak('근접 안내');
      await q.idle;
      expect(q.status, SpeechStatus.failed);
      expect(tts.ups, 0, reason: '${tts.log}');
      expect(tts.active, isFalse);
    });

    test('포커스가 거절되면 세션을 올리지 않는다', () async {
      final q = queue(ModelFocus(tts, grant: false));
      await q.speak('근접 안내');
      await q.idle;
      expect(q.focusDenied, 1);
      expect(tts.ups, 0, reason: '${tts.log}');
    });

    test('읽는 중에 멈추면(구역 이탈) 세션을 내린다 (올림·내림 짝)', () async {
      tts.holdSpeak = true; // 끝 신호(didFinish)의 내림이 오지 않는다
      final q = queue(ModelFocus(tts));
      await q.speak('근접 안내');
      await pumpEventQueue();
      expect(tts.active, isTrue);
      await q.stop();
      await q.idle;
      expect(tts.active, isFalse, reason: '${tts.log}');
      expect(tts.ups, tts.downs);
      expectUpsReleased();
    });
  });
}
