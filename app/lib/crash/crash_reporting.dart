// 크래시 리포트 (M6 D3, 리더 확정 2026-12-23). 순수 Dart Sentry SDK(`sentry`)로 잡히지 않은 Dart 오류만 보낸다.
//
// - DSN은 빌드 때 --dart-define=SENTRY_DSN=… 으로 넣는다. 없으면 Sentry.init을 부르지 않고 오류 훅도 건드리지 않는다.
// - 디버그 빌드는 SENTRY_IN_DEBUG=true를 함께 넣었을 때만 보낸다 (연결 시험용).
// - 엔진(isolate)마다 따로 init한다: 화면(main), 헤드리스 판정(backgroundMain: Android FGS, iOS tour_background),
//   부팅 재등록(bootMain), 깨우기 기록(recordWakeMain). 옵션을 만드는 함수가 하나라 좌표 거르기도 같다.
// - 네이티브 SDK가 없어 모든 이벤트가 Dart beforeSend(crash_scrub.dart)를 지난다. 기기에 남기지 않는다(디스크 캐시
//   없음, 오프라인이면 버린다). 네이티브 크래시·ANR은 보내지 않는다 (받아들인 한계).
// - catch해 처리하는 오류는 보내지 않는다. FlutterError.onError와 PlatformDispatcher.onError(잡히지 않은 오류)만.
// - 끄는 것: sendDefaultPii(IP·hostname), 성능 추적, print breadcrumb, client report, 스레드 첨부, SDK 디버그 로그.
//   화면 캡처·뷰 계층·세션 리플레이·기기 위치는 순수 Dart SDK에 없다. http breadcrumb은 SentryHttpClient를 쓰지 않아
//   생기지 않는다.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:sentry/sentry.dart';

import '../config/crash_policy.dart';
import 'crash_scrub.dart';

/// 어느 엔진에서 보냈는지 (태그 role).
enum CrashRole { ui, headless, boot, wake }

class CrashBuildConfig {
  CrashBuildConfig._();
  static const dsn = String.fromEnvironment(CrashPolicy.dsnDefine);
  static const inDebug = bool.fromEnvironment(CrashPolicy.inDebugDefine);
  static const release = String.fromEnvironment(CrashPolicy.releaseDefine);
}

/// 수집을 켤지. DSN이 있고, 디버그 빌드면 SENTRY_IN_DEBUG도 있어야 한다.
bool crashReportingWanted({required String dsn, required bool debugMode, required bool inDebug}) =>
    dsn.isNotEmpty && (!debugMode || inDebug);

/// '시험 오류 보내기'를 보일지: 디버그 빌드이면서 SENTRY_IN_DEBUG=true이고 DSN이 있을 때만.
bool get crashTestEnabled =>
    kDebugMode && CrashBuildConfig.inDebug && CrashBuildConfig.dsn.isNotEmpty;

/// 빌드 모드 이름 (environment).
String get buildEnvironment => kReleaseMode ? 'release' : (kProfileMode ? 'profile' : 'debug');

/// Sentry 옵션을 정한다 (모든 엔진이 이 함수 하나를 쓴다).
void configureCrashOptions(
  SentryOptions o, {
  required String dsn,
  required CrashRole role,
  required String environment,
  String? release,
}) {
  o.dsn = dsn;
  o.environment = environment;
  if (release != null && release.isNotEmpty) o.release = release;
  o.debug = false; // SDK 로그에 이벤트 내용이 찍히지 않게
  o.sendDefaultPii = false;
  o.tracesSampleRate = null;
  o.tracesSampler = null;
  o.enablePrintBreadcrumbs = false;
  o.sendClientReports = false;
  o.attachThreads = false;
  o.maxRequestBodySize = MaxRequestBodySize.never;
  o.beforeSend = (event, hint) => scrubEvent(event, extraTags: {'role': role.name});
  o.beforeBreadcrumb = (crumb, hint) => scrubBreadcrumb(crumb);
}

typedef CrashInit = Future<void> Function(void Function(SentryOptions) configure);

Future<void> _sentryInit(void Function(SentryOptions) configure) => Sentry.init(configure);

void _sentryCapture(Object error, StackTrace? stack) =>
    unawaited(Sentry.captureException(error, stackTrace: stack));

/// 엔진 시작 때 부른다. 수집을 켰으면 true. 던지지 않고 [CrashPolicy.initTimeout] 안에 돌아온다.
/// 켜지 않으면(DSN 없음, 디버그 빌드) Sentry.init도 오류 훅도 건드리지 않는다.
Future<bool> startCrashReporting(
  CrashRole role, {
  String dsn = CrashBuildConfig.dsn,
  bool debugMode = kDebugMode,
  bool inDebug = CrashBuildConfig.inDebug,
  String? release,
  CrashInit init = _sentryInit,
  bool installHooks = true,
  void Function(Object error, StackTrace? stack) capture = _sentryCapture,
}) async {
  if (!crashReportingWanted(dsn: dsn, debugMode: debugMode, inDebug: inDebug)) return false;
  final sw = Stopwatch()..start();
  try {
    await init((o) => configureCrashOptions(
          o,
          dsn: dsn,
          role: role,
          environment: buildEnvironment,
          release: release ?? (CrashBuildConfig.release.isEmpty ? null : CrashBuildConfig.release),
        )).timeout(CrashPolicy.initTimeout);
  } on Object catch (e) {
    debugPrint('크래시 리포트 시작 실패: ${e.runtimeType}');
    return false;
  }
  if (installHooks) installCrashHooks(capture);
  if (kDebugMode) debugPrint('크래시 리포트 시작 (${role.name}): ${sw.elapsedMilliseconds}ms');
  return true;
}

/// 잡히지 않은 오류를 [capture]로 넘긴다. 이미 있던 처리기는 그대로 부른다.
/// FlutterError: 조용한 오류(silent)는 보내지 않는다. 위젯 트리 설명(d.toString)이 아니라 예외 객체만 넘긴다.
void installCrashHooks(void Function(Object error, StackTrace? stack) capture) {
  final prevFlutter = FlutterError.onError;
  FlutterError.onError = (details) {
    prevFlutter?.call(details);
    if (!details.silent) capture(details.exception, details.stack);
  };
  final prevDispatcher = PlatformDispatcher.instance.onError;
  PlatformDispatcher.instance.onError = (error, stack) {
    capture(error, stack);
    return prevDispatcher?.call(error, stack) ?? false;
  };
}

/// '시험 오류 보내기'로 일부러 던지는 오류. 메시지에 가짜 좌표(실제 위치 아님)를 넣어 거르기를 확인한다:
/// Sentry 화면에 숫자가 보이면 거르기가 실패한 것이다.
class CrashTestError implements Exception {
  CrashTestError(this.where);
  final String where;

  /// 가짜 좌표가 섞인 메시지 (URL, 숫자 쌍, 키와 값, 홀로 있는 소수).
  static const fakeCoordinateText =
      'kakaomap://route?ep=12.345678,123.456789&by=CAR MapLatLng(12.345678, 123.456789) lat=12.345678 '
      'Invalid double: 123.456789';

  @override
  String toString() => 'CrashTestError($where): $fakeCoordinateText';
}

/// 다음 이벤트 차례에 잡히지 않은 오류를 던진다 (PlatformDispatcher.onError → Sentry). 디버그 화면·헤드리스 시험용.
void throwCrashTestErrorLater(String where) {
  Timer.run(() => throw CrashTestError(where));
}
