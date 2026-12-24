// 크래시 리포트 시작 (M6 D3, lib/crash/crash_reporting.dart): DSN이 없거나 디버그 빌드면 init을 부르지 않고 훅도
// 건드리지 않는다. 옵션(끄는 것, 거르기 연결), 잡히지 않은 오류 훅, 가짜 전송으로 실제 Sentry를 돌려 보낸
// envelope에 좌표가 없는지 본다.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:proximity_guide/crash/crash_reporting.dart';
import 'package:proximity_guide/crash/crash_scrub.dart';
import 'package:sentry/sentry.dart';

const fakeDsn = 'https://public@example.invalid/1';

/// 보낸 envelope을 모은다 (네트워크 없음).
class FakeTransport implements Transport {
  final sent = <String>[];
  final _options = SentryOptions(dsn: fakeDsn);

  @override
  Future<SentryId?> send(SentryEnvelope envelope) async {
    final bytes = <int>[];
    await for (final chunk in envelope.envelopeStream(_options)) {
      bytes.addAll(chunk);
    }
    sent.add(utf8.decode(bytes));
    return SentryId.newId();
  }
}

final leftover = RegExp(r'\d\.\d{3,}|(lat|lng|latitude|longitude)["\x27]?\s*[:=]\s*["\x27]?-?\d', caseSensitive: false);
final isoTime = RegExp(r'\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?Z');
bool hasCoords(String s) => leftover.hasMatch(s.replaceAll(isoTime, '<time>'));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// 테스트가 바꾼 전역 오류 처리기를 되돌린다.
  void keepHandlers() {
    final f = FlutterError.onError;
    final p = PlatformDispatcher.instance.onError;
    addTearDown(() {
      FlutterError.onError = f;
      PlatformDispatcher.instance.onError = p;
    });
  }

  group('켤지', () {
    test('DSN이 없으면 init을 부르지 않고 오류 훅도 그대로 (릴리스여도)', () async {
      keepHandlers();
      final f = FlutterError.onError;
      final p = PlatformDispatcher.instance.onError;
      var inits = 0;
      final on = await startCrashReporting(CrashRole.ui, dsn: '', debugMode: false, inDebug: true, init: (_) async => inits++);
      expect(on, isFalse);
      expect(inits, 0);
      expect(FlutterError.onError, same(f));
      expect(PlatformDispatcher.instance.onError, same(p));
    });

    test('디버그 빌드는 SENTRY_IN_DEBUG가 있을 때만 켠다', () async {
      var inits = 0;
      Future<void> init(void Function(SentryOptions) c) async => inits++;
      expect(await startCrashReporting(CrashRole.ui, dsn: fakeDsn, debugMode: true, inDebug: false, init: init), isFalse);
      expect(inits, 0);
      expect(
          await startCrashReporting(CrashRole.ui,
              dsn: fakeDsn, debugMode: true, inDebug: true, init: init, installHooks: false),
          isTrue);
      expect(
          await startCrashReporting(CrashRole.ui,
              dsn: fakeDsn, debugMode: false, inDebug: false, init: init, installHooks: false),
          isTrue);
      expect(inits, 2);
    });

    test('init이 실패하거나 시간을 넘기면 켜지 않고 훅도 그대로 (시작을 막지 않는다)', () async {
      keepHandlers();
      final f = FlutterError.onError;
      expect(
          await startCrashReporting(CrashRole.headless,
              dsn: fakeDsn, debugMode: false, inDebug: false, init: (_) async => throw StateError('x')),
          isFalse);
      expect(FlutterError.onError, same(f));
      final hang = Completer<void>();
      final sw = Stopwatch()..start();
      expect(
          await startCrashReporting(CrashRole.headless,
              dsn: fakeDsn, debugMode: false, inDebug: false, init: (_) => hang.future),
          isFalse);
      expect(sw.elapsed, lessThan(const Duration(seconds: 5)));
      expect(FlutterError.onError, same(f));
    });

    test('시험 버튼은 이 테스트 빌드(DSN 없음)에서 꺼져 있다', () => expect(crashTestEnabled, isFalse));
  });

  group('옵션', () {
    test('개인 정보·성능 추적·print breadcrumb·client report를 끄고 거르기를 연결한다', () async {
      final o = SentryOptions();
      configureCrashOptions(o, dsn: fakeDsn, role: CrashRole.headless, environment: 'release', release: 'r@1');
      expect(o.dsn, fakeDsn);
      expect(o.environment, 'release');
      expect(o.release, 'r@1');
      expect(o.debug, isFalse);
      expect(o.sendDefaultPii, isFalse);
      expect(o.tracesSampleRate, isNull);
      expect(o.tracesSampler, isNull);
      expect(o.isTracingEnabled(), isFalse);
      expect(o.enablePrintBreadcrumbs, isFalse);
      expect(o.sendClientReports, isFalse);
      expect(o.attachThreads, isFalse);
      expect(o.maxRequestBodySize, MaxRequestBodySize.never);

      final event = SentryEvent(message: SentryMessage('ep=36.601234,126.661234'));
      final sent = await o.beforeSend!(event, Hint());
      expect(sent!.message!.formatted, 'ep=$redactedCoords');
      expect(sent.tags, containsPair('role', 'headless'));
      final crumb = o.beforeBreadcrumb!(Breadcrumb(message: 'lat=36.6'), Hint());
      expect(crumb!.message, 'lat=$redacted');
    });
  });

  group('잡히지 않은 오류 훅', () {
    test('FlutterError: 이전 처리기를 부르고 예외 객체만 넘긴다. 조용한 오류는 넘기지 않는다', () {
      keepHandlers();
      final prev = <FlutterErrorDetails>[];
      FlutterError.onError = prev.add;
      final caught = <Object>[];
      installCrashHooks((e, st) => caught.add(e));
      final err = StateError('boom');
      FlutterError.onError!(FlutterErrorDetails(exception: err, stack: StackTrace.current));
      FlutterError.onError!(FlutterErrorDetails(exception: StateError('quiet'), silent: true));
      expect(prev, hasLength(2));
      expect(caught, [err]);
    });

    test('PlatformDispatcher.onError: 넘기고, 이전 처리기의 답을 돌려준다', () {
      keepHandlers();
      final prevSeen = <Object>[];
      PlatformDispatcher.instance.onError = (e, st) {
        prevSeen.add(e);
        return true;
      };
      final caught = <Object>[];
      installCrashHooks((e, st) => caught.add(e));
      final err = StateError('async');
      expect(PlatformDispatcher.instance.onError!(err, StackTrace.current), isTrue);
      expect(caught, [err]);
      expect(prevSeen, [err]);
    });

    test('이전 처리기가 없으면 false (기본 처리 그대로)', () {
      keepHandlers();
      PlatformDispatcher.instance.onError = null;
      installCrashHooks((e, st) {});
      expect(PlatformDispatcher.instance.onError!(StateError('x'), StackTrace.current), isFalse);
    });
  });

  group('실제 Sentry + 가짜 전송', () {
    late FakeTransport transport;
    setUp(() => transport = FakeTransport());
    tearDown(Sentry.close);

    Future<int> start(CrashRole role) async {
      final sw = Stopwatch()..start();
      final on = await startCrashReporting(
        role,
        dsn: fakeDsn,
        debugMode: false,
        inDebug: false,
        installHooks: false,
        init: (configure) => Sentry.init((o) {
          configure(o);
          o.transport = transport;
        }),
      );
      expect(on, isTrue);
      return sw.elapsedMilliseconds;
    }

    test('좌표가 섞인 예외와 breadcrumb을 보내도 envelope에 좌표가 없다', () async {
      final ms = await start(CrashRole.headless);
      // 헤드리스 시작 시간 참고용 (이 PC의 Dart VM, 실기기 아님).
      debugPrint('Sentry.init 시간 (테스트 VM): ${ms}ms');
      await Sentry.addBreadcrumb(Breadcrumb(message: 'at 36.601234,126.661234', data: {'lat': 36.601234}));
      try {
        throw CrashTestError('test');
      } on Object catch (e, st) {
        await Sentry.captureException(e, stackTrace: st);
      }
      await Sentry.captureException(StateError('(accuracyM: 8.0, lat: 36.6012345, lng: 126.6612345)'));
      expect(transport.sent, hasLength(2));
      for (final env in transport.sent) {
        expect(hasCoords(env), isFalse, reason: env);
        expect(env, contains('"role":"headless"'));
        expect(env, isNot(contains('"ip_address"')));
        expect(env, isNot(contains('server_name')), reason: 'hostname 없음 (sendDefaultPii false)');
      }
      expect(transport.sent.first, contains('CrashTestError'));
      expect(transport.sent.first, contains('kakaomap://route?<redacted>'));
      expect(transport.sent.first, contains('"stacktrace"'), reason: 'frame은 남는다');
    });

    test('세션·트랜잭션을 보내지 않는다 (오류 이벤트만)', () async {
      await start(CrashRole.ui);
      await Sentry.captureMessage('hello');
      expect(transport.sent, hasLength(1));
      expect(transport.sent.single, isNot(contains('"type":"session"')));
      expect(transport.sent.single, isNot(contains('"type":"transaction"')));
    });
  });

  group('beforeSend를 지나지 않는 경로가 없다 (소스 확인, 검수 권고 3)', () {
    test('lib/에 로그·지표·피드백·트랜잭션·HTTP 계측·envelope 직접 보내기가 없고, Sentry는 crash/에서만 쓴다', () {
      // 이 API들은 beforeSend(좌표 거르기)를 지나지 않거나 따로 거르기가 필요하다. 쓰게 되면 거르기를 먼저 붙인다.
      final banned = RegExp(
          r'Sentry\.logger|Sentry\.metrics|captureFeedback|startTransaction|startChild|SentryHttpClient|'
          r'captureEnvelope|beforeSendTransaction|beforeSendLog|beforeSendMetric|enableLogs|SentrySpan|ISentrySpan');
      final hits = <String>[];
      final sentryUsers = <String>[];
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
        final src = f.readAsStringSync();
        final path = f.path.replaceAll(r'\', '/');
        // 주석은 빼고 본다 (설명에 이름이 나올 수 있다).
        final code = src.split('\n').where((l) => !l.trimLeft().startsWith('//')).join('\n');
        for (final m in banned.allMatches(code)) {
          hits.add('$path: ${m[0]}');
        }
        if (src.contains("package:sentry/")) sentryUsers.add(path);
      }
      expect(hits, isEmpty);
      expect(sentryUsers.toSet(), {'lib/crash/crash_reporting.dart', 'lib/crash/crash_scrub.dart'});
    });
  });

  group('진입점 연결 (소스 확인)', () {
    final bg = File('lib/background/background_main.dart').readAsStringSync();
    final mainSrc = File('lib/main.dart').readAsStringSync();

    String body(String src, String fn) {
      final i = src.indexOf('Future<void> $fn() async {');
      expect(i, greaterThanOrEqualTo(0), reason: fn);
      return src.substring(i, src.indexOf('\n}', i));
    }

    test('헤드리스·부팅·깨우기 기록 진입점이 맨 앞에서 크래시 리포트를 시작한다', () {
      for (final (fn, role) in [
        ('backgroundMain', 'CrashRole.headless'),
        ('bootMain', 'CrashRole.boot'),
        ('recordWakeMain', 'CrashRole.wake'),
      ]) {
        final b = body(bg, fn);
        final start = b.indexOf('await startCrashReporting($role)');
        expect(start, greaterThan(0), reason: fn);
        final firstWork = RegExp(r'await (startBackground|runBootTask|runRecordTask)\(').firstMatch(b)!.start;
        expect(start, lessThan(firstWork), reason: '$fn: 판정·작업보다 먼저');
      }
    });

    test('화면 main이 runApp 전에 시작한다', () {
      final b = body(mainSrc, 'main');
      expect(b.indexOf('startCrashReporting(\n    CrashRole.ui'), greaterThan(0));
      expect(b.indexOf('startCrashReporting'), lessThan(b.indexOf('runApp(')));
    });

    test('헤드리스 시험 오류는 시험을 켠 빌드에서만 연결한다', () {
      expect(body(bg, 'backgroundMain'), contains('onDebugTestError: crashTestEnabled ?'));
    });
  });
}
