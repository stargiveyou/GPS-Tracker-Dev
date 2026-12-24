// 헤드리스 Flutter 엔진의 Dart 진입점. 네이티브가 화면 없이 엔진을 띄워 이 함수를 실행한다.
//   Android: DartExecutor.DartEntrypoint(appBundlePath, backgroundLibraryUri, 'backgroundMain' | 'bootMain')
//   iOS: FlutterEngine.run(withEntrypoint: 'backgroundMain', libraryURI: backgroundLibraryUri)
//
// @pragma('vm:entry-point')가 있어야 릴리스(AOT) 빌드에서 함수가 지워지지 않는다. main.dart가 이 파일을
// import해 라이브러리가 빌드에 들어가게 한다.
//
// 헤드리스 쪽은 동기화(네트워크)를 하지 않는다. 저장된 bundle만 읽는다.
import 'dart:async';
import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../config/rules_loader.dart';
import '../crash/crash_reporting.dart';
import '../data/local_store.dart';
import '../judge/models.dart';
import '../judge/rules.dart';
import 'background_runner.dart';
import 'channels.dart';
import 'notifications.dart';
import 'speech.dart';
import 'tour_zone.dart';
import 'ui_bridge.dart';
import 'wake_log.dart';

/// 지오펜스(영역) 진입으로 깨어났을 때. 위치를 받아 판정한다.
/// 지점 표시는 화면 엔진이 앞에 있으면 화면에 넘기고(인앱 토스트), 아니면 시스템 알림 (ui_bridge.dart).
@pragma('vm:entry-point')
Future<void> backgroundMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  // 크래시 리포트 (M6 D3): 이 엔진(isolate)의 잡히지 않은 오류. DSN이 없으면 아무것도 하지 않는다.
  await startCrashReporting(CrashRole.headless);
  final ui = UiHandoffNotifier(inner: LocalSpotNotifier());
  await startBackground(
    channel: const MethodChannel(backgroundChannelName),
    kv: SharedPrefsStore(),
    notifier: ui,
    loadRules: loadRules,
    onLocationForUi: ui.forwardLocation,
    onDebugForUi: ui.forwardDebug,
    onTourChangedForUi: ui.forwardTourChanged,
    speechEngine: FlutterTtsEngine(),
    // 오디오 포커스를 우리 채널로 잡는다 (Android SpeechAudioFocus.kt, iOS SpeechAudioSession). iOS 덕킹은 오디오 세션이
    // 하고, 채널은 화면의 설명 본문 재생(M6 D1)과 누가 소리를 낼지 가리는 데 쓴다 (근접 안내가 이긴다).
    speechFocus: const ChannelSpeechFocus(),
    // 디버그 화면의 '시험 오류 보내기 (헤드리스)'. 디버그 빌드 + SENTRY_IN_DEBUG=true일 때만.
    onDebugTestError: crashTestEnabled ? () async => throwCrashTestErrorLater('headless') : null,
  );
}

/// 헤드리스 판정을 준비하고 네이티브에 ready를 보낸다. 성공하면 runner를 돌려준다.
///
/// 알림 초기화, 판정 상수 읽기, 저장소 읽기 중 하나라도 실패하면 판정 없이 위치 서비스만 도는 상태가 된다
/// (배터리만 쓰고 알림은 없음). 그래서 실패하면 네이티브에 stopLocationService를 요청하고 null을 돌려준다.
/// 다음 지오펜스 진입이나 앱 실행 때 다시 시도한다. 이 요청마저 닿지 않으면 네이티브 안전장치(ready 대기 시간)가 멈춘다.
/// 테스트도 이 함수를 쓴다 (backgroundMain은 플러그인 실제 구현을 넣는 껍데기).
Future<BackgroundRunner?> startBackground({
  required MethodChannel channel,
  required KeyValueStore kv,
  required SpotNotifier notifier,
  required Future<Rules> Function() loadRules,
  void Function(LocationSample)? onLocationForUi,
  void Function(DebugFrame)? onDebugForUi,
  void Function()? onTourChangedForUi,
  PortDirectory requestPorts = const IsolatePortDirectory(),
  SpeechEngine? speechEngine,
  SpeechFocus speechFocus = const NoSpeechFocus(),
  Future<void> Function()? onDebugTestError,
}) async {
  final host = MethodChannelBackgroundHost(channel);
  HeadlessRequestReceiver? requests;
  try {
    await notifier.init();
    final wakeLog = debugWakeLog(kv);
    // 음성: 엔진은 처음 읽을 때 준비한다 (시작을 늦추지 않게). 실패하면 음성 없이 알림만 (디버그 기록에 상태를 남긴다).
    final SpeechOutput speech = speechEngine == null
        ? const NoSpeech()
        : SpeechQueue(
            engine: speechEngine,
            focus: speechFocus,
            onFocusIssue: (note) =>
                unawaited(wakeLog?.add(WakeLogEntry(at: DateTime.now(), cause: WakeCause.location, note: 'tts_$note'))),
            onStatus: (st) {
              if (st == SpeechStatus.ready) return;
              unawaited(wakeLog?.add(WakeLogEntry(at: DateTime.now(), cause: WakeCause.location, note: 'tts_${st.name}')));
            },
          );
    final runner = BackgroundRunner(
      store: LocalStore(kv),
      rules: await loadRules(),
      host: host,
      notifier: notifier,
      speech: speech,
      wakeLog: wakeLog,
      onDebugFrame: onDebugForUi,
      onTourChanged: onTourChangedForUi,
    );
    // 화면 요청(목적지 고르기, 본 지점 기록 초기화) 포트를 저장소를 읽기 전에 연다. 그래서 화면이 '헤드리스 없음'으로 보고
    // 직접 쓴 값을 start()가 놓치는 틈이 없다. 요청은 runner의 같은 줄에서 start() 뒤에 처리된다.
    requests = HeadlessRequestReceiver(
      onSetDestination: runner.setDestinationFromUser,
      onReset: runner.resetShownFromUser,
      onSync: runner.syncToStore,
      onDebugTestError: onDebugTestError,
      ports: requestPorts,
    )..start();
    runner.requests = requests;
    await runner.start();
    bindBackgroundChannel(channel, runner, onLocationForUi: onLocationForUi);
    // 준비 끝. 네이티브가 쌓아 둔 onWake/onLocation을 보낸다.
    await host.ready();
    return runner;
  } on Object catch (e) {
    // 예외 메시지에는 저장된 값이 섞일 수 있어 타입만 남긴다 (좌표를 로그에 남기지 않는다).
    debugPrint('헤드리스 판정 시작 실패: ${e.runtimeType}. 위치 서비스 중지를 요청합니다.');
    channel.setMethodCallHandler(null);
    requests?.stop();
    try {
      await host.stopLocationService();
    } on Object catch (e2) {
      debugPrint('위치 서비스 중지 요청 실패: ${e2.runtimeType}');
    }
    return null;
  }
}

/// 네이티브 → Dart 메시지를 runner로 넘긴다. 테스트도 이 함수를 쓴다.
/// [onLocationForUi]: 받은 위치를 화면 엔진에도 넘긴다 (카드의 현재 거리, 메모리에서만 쓴다).
void bindBackgroundChannel(
  MethodChannel channel,
  BackgroundRunner runner, {
  void Function(LocationSample)? onLocationForUi,
}) {
  channel.setMethodCallHandler((call) async {
    final args = call.arguments;
    switch (call.method) {
      case 'onWake':
        final m = args is Map ? args : const {};
        final cause = WakeCause.fromWire(m['cause']) ?? WakeCause.geofenceEnter;
        await runner.onWake(cause, zone: TourZone.fromMap(m['zone']));
      case 'onLocation':
        final s = locationFromMap(args);
        if (s != null) {
          onLocationForUi?.call(s);
          await runner.onLocation(s);
        }
      default:
        throw MissingPluginException('background: ${call.method}');
    }
    return null;
  });
}

/// Android 부팅 완료·앱 업데이트 뒤 (ZoneReregisterJob). 켠 코스의 구역을 다시 등록하고 끝낸다.
@pragma('vm:entry-point')
Future<void> bootMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  await startCrashReporting(CrashRole.boot);
  final kv = SharedPrefsStore();
  await runBootTask(host: MethodChannelBackgroundHost(), kv: kv, loadRules: loadRules);
}

/// bootMain 본문. 테스트도 이 함수를 쓴다. 무엇이 실패해도 bootDone은 꼭 보낸다 (네이티브가 엔진을 끝낸다).
/// 위치 추적은 시작하지 않는다 (구역 등록만. 구역 안이면 INITIAL_TRIGGER_ENTER가 이어서 처리한다).
Future<BootReregistration?> runBootTask({
  required BackgroundHost host,
  required KeyValueStore kv,
  required Future<Rules> Function() loadRules,
}) async {
  var retry = true; // 아래에서 예외로 끝나면(판정 상수 읽기 실패 등) 일시적 실패로 보고 다시 시도한다.
  BootReregistration? r;
  try {
    final cause = WakeCause.fromWire(await host.ready());
    r = await reregisterZoneAfterBoot(
      store: LocalStore(kv),
      rules: await loadRules(),
      host: host,
      cause: cause == WakeCause.appUpdated ? WakeCause.appUpdated : WakeCause.boot,
      wakeLog: debugWakeLog(kv),
    );
    retry = r.retry;
  } on Object catch (e) {
    debugPrint('부팅 재등록 실패: ${e.runtimeType}');
  } finally {
    await host.bootDone(retry: retry);
  }
  return r;
}

/// 디버그 빌드: 네이티브에서 생긴 일(위치 서비스 시작 실패)을 깨우기 기록에 남긴다 (Android StartFailure).
/// 릴리스 빌드에서는 네이티브가 이 엔진을 띄우지 않는다.
@pragma('vm:entry-point')
Future<void> recordWakeMain() async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  await startCrashReporting(CrashRole.wake);
  await runRecordTask(channel: const MethodChannel(backgroundChannelName), kv: SharedPrefsStore());
}

/// recordWakeMain 본문. ready가 돌려준 {cause, note}를 깨우기 기록 한 줄로 남긴다 (debugWakeLog: 디버그 빌드만).
/// note는 네이티브가 만든 짧은 원인(fgs_start_failed:<원인>)이고, 혹시 모를 값이 섞이지 않게 글자와 길이를 줄인다.
Future<void> runRecordTask({
  required MethodChannel channel,
  required KeyValueStore kv,
  DateTime Function() now = DateTime.now,
}) async {
  try {
    final m = await channel.invokeMethod<Object?>('ready');
    final args = m is Map ? m : const {};
    final note = sanitizeWakeNote('${args['note'] ?? 'unknown'}');
    await debugWakeLog(kv)?.add(WakeLogEntry(
      at: now(),
      cause: WakeCause.fromWire(args['cause']) ?? WakeCause.geofenceEnter,
      note: note,
    ));
  } on Object catch (e) {
    debugPrint('깨우기 기록 실패: ${e.runtimeType}');
  } finally {
    await channel.invokeMethod<void>('bootDone', {'retry': false});
  }
}

/// 깨우기 기록 메모에 쓸 수 있는 글자(영문, _ : -)만 남기고 80자로 자른다. 숫자와 점은 지운다 (좌표가 섞이지 않게).
String sanitizeWakeNote(String s) {
  final kept = s.replaceAll(RegExp(r'[^A-Za-z_:\-]'), '');
  return kept.length > 80 ? kept.substring(0, 80) : kept;
}
