// 설명 본문 재생(M6 D1)과 근접 안내의 네이티브 오디오 규칙 (소스 검사). Swift는 이 PC에서 컴파일할 수 없어 여기서
// 약속을 확인하고, 맥미니에서 빌드·실기기로 확인한다 (app/README.md '맥미니 확인 목록').
//   - 같은 이름의 채널(audio_focus)을 두 엔진에 붙이고, 붙인 엔진으로 주인을 가른다 (판정 = 근접 안내, 화면 = 본문).
//   - 근접 안내가 이긴다: 근접 안내가 잡을 때 본문이 잡고 있으면 먼저 풀고 화면에 onFocusLost("preempted").
//     근접 안내가 잡고 있는 동안 본문 요청은 거절.
//   - Android: 주인마다 리스너·요청을 따로 둔다. 엔진 정리 때 자기 주인 몫만 돌려준다.
//   - iOS: 세션은 주인이 아무도 없을 때만 내린다. stopTracking은 본문 재생 중이면 세션을 내리지 않는다(다시 시도 포함).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:proximity_guide/background/channels.dart';

import 'boot_reregister_test.dart' show src;

/// [code]에서 [from]부터 [to] 앞까지.
String between(String code, String from, String to) {
  final a = code.indexOf(from);
  expect(a, isNonNegative, reason: '$from 없음');
  final b = code.indexOf(to, a + from.length);
  expect(b, isNonNegative, reason: '$to 없음');
  return code.substring(a, b);
}

void main() {
  group('Android SpeechAudioFocus.kt', () {
    final k = src('SpeechAudioFocus.kt');

    test('주인 둘, 주인마다 리스너·요청·채널을 따로 둔다', () {
      expect(k, contains('enum class Owner { JUDGE, BODY }'));
      final slot = between(k, 'private class Slot', 'private val judge');
      expect(slot, contains('var held = false'));
      expect(slot, contains('var request: AudioFocusRequest? = null'));
      expect(slot, contains('var channel: MethodChannel? = null'));
      expect(slot, contains('val listener = AudioManager.OnAudioFocusChangeListener'));
      expect(k, contains('private val judge = Slot(Owner.JUDGE)'));
      expect(k, contains('private val body = Slot(Owner.BODY)'));
      expect(k, contains('fun attach(messenger: BinaryMessenger, context: Context, owner: Owner): MethodChannel'));
    });

    test('본문은 근접 안내가 잡고 있으면 거절, 근접 안내는 본문을 먼저 풀고 화면에 알린 뒤 요청한다', () {
      final req = between(k, 'fun request(context: Context, owner: Owner)', 'fun release(');
      final deny = req.indexOf('if (owner == Owner.BODY && judge.held)');
      expect(deny, isNonNegative);
      expect(req.substring(deny, req.indexOf('}', deny)), contains('return false'));
      final pre = req.indexOf('if (owner == Owner.JUDGE && body.held)');
      expect(pre, isNonNegative);
      final preBlock = req.substring(pre, req.indexOf('val granted', pre));
      expect(preBlock.indexOf('release(context, Owner.BODY)'),
          lessThan(preBlock.indexOf('body.channel?.invokeMethod("onFocusLost", "preempted")')));
      expect(req.indexOf('val granted'), greaterThan(pre), reason: '본문을 푼 뒤 근접 안내를 요청한다');
      expect(req, isNot(contains('Owner.JUDGE && judge')), reason: '근접 안내 요청은 거절하지 않는다(시스템 거절만)');
    });

    test('detach는 지금 붙은 채널일 때만 뗀다 (화면 엔진이 다시 만들어지는 경우)', () {
      final d = between(k, 'fun detach(owner: Owner, ch: MethodChannel?)', '@Synchronized');
      expect(d, contains('if (ch == null || s.channel === ch) s.channel = null'));
    });

    test('MainActivity: 화면 엔진에 본문 주인으로 붙이고, 엔진 정리 때 떼고 본문 몫만 돌려준다', () {
      final a = src('MainActivity.kt');
      final configure = between(a, 'override fun configureFlutterEngine', 'override fun cleanUpFlutterEngine');
      expect(configure, contains('SpeechAudioFocus.Owner.BODY'));
      expect(configure, isNot(contains('Owner.JUDGE')));
      final cleanup = between(a, 'override fun cleanUpFlutterEngine', 'super.cleanUpFlutterEngine(flutterEngine)');
      expect(cleanup, contains('SpeechAudioFocus.detach(SpeechAudioFocus.Owner.BODY, bodyFocusChannel)'));
      expect(cleanup, contains('SpeechAudioFocus.release(applicationContext, SpeechAudioFocus.Owner.BODY)'));
    });

    test('로그에 좌표가 없다', () {
      for (final line in k.split('\n').where((l) => l.contains('Log.'))) {
        expect(line, isNot(contains('lat')));
        expect(line, isNot(contains('lng')));
      }
    });
  });

  group('iOS AppDelegate.swift SpeechAudioSession', () {
    final swift = File('ios/Runner/AppDelegate.swift').readAsStringSync();
    String cls() => between(swift, 'final class SpeechAudioSession', '// MARK: - 투어 구역');

    test('채널 이름이 Dart와 같고, 두 엔진에 주인을 달리해 붙인다', () {
      expect(swift, contains('static let audioFocus = "$audioFocusChannelName"'));
      expect(cls(), contains('FlutterMethodChannel(name: ChannelNames.audioFocus'));
      final implicit = between(swift, 'func didInitializeImplicitFlutterEngine', '// MARK: - 채널 이름');
      expect(implicit, contains('SpeechAudioSession.shared.attach(messenger: registrar.messenger(), owner: .body)'));
      final startEngine = between(swift, 'private func startEngine()', 'private func send(');
      expect(startEngine, contains('SpeechAudioSession.shared.attach(messenger: e.binaryMessenger, owner: .judge)'));
      expect(startEngine.indexOf('owner: .judge'), greaterThan(startEngine.indexOf('HeadlessPlugins.register(with: e)')));
    });

    test('본문은 근접 안내 중이면 거절, 근접 안내는 본문을 풀고 화면에 preempted를 보낸다', () {
      final req = between(cls(), 'func request(_ owner: Owner) -> Bool', 'func abandon(');
      final body = between(req, 'case .body:', 'case .judge:');
      expect(body.indexOf('if judgeActive'), lessThan(body.indexOf('return false')));
      expect(body.indexOf('return false'), lessThan(body.indexOf('bodyActive = true')));
      final judge = req.substring(req.indexOf('case .judge:'));
      expect(judge.indexOf('bodyActive = false'), lessThan(judge.indexOf('invokeMethod("onFocusLost", arguments: "preempted")')));
      expect(judge, contains('judgeActive = true'));
      expect(judge, contains('return true'));
      expect(judge, isNot(contains('return false')));
    });

    test('돌려주기: 잡고 있지 않았으면 아무것도 하지 않고, 주인이 아무도 없을 때만 세션을 내린다', () {
      final ab = between(cls(), 'func abandon(_ owner: Owner)', 'func judgeEngineStopped()');
      expect(ab, contains('guard judgeActive else { return }'));
      expect(ab, contains('guard bodyActive else { return }'));
      expect(ab, contains('deactivateIfIdle()'));
      final de = cls().substring(cls().indexOf('func deactivateIfIdle()'));
      expect(de.indexOf('guard !judgeActive, !bodyActive else { return }'),
          lessThan(de.indexOf('setActive(false, options: .notifyOthersOnDeactivation)')));
      expect(de.replaceAll(RegExp(r'\s+'), ' '),
          contains('guard let self = self, self.deactivateSeq == seq, !self.judgeActive, !self.bodyActive else { return }'));
      expect(RegExp(r'setActive\(false, options: \.notifyOthersOnDeactivation\)').allMatches(de), hasLength(2));
    });

    test('stopTracking: 엔진을 내린 뒤 근접 안내 몫을 풀고, 본문 재생 중이면 세션을 내리지 않는다 (다시 시도도)', () {
      final stop = between(swift, 'func stopTracking()', '/// 헤드리스 음성(flutter_tts');
      expect(stop.indexOf('SpeechAudioSession.shared.detach(owner: .judge, channel: audioChannel)'),
          lessThan(stop.indexOf('engine?.destroyContext()')));
      expect(stop.indexOf('SpeechAudioSession.shared.judgeEngineStopped()'),
          greaterThan(stop.indexOf('engine?.destroyContext()')));
      expect(stop.indexOf('SpeechAudioSession.shared.judgeEngineStopped()'),
          lessThan(stop.indexOf('deactivateAudioSession(generation: engineGeneration)')));
      final deact = between(swift, 'private func deactivateAudioSession', 'private func startEngine');
      final guardFirst = deact.indexOf('if SpeechAudioSession.shared.bodyActive {');
      expect(guardFirst, isNonNegative);
      expect(guardFirst, lessThan(deact.indexOf('setActive(false')));
      expect(deact.replaceAll(RegExp(r'\s+'), ' '), contains('!SpeechAudioSession.shared.bodyActive else { return }'));
    });

    test('M6 주석을 결과로 바꿨다 ([주의] 문구가 남아 있지 않다)', () {
      expect(swift, isNot(contains('[주의] M6에서 설명 재생')));
      expect(swift, contains('화면 엔진의 설명 본문 재생(M6 D1'));
    });

    test('NSLog에 좌표가 없다', () {
      for (final line in cls().split('\n').where((l) => l.contains('NSLog'))) {
        expect(line, isNot(contains('lat')));
        expect(line, isNot(contains('coordinate')));
      }
    });
  });

  group('Dart 연결', () {
    test('헤드리스는 플랫폼과 상관없이 포커스 채널을 쓴다 (iOS도 본문과 가린다)', () {
      final main = File('lib/background/background_main.dart').readAsStringSync();
      final entry = between(main, 'Future<void> backgroundMain()', 'Future<BackgroundRunner?> startBackground(');
      expect(entry, contains('speechFocus: const ChannelSpeechFocus(),'));
      expect(entry, isNot(contains('NoSpeechFocus')));
      expect(entry, isNot(contains('TargetPlatform')));
    });

    test('화면은 본문 엔진(autoStopSession 끔)과 포커스 채널, offer 알림을 붙인다', () {
      final main = File('lib/main.dart').readAsStringSync();
      expect(main, contains('bodyEngine: _isMobile ? FlutterTtsEngine.forBody() : null'));
      expect(main, contains('bodyFocus: _isMobile ? const ChannelSpeechFocus() : const NoSpeechFocus()'));
      expect(main, contains('onOffer: presenter.onSpotOffered'));
    });

    test('본문 쪽은 세션을 직접 내리지 않는다 (setSharedInstance(false)는 헤드리스 stop()에만)', () {
      final speech = File('lib/background/speech.dart').readAsStringSync();
      final stopSpeaking = between(speech, 'Future<void> stopSpeaking()', 'Future<void> stop()');
      expect(stopSpeaking, isNot(contains('setSharedInstance(false)')));
      final reader = File('lib/ui/body_reader.dart').readAsStringSync();
      expect(reader, isNot(contains('setSharedInstance')));
      expect(reader, isNot(contains('engine.stop()')));
    });

    test('본문 재생 코드는 저장소와 좌표를 쓰지 않는다', () {
      for (final f in ['lib/ui/body_reader.dart', 'lib/ui/speech_text.dart']) {
        final code = File(f).readAsStringSync();
        expect(code, isNot(contains('LocalStore')), reason: f);
        expect(code, isNot(contains('KeyValueStore')), reason: f);
        expect(code, isNot(contains('.lat')), reason: f);
        expect(code, isNot(contains('.lng')), reason: f);
        expect(code, isNot(contains('WakeLog')), reason: f);
      }
    });
  });
}
