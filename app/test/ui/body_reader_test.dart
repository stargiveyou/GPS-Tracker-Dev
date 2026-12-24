// 설명 본문 재생 (M6 D1, lib/ui/body_reader.dart + spot_presenter.dart). 리더 결정 2026-12-14:
//   - 시작은 차가 멈췄을 때만 (isDrivingForDisplay, 동승자 모드면 주행 중에도). 누르는 순간 다시 본다.
//   - 듣는 중 차가 움직여도 멈추지 않는다. 카드 닫기·다른 카드·앱이 뒤로·코스 끄기·새 지점 표시에 멈추고 이어 읽지 않는다.
//   - 근접 안내가 우선이고 헤드리스 음성과 동시에 소리를 내지 않는다.
//   - 한국어 음성이 없거나 초기화가 실패하면 버튼에 이유를 보인다.
// 헤드리스와의 경쟁은 가짜 엔진 두 개와, 네이티브 포커스 규칙(SpeechAudioFocus.kt·SpeechAudioSession)을 흉내 낸
// [FakeArbiter]로 재현한다. 화면 ↔ 헤드리스 메시지는 실제 포트(ui_bridge.dart)를 쓴다.
import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart' show ChangeNotifier;
import 'package:flutter_test/flutter_test.dart';
import 'package:proximity_guide/background/speech.dart';
import 'package:proximity_guide/background/ui_bridge.dart';
import 'package:proximity_guide/config/speech_policy.dart';
import 'package:proximity_guide/data/local_store.dart';
import 'package:proximity_guide/judge/models.dart';
import 'package:proximity_guide/ui/body_reader.dart';
import 'package:proximity_guide/ui/speech_text.dart';
import 'package:proximity_guide/ui/spot_presenter.dart';

import '../background/background_test.dart' show FakeNotifier;
import '../judge/synth.dart';

/// 지금 소리를 내는 쪽들 (겹침 검사). 이름 → 시작 순번.
class Speakers {
  final now = <String>{};
  var maxTogether = 0;
  final events = <String>[];

  void on(String who) {
    now.add(who);
    events.add('+$who');
    if (now.length > maxTogether) maxTogether = now.length;
  }

  void off(String who) {
    if (now.remove(who)) events.add('-$who');
  }
}

/// 화면의 본문 엔진 흉내. speakOne은 [autoFinish]면 다음 이벤트 루프에서, 아니면 [finish]·[stopSpeaking]까지 읽는다.
class FakeBodyEngine implements BodySpeechEngine {
  FakeBodyEngine({this.speakers, this.initResult = SpeechStatus.ready, this.initError, this.autoFinish = true});
  final Speakers? speakers;
  SpeechStatus initResult;
  Object? initError;
  bool autoFinish;
  final log = <String>[];
  var inits = 0;

  /// 있으면 init이 이것이 끝날 때까지 걸린다.
  Completer<void>? initGate;
  Completer<void>? _current;

  bool get speaking => _current != null;

  @override
  Future<SpeechStatus> init() async {
    inits++;
    log.add('init');
    final g = initGate;
    if (g != null) await g.future;
    if (initError != null) throw initError!;
    return initResult;
  }

  @override
  Future<void> activateSession() async => log.add('activate');

  @override
  Future<void> speakOne(String text) async {
    log.add('say:$text');
    final c = _current = Completer<void>();
    speakers?.on('body');
    if (autoFinish) Timer(const Duration(milliseconds: 5), () => _end(c, null));
    await c.future;
  }

  /// 지금 덩어리를 다 읽었다.
  void finish() => _end(_current, null);

  void _end(Completer<void>? c, Object? error) {
    if (c == null || c.isCompleted) return;
    if (identical(_current, c)) _current = null;
    speakers?.off('body');
    error == null ? c.complete() : c.completeError(error);
  }

  @override
  Future<void> stopSpeaking() async {
    log.add('stopSpeaking');
    // flutter_tts: 기다리던 speak가 0으로 끝난다 → FlutterTtsEngine이 SpeechNotSpoken을 던진다.
    _end(_current, const SpeechNotSpoken('result_0'));
  }
}

/// 헤드리스 근접 안내 엔진 흉내. [hold]가 있으면 문구마다 그것이 끝날 때까지 읽는다.
class FakeJudgeEngine implements SpeechEngine {
  FakeJudgeEngine(this.speakers);
  final Speakers speakers;
  final spoken = <String>[];
  Completer<void>? hold;
  var stops = 0;

  @override
  Future<SpeechStatus> init() async => SpeechStatus.ready;

  @override
  Future<void> speakOne(String text) async {
    speakers.on('judge');
    final h = hold;
    if (h != null) {
      await h.future;
    } else {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    speakers.off('judge');
    spoken.add(text);
  }

  @override
  Future<void> stop() async => stops++;
}

/// 네이티브 오디오 포커스 규칙의 흉내 (Android SpeechAudioFocus.kt, iOS SpeechAudioSession과 같은 규칙):
///   - judge가 잡을 때 body가 잡고 있으면 body를 풀고 body 엔진에 onFocusLost("preempted")를 보낸다 (채널이라 비동기).
///   - judge가 잡고 있는 동안 body의 요청은 거절한다. judge의 요청은 거절하지 않는다.
class FakeArbiter {
  var judgeHeld = false;
  var bodyHeld = false;
  final log = <String>[];

  /// 통화 중 등 시스템이 거절하는 경우.
  var systemDenies = false;
  late final judge = _Client(this, judge: true);
  late final body = _Client(this, judge: false);
}

class _Client implements SpeechFocus {
  _Client(this.a, {required this.judge});
  final FakeArbiter a;
  final bool judge;
  void Function()? onLost;

  /// 있으면 요청이 이것이 끝날 때까지 걸린다 (채널 왕복).
  Completer<void>? gate;

  @override
  Future<bool> acquire() async {
    final g = gate;
    if (g != null) await g.future;
    if (a.systemDenies) return false;
    if (judge) {
      if (a.bodyHeld) {
        a.bodyHeld = false;
        a.log.add('preempt');
        final lost = a.body.onLost;
        // 네이티브 → 화면 엔진 채널: 다음 이벤트에서 처리된다.
        if (lost != null) Timer.run(lost);
      }
      a.judgeHeld = true;
      a.log.add('judge+');
      return true;
    }
    if (a.judgeHeld) {
      a.log.add('body-denied');
      return false;
    }
    a.bodyHeld = true;
    a.log.add('body+');
    return true;
  }

  @override
  Future<void> release() async {
    if (judge) {
      if (a.judgeHeld) a.log.add('judge-');
      a.judgeHeld = false;
    } else {
      if (a.bodyHeld) a.log.add('body-');
      a.bodyHeld = false;
    }
  }

  @override
  void listen(void Function() onLost) => this.onLost = onLost;
}

/// 기록만 남기는 포커스.
class LogFocus implements SpeechFocus {
  LogFocus(this.log, {this.grant = true});
  final List<String> log;
  bool grant;
  Completer<void>? gate;
  void Function()? onLost;

  @override
  Future<bool> acquire() async {
    log.add('acquire');
    final g = gate;
    if (g != null) await g.future;
    return grant;
  }

  @override
  Future<void> release() async => log.add('release');

  @override
  void listen(void Function() onLost) => this.onLost = onLost;
}

const body9 = '# 제목\n\n**지점 9** 설명입니다.';
const short = Duration(milliseconds: 30);
Future<void> pumpEvents([Duration d = short]) => Future<void>.delayed(d);

/// 지점 카드 쪽 한 벌 (presenter + 본문 엔진).
class CardRig {
  CardRig({
    FakeBodyEngine? engine,
    SpeechFocus? focus,
    this.foreground = true,
    this.settings = const AppSettings(),
    DateTime Function()? now,
    bool tracking = true,
  }) : engine = engine ?? FakeBodyEngine() {
    if (tracking) headlessStarted();
    presenter = SpotPresenter(
      isForeground: () => foreground,
      rules: () => rules,
      bundle: () => exampleBundle,
      activeCourseId: () => courseId,
      notifier: FakeNotifier(),
      vibrate: () {},
      settings: () => settings,
      bodyEngine: this.engine,
      bodyFocus: focus ?? const NoSpeechFocus(),
      courseChanges: course,
      now: now ?? () => clock,
      headlessPorts: ports,
    );
  }

  /// 헤드리스 요청 포트 (위치 추적 중인지). 기본은 추적 중.
  final ports = MemoryPortDirectory();
  ReceivePort? _headless;

  /// 헤드리스 판정 엔진이 떴다 (startBackground가 첫 위치 전에 요청 포트를 등록한다).
  void headlessStarted() {
    _headless ??= ReceivePort();
    ports.register(_headless!.sendPort, headlessPortName);
  }

  /// 헤드리스가 구역 이탈로 멈췄다 (BackgroundRunner._requestStop이 요청 포트를 지운다).
  void headlessStopped() {
    ports.remove(headlessPortName);
    _headless?.close();
    _headless = null;
  }

  final FakeBodyEngine engine;
  bool foreground;
  AppSettings settings;
  String? courseId = exampleCourse.id;
  final course = ChangeNotifier();
  DateTime clock = DateTime(2026, 12, 17, 10);
  late final SpotPresenter presenter;
  BodyReader get reader => presenter.bodyReader!;

  /// 차가 멈춘 위치 (센서 속도 0).
  void stopped() => presenter.updatePosition(UiPosition(lat: spot('9').lat, lng: spot('9').lng, speedMps: 0));

  /// 주행 중 위치.
  void driving() => presenter.updatePosition(
        UiPosition(lat: spot('9').lat, lng: spot('9').lng, speedMps: rules.drivingSpeedMps * 3),
      );

  void dispose() {
    presenter.dispose();
    course.dispose();
    _headless?.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('버튼이 켜지고 꺼지는 조건', () {
    late CardRig r;
    setUp(() => r = CardRig());
    tearDown(() => r.dispose());

    test('위치를 모르면 주행 중으로 보고 끈다 (isDrivingForDisplay: 모르면 주행)', () {
      expect(r.presenter.bodyDriving(), isTrue);
      expect(r.reader.buttonState(id('9')), BodyButtonState.driving);
      expect(bodyButtonNotice(BodyButtonState.driving), '차가 멈추면 들을 수 있어요');
    });

    test('센서 속도가 주행 기준 미만이면 켜고, 이상이면 끈다', () {
      r.stopped();
      expect(r.reader.buttonState(id('9')), BodyButtonState.ready);
      r.presenter.updatePosition(UiPosition(lat: 0, lng: 0, speedMps: rules.drivingSpeedMps - 0.01));
      expect(r.reader.buttonState(id('9')), BodyButtonState.ready);
      r.presenter.updatePosition(UiPosition(lat: 0, lng: 0, speedMps: rules.drivingSpeedMps));
      expect(r.reader.buttonState(id('9')), BodyButtonState.driving, reason: '기준 이상은 주행 (display_rules와 같다)');
    });

    test('센서가 속도를 주지 않거나 숫자가 아니면 주행 중', () {
      r.presenter.updatePosition(const UiPosition(lat: 0, lng: 0));
      expect(r.reader.buttonState(id('9')), BodyButtonState.driving);
      r.presenter.updatePosition(const UiPosition(lat: 0, lng: 0, speedMps: double.nan));
      expect(r.reader.buttonState(id('9')), BodyButtonState.driving);
    });

    test('마지막 위치가 오래됐으면(헤드리스가 멈춤) 속도를 모르는 것으로 보고 끈다', () {
      r.stopped();
      r.clock = r.clock.add(SpeechPolicy.bodySpeedMaxAge);
      expect(r.reader.buttonState(id('9')), BodyButtonState.ready, reason: '경계는 아직 유효');
      r.clock = r.clock.add(const Duration(milliseconds: 1));
      expect(r.reader.buttonState(id('9')), BodyButtonState.driving);
    });

    test('동승자 모드면 주행 중이거나 속도를 몰라도 켠다', () {
      r.settings = const AppSettings(passengerMode: true);
      expect(r.reader.buttonState(id('9')), BodyButtonState.ready);
      r.driving();
      expect(r.reader.buttonState(id('9')), BodyButtonState.ready);
    });

    test('판정 상수를 모르면 주행 중 (안전한 쪽)', () {
      final ports = MemoryPortDirectory();
      final headless = ReceivePort();
      addTearDown(headless.close);
      ports.register(headless.sendPort, headlessPortName);
      final p = SpotPresenter(
        isForeground: () => true,
        rules: () => null,
        bundle: () => exampleBundle,
        activeCourseId: () => exampleCourse.id,
        bodyEngine: FakeBodyEngine(),
        headlessPorts: ports,
      );
      addTearDown(p.dispose);
      p.updatePosition(const UiPosition(lat: 0, lng: 0, speedMps: 0));
      expect(p.bodyReader!.buttonState(id('9')), BodyButtonState.driving);
    });

    test('투어가 꺼져 있으면(위치를 받지 않음) 위치를 몰라도 켠다 (리더 결정 2026-12-17: 집에서 다시 보기)', () {
      r.courseId = null;
      expect(r.presenter.tourTracking, isFalse);
      expect(r.presenter.position, isNull);
      expect(r.reader.buttonState(id('9')), BodyButtonState.ready);
    });

    test('추적하지 않아도 최근 위치(유효 시간 안)가 주행이면 끈다. 유효 시간이 지나면 켠다 (검수 권고 2)', () {
      r.courseId = null; // 투어를 막 껐다 (남은 헤드리스 이름은 투어가 꺼져 있으니 보지 않는다)
      r.driving();
      expect(r.presenter.tourTracking, isFalse);
      expect(r.reader.buttonState(id('9')), BodyButtonState.driving);
      r.clock = r.clock.add(SpeechPolicy.bodySpeedMaxAge);
      expect(r.reader.buttonState(id('9')), BodyButtonState.driving, reason: '경계는 아직 유효');
      r.clock = r.clock.add(const Duration(milliseconds: 1));
      expect(r.reader.buttonState(id('9')), BodyButtonState.ready);
    });

    test('주행 중 투어 구역을 막 벗어나면(헤드리스가 요청 포트를 지움) 꺼져 있다가 유효 시간 뒤 켠다 (검수 권고 2)', () {
      r.driving();
      expect(r.reader.buttonState(id('9')), BodyButtonState.driving);
      r.headlessStopped();
      expect(r.presenter.tourTracking, isFalse);
      expect(r.reader.buttonState(id('9')), BodyButtonState.driving, reason: '방금 받은 속도는 주행');
      r.clock = r.clock.add(SpeechPolicy.bodySpeedMaxAge + const Duration(milliseconds: 1));
      expect(r.reader.buttonState(id('9')), BodyButtonState.ready);
    });

    test('구역 밖에서 최근 위치가 멈춤이면 켠다', () {
      r.headlessStopped();
      r.stopped();
      expect(r.reader.buttonState(id('9')), BodyButtonState.ready);
    });

    test('주행 중 구역을 막 벗어나 누르면 듣지 않는다 (누르는 순간의 확인도 같은 판단)', () async {
      r.driving();
      r.headlessStopped();
      expect(await r.reader.play(id('9'), body9), isFalse);
      expect(r.engine.log, isEmpty);
      r.clock = r.clock.add(SpeechPolicy.bodySpeedMaxAge + const Duration(milliseconds: 1));
      expect(await r.reader.play(id('9'), body9), isTrue);
    });

    test('구역에 들어간 직후 첫 위치 전(헤드리스는 떴고 위치는 아직)이면 주행 중으로 보고 끈다', () {
      r.headlessStopped();
      expect(r.reader.buttonState(id('9')), BodyButtonState.ready, reason: '구역 밖');
      r.headlessStarted();
      expect(r.presenter.tourTracking, isTrue);
      expect(r.presenter.position, isNull);
      expect(r.reader.buttonState(id('9')), BodyButtonState.driving);
      r.stopped();
      expect(r.reader.buttonState(id('9')), BodyButtonState.ready);
    });

    test('추적 중 위치가 오래되면 주행 중, 그 뒤 구역 밖이 되면 다시 켠다', () {
      r.stopped();
      r.clock = r.clock.add(SpeechPolicy.bodySpeedMaxAge + const Duration(seconds: 1));
      expect(r.reader.buttonState(id('9')), BodyButtonState.driving, reason: '터널·신호 끊김');
      r.headlessStopped();
      expect(r.reader.buttonState(id('9')), BodyButtonState.ready);
    });

    test('투어 꺼짐·구역 밖에서 누르면 듣는다 (누르는 순간의 확인도 같은 판단)', () async {
      final e = FakeBodyEngine();
      final off = CardRig(engine: e, tracking: false);
      addTearDown(off.dispose);
      expect(await off.reader.play(id('9'), body9), isTrue);
      expect(e.log.where((l) => l.startsWith('say:')), hasLength(1));
    });

    test('본문 엔진이 없으면 버튼 기능도 없다 (기존 구성)', () {
      final p = SpotPresenter(isForeground: () => true, rules: () => rules, bundle: () => exampleBundle);
      addTearDown(p.dispose);
      expect(p.bodyReader, isNull);
    });
  });

  group('시작', () {
    test('멈춘 상태에서 누르면 본문만, 마크다운 기호를 뺀 글로, 준비 → 포커스 → 세션 → 읽기 → 돌려주기 순서', () async {
      final log = <String>[];
      final r = CardRig(focus: LogFocus(log));
      addTearDown(r.dispose);
      r.stopped();
      final done = r.reader.play(id('9'), body9);
      expect(r.reader.buttonState(id('9')), BodyButtonState.starting);
      expect(await done, isTrue);
      expect(r.engine.log, ['init', 'activate', 'say:${markdownToSpeech(body9)}']);
      expect(r.engine.log.last, 'say:제목.\n지점 9 설명입니다.');
      expect(log, ['acquire', 'release']);
      expect(r.reader.lastStop, BodyStopReason.finished);
      expect(r.reader.buttonState(id('9')), BodyButtonState.ready);
    });

    test('긴 본문은 덩어리로 나눠 차례로 읽는다', () async {
      final r = CardRig();
      addTearDown(r.dispose);
      r.stopped();
      final long = List.filled(40, '조선 시대 객사 건물입니다.').join(' ');
      expect(await r.reader.play(id('9'), long), isTrue);
      final says = r.engine.log.where((l) => l.startsWith('say:')).toList();
      expect(says.length, splitForSpeech(long, maxChars: SpeechPolicy.bodyChunkMaxChars).length);
      expect(says.length, greaterThan(1));
    });

    test('누르는 순간 다시 본다: 버튼이 그려진 뒤 주행으로 바뀌었으면 시작하지 않는다', () async {
      final r = CardRig();
      addTearDown(r.dispose);
      r.stopped();
      expect(r.reader.buttonState(id('9')), BodyButtonState.ready);
      r.driving(); // 화면이 다시 그려지기 전에 탭이 처리된다
      expect(await r.reader.play(id('9'), body9), isFalse);
      expect(r.engine.log, isEmpty);
      expect(r.reader.buttonState(id('9')), BodyButtonState.driving);
    });

    test('앱이 뒤로 간 뒤 처리된 탭은 시작하지 않는다', () async {
      final r = CardRig();
      addTearDown(r.dispose);
      r.stopped();
      r.foreground = false;
      expect(await r.reader.play(id('9'), body9), isFalse);
      expect(r.engine.log, isEmpty);
    });

    test('읽을 글이 없으면 시작하지 않는다', () async {
      final r = CardRig();
      addTearDown(r.dispose);
      r.stopped();
      expect(await r.reader.play(id('9'), '![사진](/media/a.jpg)'), isFalse);
      expect(r.engine.log, isEmpty);
    });

    test('듣는 중 차가 움직여도 멈추지 않는다 (화면 조작이 필요 없음)', () async {
      final r = CardRig(engine: FakeBodyEngine(autoFinish: false));
      addTearDown(r.dispose);
      r.stopped();
      final done = r.reader.play(id('9'), body9);
      await pumpEvents();
      expect(r.reader.buttonState(id('9')), BodyButtonState.playing);
      r.driving();
      r.driving();
      expect(r.reader.activeSpotId, id('9'));
      expect(r.reader.buttonState(id('9')), BodyButtonState.playing, reason: '듣는 지점의 버튼은 멈춤으로 남는다');
      expect(r.reader.buttonState(id('8')), BodyButtonState.driving, reason: '다른 지점은 시작할 수 없다');
      r.engine.finish();
      expect(await done, isTrue);
      expect(r.engine.log, isNot(contains('stopSpeaking')));
    });

    test('같은 카드(묶음)의 다른 지점을 누르면 앞 재생을 멈추고 새로 읽는다', () async {
      final r = CardRig(engine: FakeBodyEngine(autoFinish: false));
      addTearDown(r.dispose);
      r.stopped();
      final first = r.reader.play(id('6-2'), '육의 이');
      await pumpEvents();
      final second = r.reader.play(id('5'), '오');
      expect(await first, isFalse);
      await pumpEvents();
      expect(r.reader.activeSpotId, id('5'));
      expect(r.engine.log, ['init', 'activate', 'say:육의 이', 'stopSpeaking', 'activate', 'say:오']);
      r.engine.finish();
      expect(await second, isTrue);
    });
  });

  group('TTS가 안 될 때 (버튼에 이유, 앱은 그대로)', () {
    test('한국어 음성이 없으면 버튼을 끄고 이유를 보이며, 다시 눌러도 엔진을 다시 준비하지 않는다', () async {
      final r = CardRig(engine: FakeBodyEngine(initResult: SpeechStatus.noKorean));
      addTearDown(r.dispose);
      r.stopped();
      expect(await r.reader.play(id('9'), body9), isFalse);
      expect(r.reader.buttonState(id('9')), BodyButtonState.noKorean);
      expect(bodyButtonNotice(BodyButtonState.noKorean), contains('한국어 음성이 없어'));
      expect(await r.reader.play(id('9'), body9), isFalse);
      expect(r.engine.inits, 1);
      expect(r.engine.log.where((l) => l.startsWith('say:')), isEmpty);
    });

    test('초기화가 실패(예외)하면 이유를 보이고, 다시 누르면 한 번 더 준비한다', () async {
      final r = CardRig(engine: FakeBodyEngine(initError: StateError('tts')));
      addTearDown(r.dispose);
      r.stopped();
      expect(await r.reader.play(id('9'), body9), isFalse);
      expect(r.reader.buttonState(id('9')), BodyButtonState.failed);
      expect(bodyButtonNotice(BodyButtonState.failed), isNotNull);
      r.engine.initError = null;
      expect(await r.reader.play(id('9'), body9), isTrue);
      expect(r.engine.inits, 2);
    });

    test('초기화가 시간 안에 끝나지 않으면 failed', () async {
      final e = FakeBodyEngine()..initGate = Completer<void>();
      final reader = BodyReader(
        engine: e,
        isDriving: () => false,
        isForeground: () => true,
        initTimeout: const Duration(milliseconds: 20),
      );
      addTearDown(reader.dispose);
      expect(await reader.play('a', '본문'), isFalse);
      expect(reader.engineStatus, SpeechStatus.failed);
    });

    test('덩어리 하나가 시간을 넘기면 엔진을 멈추고 끝낸다 (버튼이 멈춤으로 남지 않게)', () async {
      final log = <String>[];
      final e = FakeBodyEngine(autoFinish: false);
      final reader = BodyReader(
        engine: e,
        focus: LogFocus(log),
        isDriving: () => false,
        isForeground: () => true,
        utteranceTimeout: const Duration(milliseconds: 20),
      );
      addTearDown(reader.dispose);
      expect(await reader.play('a', '본문'), isFalse);
      expect(reader.lastStop, BodyStopReason.failed);
      expect(e.log.last, 'stopSpeaking');
      expect(log, ['acquire', 'release']);
      expect(reader.activeSpotId, isNull);
    });
  });

  group('멈추는 조건 (이어 읽지 않는다)', () {
    late CardRig r;
    late List<String> focusLog;
    late Future<bool> playing;

    Future<void> startPlaying() async {
      focusLog = [];
      r = CardRig(engine: FakeBodyEngine(autoFinish: false), focus: LogFocus(focusLog));
      r.stopped();
      r.presenter.openCardForSpot(id('9'));
      playing = r.reader.play(id('9'), body9);
      await pumpEvents();
      expect(r.reader.buttonState(id('9')), BodyButtonState.playing);
    }

    Future<void> expectStopped(BodyStopReason reason) async {
      expect(await playing, isFalse);
      expect(r.reader.lastStop, reason);
      expect(r.reader.activeSpotId, isNull);
      expect(r.engine.log.last, 'stopSpeaking');
      await pumpEvents();
      expect(focusLog, ['acquire', 'release'], reason: '읽기를 멈춘 뒤 포커스를 돌려준다');
      expect(r.engine.log.where((l) => l.startsWith('say:')), hasLength(1), reason: '이어 읽지 않는다');
    }

    tearDown(() => r.dispose());

    test('사용자가 멈춤을 누름', () async {
      await startPlaying();
      await r.reader.toggle(id('9'), body9);
      await expectStopped(BodyStopReason.user);
    });

    test('카드를 닫음', () async {
      await startPlaying();
      r.presenter.cardClosed();
      await expectStopped(BodyStopReason.cardClosed);
    });

    test('다른 지점 카드가 열림 (토스트·알림·다시 보기로)', () async {
      await startPlaying();
      r.presenter.openCardForSpot(id('9')); // 같은 지점을 다시 열면 그대로
      await pumpEvents();
      expect(r.reader.activeSpotId, id('9'));
      r.presenter.openCardForSpot(id('8'));
      await expectStopped(BodyStopReason.otherCard);
    });

    test('새 지점 표시: 헤드리스 offer (claim·decline 전)', () async {
      await startPlaying();
      r.presenter.onSpotOffered(SpotOffer(spotIds: [id('8')], title: '8', body: '', kind: ShowKind.headsUp));
      await expectStopped(BodyStopReason.proximity);
    });

    test('새 지점 표시: 화면이 맡은 grant (토스트)', () async {
      await startPlaying();
      r.presenter.handleGranted(
        SpotOffer(spotIds: [id('8')], title: '8', body: '', kind: ShowKind.headsUp, sensorSpeedMps: 20),
      );
      await expectStopped(BodyStopReason.proximity);
      r.presenter.clearToastsForTest();
    });

    test('앱이 뒤로 감 (resumed가 아님)', () async {
      await startPlaying();
      r.foreground = false;
      r.presenter.onLeftForeground();
      await expectStopped(BodyStopReason.background);
    });

    test('코스를 끄거나 바꿈 (켠 코스가 바뀌었을 때만)', () async {
      await startPlaying();
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      r.course.notifyListeners(); // 다른 상태 변화: 그대로
      await pumpEvents();
      expect(r.reader.activeSpotId, id('9'));
      r.courseId = null;
      // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
      r.course.notifyListeners();
      await expectStopped(BodyStopReason.courseOff);
    });

    test('포커스를 잃음 (통화, 근접 안내가 끊음): 네이티브가 이미 돌려받았으므로 돌려주지 않는다', () async {
      final log = <String>[];
      final focus = LogFocus(log);
      final e = FakeBodyEngine(autoFinish: false);
      final reader = BodyReader(engine: e, focus: focus, isDriving: () => false, isForeground: () => true);
      addTearDown(reader.dispose);
      final done = reader.play('a', '본문');
      await pumpEvents();
      focus.onLost!();
      expect(await done, isFalse);
      expect(reader.lastStop, BodyStopReason.focusLost);
      expect(e.log.last, 'stopSpeaking');
      expect(log, ['acquire'], reason: '돌려주지 않는다');
      focus.onLost!(); // 늦은 알림은 무시
      expect(reader.stopCount, 1);
      r = CardRig(); // tearDown용
    });

    test('준비 중(초기화)에 멈추면 포커스를 잡지도 읽지도 않는다', () async {
      focusLog = [];
      r = CardRig(engine: FakeBodyEngine()..initGate = Completer<void>(), focus: LogFocus(focusLog));
      r.stopped();
      final done = r.reader.play(id('9'), body9);
      await pumpEvents();
      expect(r.reader.buttonState(id('9')), BodyButtonState.starting);
      r.presenter.onLeftForeground(); // 앱이 뒤로 가는 순간
      r.engine.initGate!.complete();
      expect(await done, isFalse);
      expect(focusLog, isEmpty);
      expect(r.engine.log, ['init']);
    });

    test('포커스를 받는 중에 멈추면 받은 포커스를 돌려주고 읽지 않는다', () async {
      focusLog = [];
      final focus = LogFocus(focusLog)..gate = Completer<void>();
      r = CardRig(focus: focus);
      r.stopped();
      final done = r.reader.play(id('9'), body9);
      await pumpEvents();
      r.presenter.onSpotOffered(SpotOffer(spotIds: [id('8')], title: '8', body: '', kind: ShowKind.headsUp));
      focus.gate!.complete();
      expect(await done, isFalse);
      expect(focusLog, ['acquire', 'release']);
      expect(r.engine.log.where((l) => l.startsWith('say:') || l == 'activate'), isEmpty);
    });
  });

  group('헤드리스 근접 안내와 겹치지 않는다 (가짜 엔진 경쟁)', () {
    late MemoryPortDirectory ports;
    late Speakers speakers;
    late FakeArbiter arbiter;
    late CardRig r;
    late UiSpotReceiver receiver;
    late UiHandoffNotifier headless;
    late FakeJudgeEngine judgeEngine;
    late SpeechQueue judgeQueue;

    void setUpRig({Duration handoffTimeout = const Duration(milliseconds: 300)}) {
      ports = MemoryPortDirectory();
      speakers = Speakers();
      arbiter = FakeArbiter();
      r = CardRig(engine: FakeBodyEngine(speakers: speakers, autoFinish: false), focus: arbiter.body);
      receiver = UiSpotReceiver(
        isForeground: () => r.foreground,
        onGranted: r.presenter.handleGranted,
        onPosition: r.presenter.updatePosition,
        onOffer: r.presenter.onSpotOffered,
        ports: ports,
        grantWait: handoffTimeout * 4,
        handoffTimeout: handoffTimeout,
      )..start();
      headless = UiHandoffNotifier(inner: FakeNotifier(), ports: ports, timeout: handoffTimeout);
      judgeEngine = FakeJudgeEngine(speakers);
      judgeQueue = SpeechQueue(engine: judgeEngine, focus: arbiter.judge);
    }

    tearDown(() async {
      await judgeQueue.stop();
      receiver.stop();
      r.presenter.clearToastsForTest();
      r.dispose();
    });

    /// BackgroundRunner._notify와 같은 순서: 화면에 넘겨 본 뒤 음성.
    Future<void> headlessShows(String code, {bool speak = true}) async {
      await headless.showSpot(spotId: id(code), title: code, body: '', kind: ShowKind.headsUp, sensorSpeedMps: 20);
      if (speak) await judgeQueue.speak('문구 $code');
    }

    Future<Future<bool>> startBody() async {
      r.stopped();
      final f = r.reader.play(id('9'), body9);
      await pumpEvents();
      expect(r.engine.speaking, isTrue);
      return f;
    }

    test('보통: offer가 먼저 와서 본문이 멈춘 뒤 근접 안내를 읽는다 (동시에 두 소리가 나지 않는다)', () async {
      setUpRig();
      final body = await startBody();
      r.foreground = false; // 앱이 뒤: 헤드리스가 알림 + 음성 (앞이어도 주행 중이면 같다)
      await headlessShows('8');
      await judgeQueue.idle;
      expect(await body, isFalse);
      expect(r.reader.lastStop, BodyStopReason.proximity, reason: 'offer에서 멈췄다 (포커스 선점보다 먼저)');
      expect(judgeEngine.spoken, ['문구 8'], reason: '근접 안내는 끊기지 않는다');
      expect(speakers.maxTogether, 1);
      expect(speakers.events, ['+body', '-body', '+judge', '-judge']);
      expect(arbiter.log, isNot(contains('preempt')), reason: '본문은 이미 포커스를 돌려줬다');
      await pumpEvents(const Duration(milliseconds: 100));
      expect(r.engine.log.where((l) => l.startsWith('say:')), hasLength(1), reason: '근접 안내가 끝나도 이어 읽지 않는다');
    });

    test('앱이 앞이고 정지라 음성이 없는 표시(토스트+카드)에도 본문은 멈춘다', () async {
      setUpRig();
      final body = await startBody();
      await headlessShows('8', speak: false);
      await pumpEvents();
      expect(await body, isFalse);
      expect(r.reader.lastStop, BodyStopReason.proximity);
    });

    test('claim이 시간을 넘겨(화면이 offer를 늦게 처리) 헤드리스가 먼저 읽어도: 포커스 선점으로 본문이 멈추고 이어 읽지 않는다',
        () async {
      setUpRig(handoffTimeout: const Duration(milliseconds: 100));
      final body = await startBody();
      // 화면 isolate가 멈춰 offer를 시간 제한보다 늦게 받는 상황: offer 전달을 늦춘다.
      final real = ports.lookup(uiPortName)!;
      ports.remove(uiPortName);
      ports.register(_DelayPort(real, const Duration(milliseconds: 250)), uiPortName);
      judgeEngine.hold = Completer<void>();
      await headlessShows('8');
      await pumpEvents();
      // 헤드리스는 claim을 받지 못해 뒤에 있다고 보고 알림 + 음성. 포커스를 잡으며 본문을 끊었다.
      expect(arbiter.log, containsAllInOrder(['body+', 'preempt', 'judge+']));
      expect(await body, isFalse);
      expect(r.reader.lastStop, BodyStopReason.focusLost);
      expect(r.engine.speaking, isFalse);
      expect(speakers.now, {'judge'}, reason: '근접 안내만 소리를 낸다');
      // 늦게 도착한 offer는 이미 멈춘 본문에 아무 일도 하지 않는다. 근접 안내는 끝까지 읽는다.
      await pumpEvents(const Duration(milliseconds: 300));
      judgeEngine.hold!.complete();
      await judgeQueue.idle;
      expect(judgeEngine.spoken, ['문구 8']);
      expect(r.reader.stopCount, 1);
      expect(r.engine.log.where((l) => l.startsWith('say:')), hasLength(1), reason: '이어 읽지 않는다');
      // 겹친 구간은 선점 알림이 화면에 닿기까지뿐이다 (본문이 먼저 끝난다).
      expect(speakers.events.indexOf('-body'), lessThan(speakers.events.indexOf('-judge')));
    });

    test('근접 안내를 읽는 중에 누르면 시작하지 않고 이유를 보인다. 끝난 뒤에는 들을 수 있다', () async {
      setUpRig();
      r.foreground = false;
      judgeEngine.hold = Completer<void>();
      await headlessShows('8');
      await pumpEvents();
      expect(speakers.now, {'judge'});
      r.foreground = true;
      r.stopped();
      expect(await r.reader.play(id('9'), body9), isFalse);
      expect(arbiter.log, contains('body-denied'));
      expect(r.reader.buttonState(id('9')), BodyButtonState.busy);
      expect(bodyButtonNotice(BodyButtonState.busy), isNotNull);
      expect(r.engine.log.where((l) => l.startsWith('say:') || l == 'activate'), isEmpty);
      judgeEngine.hold!.complete();
      await judgeQueue.idle;
      r.engine.autoFinish = true;
      expect(await r.reader.play(id('9'), body9), isTrue);
      expect(speakers.maxTogether, 1);
    });

    test('본문을 준비하는 동안 근접 안내가 시작되면, 본문은 포커스를 받지 못해 소리를 내지 않는다', () async {
      setUpRig();
      r.engine.initGate = Completer<void>();
      r.stopped();
      final body = r.reader.play(id('9'), body9);
      await pumpEvents();
      // 같은 순간 헤드리스가 큐에 남은 문구를 읽기 시작한다 (offer 없이: 이미 표시한 지점의 줄)
      judgeEngine.hold = Completer<void>();
      await judgeQueue.speak('줄에 남은 문구');
      await pumpEvents();
      r.engine.initGate!.complete();
      expect(await body, isFalse);
      expect(speakers.maxTogether, 1);
      expect(r.reader.buttonState(id('9')), BodyButtonState.busy);
      judgeEngine.hold!.complete();
    });

    test('쉬고 있는 헤드리스가 멈춰도(구역 이탈) 엔진 stop()을 부르지 않는다 (iOS에서 세션을 내려 본문이 끊기지 않게)',
        () async {
      setUpRig();
      await judgeQueue.speak('앞 문구');
      await judgeQueue.idle;
      final body = await startBody();
      await judgeQueue.stop();
      expect(judgeEngine.stops, 0);
      expect(r.engine.speaking, isTrue, reason: '본문은 계속');
      r.engine.finish();
      expect(await body, isTrue);
    });
  });

  group('화면 ↔ 헤드리스 메시지 (ui_bridge.dart)', () {
    test('화면은 offer마다(claim이든 decline이든) 답하기 전에 onOffer를 부른다', () async {
      final ports = MemoryPortDirectory();
      final seen = <String>[];
      var fg = true;
      final receiver = UiSpotReceiver(
        isForeground: () {
          seen.add('isForeground');
          return fg;
        },
        onGranted: (_) {},
        onPosition: (_) {},
        onOffer: (o) => seen.add('offer:${o.spotId}'),
        ports: ports,
        grantWait: const Duration(seconds: 2),
        handoffTimeout: const Duration(milliseconds: 300),
      )..start();
      addTearDown(receiver.stop);
      final headless =
          UiHandoffNotifier(inner: FakeNotifier(), ports: ports, timeout: const Duration(milliseconds: 300));
      expect((await headless.handOff(SpotOffer(spotIds: [id('8')], title: '', body: '', kind: ShowKind.headsUp))).handled,
          isTrue);
      fg = false;
      expect((await headless.handOff(SpotOffer(spotIds: [id('7')], title: '', body: '', kind: ShowKind.headsUp))).handled,
          isFalse);
      expect(seen, ['offer:${id('8')}', 'isForeground', 'offer:${id('7')}', 'isForeground']);
    });

    test('onOffer가 던져도 답은 그대로 간다', () async {
      final ports = MemoryPortDirectory();
      final receiver = UiSpotReceiver(
        isForeground: () => true,
        onGranted: (_) {},
        onPosition: (_) {},
        onOffer: (_) => throw StateError('x'),
        ports: ports,
        grantWait: const Duration(seconds: 2),
        handoffTimeout: const Duration(milliseconds: 300),
      )..start();
      addTearDown(receiver.stop);
      final headless =
          UiHandoffNotifier(inner: FakeNotifier(), ports: ports, timeout: const Duration(milliseconds: 300));
      expect((await headless.handOff(SpotOffer(spotIds: [id('8')], title: '', body: '', kind: ShowKind.headsUp))).handled,
          isTrue);
    });

    test('위치 메시지에 센서 속도가 실린다 (좌표와 함께 메모리에만)', () async {
      final ports = MemoryPortDirectory();
      final got = <UiPosition>[];
      final receiver = UiSpotReceiver(
        isForeground: () => true,
        onGranted: (_) {},
        onPosition: got.add,
        ports: ports,
      )..start();
      addTearDown(receiver.stop);
      final headless = UiHandoffNotifier(inner: FakeNotifier(), ports: ports);
      headless.forwardLocation(const LocationSample(t: 1, lat: 36.6, lng: 126.6, accuracyM: 5, speedMps: 2.5));
      headless.forwardLocation(const LocationSample(t: 2, lat: 36.6, lng: 126.6, accuracyM: 5));
      await pumpEvents();
      expect(got.map((p) => p.speedMps), [2.5, null]);
    });
  });

}

/// offer 전달을 늦추는 포트 (화면 isolate가 멈춰 offer를 늦게 처리하는 상황).
class _DelayPort implements SendPort {
  _DelayPort(this.target, this.delay);
  final SendPort target;
  final Duration delay;

  @override
  void send(Object? message) {
    if (message is Map && message['type'] == 'offer') {
      Timer(delay, () => target.send(message));
    } else {
      target.send(message);
    }
  }
}
