// 크래시 리포트 좌표 거르기 (M6 D3, lib/crash/crash_scrub.dart). 좌표가 섞인 문자열·JSON·이벤트·breadcrumb이
// 깨끗해지는지, 깨지면 안 되는 것(줄 번호, 버전, 예외 type, 시각)은 그대로인지 본다.
import 'package:flutter_test/flutter_test.dart';
import 'package:proximity_guide/crash/crash_scrub.dart';
import 'package:sentry/sentry.dart';

/// 깨끗해진 결과에 좌표 흔적이 남았는지 보는 덮개 정규식: 소수점 3자리 이상인 수, lat/lng 키 뒤의 숫자.
final leftover = RegExp(r'\d\.\d{3,}|(lat|lng|latitude|longitude)["\x27]?\s*[:=]\s*["\x27]?-?\d', caseSensitive: false);

/// ISO 시각(초 소수부)은 좌표가 아니므로 빼고 본다.
final isoTime = RegExp(r'\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?Z');

void expectClean(String s) => expect(leftover.hasMatch(s.replaceAll(isoTime, '<time>')), isFalse, reason: s);

SentryEvent eventWith({
  required String message,
  Map<String, dynamic>? frameVars,
  List<Breadcrumb>? crumbs,
  Map<String, dynamic>? extra,
  Map<String, String>? tags,
}) =>
    SentryEvent(
      timestamp: DateTime.utc(2026, 12, 23, 10, 0, 0, 123),
      message: SentryMessage(message),
      exceptions: [
        SentryException(
          type: 'PlatformException',
          value: message,
          stackTrace: SentryStackTrace(frames: [
            SentryStackFrame(
              function: 'RouteGuide.start',
              fileName: 'route_guide.dart',
              absPath: 'package:proximity_guide/nav/route_guide.dart',
              lineNo: 63,
              colNo: 7,
              vars: frameVars,
            ),
            SentryStackFrame(function: 'main', fileName: 'main.dart', lineNo: 120),
          ]),
          mechanism: Mechanism(type: 'onError', data: {'lat': 36.601234, 'note': 'ep=36.601234,126.661234'}),
        ),
      ],
      breadcrumbs: crumbs,
      // ignore: deprecated_member_use
      extra: extra,
      tags: tags,
      contexts: Contexts()..['custom'] = {'position': [36.601234, 126.661234], 'speed': 3.4},
    );

void main() {
  group('문자열', () {
    test('카카오맵 길찾기 URL의 쿼리를 지운다 (url_launcher PlatformException 메시지)', () {
      final out = scrubText('Could not launch kakaomap://route?ep=36.601234,126.661234&by=CAR');
      expect(out, 'Could not launch kakaomap://route?<redacted>');
    });

    test('카카오내비 SDK URL의 인코딩한 목적지(JSON)를 통째로 지운다', () {
      const url = 'kakaonavi-sdk://navigate?appkey=abc&param=%7B%22destination%22%3A%7B%22name%22%3A%22%EC%A7%80%EC%A0%90%22'
          '%2C%22x%22%3A%22126.661234%22%2C%22y%22%3A%2236.601234%22%7D%7D';
      final out = scrubText('navigate failed: $url');
      expect(out, 'navigate failed: kakaonavi-sdk://navigate?<redacted>');
    });

    test('map.kakao.com 링크와 geo: URI는 경로째 지운다', () {
      expect(scrubText('open https://map.kakao.com/link/to/홍성,36.601234,126.661234 now'),
          'open https://map.kakao.com/<redacted> now');
      expect(scrubText('geo:36.601234,126.661234?z=15'), 'geo:<redacted>');
    });

    test('MapLatLng.toString과 숫자 쌍', () {
      expect(scrubText('bad point MapLatLng(36.60123, 126.66123)'), 'bad point MapLatLng(<coords>)');
      expect(scrubText('36.601 126.661'), '<coords>');
      expect(scrubText('36.601234/126.661234'), '<coords>');
    });

    test('레코드 toString (getCurrentPosition): 키와 값', () {
      final out = scrubText('(accuracyM: 8.0, lat: 36.6012345, lng: 126.6612345)');
      expect(out, '(accuracyM: 8.0, lat: <redacted>, lng: <redacted>)');
    });

    test('키와 값은 정수여도 지운다 (lat=36), x·y는 소수일 때만', () {
      expect(scrubText('lat=36 lng=126'), 'lat=<redacted> lng=<redacted>');
      expect(scrubText('{"latitude": 36.6, "longitude": 126.6}'), '{"latitude": <redacted>, "longitude": <redacted>}');
      expect(scrubText('x: 126.661234, y: 36.601234'), 'x: <redacted>, y: <redacted>');
      expect(scrubText('x: 3, y: 4'), 'x: 3, y: 4');
    });

    test('홀로 있는 좌표 (FormatException 원문)', () {
      expect(scrubText('Invalid double: 36.6012345'), 'Invalid double: <num>');
      expectClean(scrubText('FormatException: Unexpected character (at character 12)\n{"lat":36.60,"lng":126.661234}'));
    });

    test('깨지면 안 되는 것: 줄 번호, 버전, 네이티브 인자 오류 문구, 범위 밖 수', () {
      const keep = 'package:proximity_guide/main.dart:120:7 v1.0.0+1 10.9.0 lat, lng, radiusM 1234.5678 '
          'Duration 0:00:02.000000';
      final out = scrubText(keep);
      expect(out, contains('main.dart:120:7'));
      expect(out, contains('1.0.0+1'));
      expect(out, contains('10.9.0'));
      expect(out, contains('lat, lng, radiusM'));
      expect(out, contains('1234.5678'), reason: '절댓값 180 넘는 수는 좌표가 아니다');
    });
  });

  group('퍼센트 인코딩 (검수 권고 1)', () {
    test('URL 스킴 없이 인코딩한 목적지 JSON 조각', () {
      final out = scrubText('param=%7B%22destination%22%3A%7B%22x%22%3A%22126.121212%22%2C%22y%22%3A%2236.121211%22%7D%7D');
      expectClean(out);
      expect(out, isNot(contains('121212')));
      expect(out, isNot(contains('121211')));
    });

    test('%20으로 이은 숫자 쌍', () {
      expect(scrubText('q=near%2036.131311%20126.131312'), 'q=near <coords>');
    });

    test('이중·삼중 인코딩', () {
      expect(scrubText('q=near%252036.131311%2520126.131312'), 'q=near <coords>');
      expect(scrubText('v=%25252236.131311%252522'), 'v="<num>"');
    });

    test('상한보다 깊게 겹친 인코딩도 숫자가 남지 않는다', () {
      for (var depth = 4; depth <= 7; depth++) {
        final out = scrubText('v=%${'25' * (depth - 1)}2236.131311');
        expect(out, isNot(contains('131311')), reason: '$depth겹');
      }
    });

    test('숫자 바로 앞이 점이어도 지우고, 버전은 그대로', () {
      expect(scrubText('...36.601234'), '...<num>');
      expect(scrubText('a.36.601234'), 'a.<num>');
      expect(scrubText('..36.52,126.60'), '..<coords>');
      expect(scrubText('v1.0.123 10.9.1234'), 'v1.0.123 10.9.1234');
    });

    test('잘못된 바이트와 홀로 있는 %가 있어도 거른다 (풀기는 실패하지 않는다)', () {
      final out = scrubText('100% done %FF%2236.131311%22 50%');
      expect(out, isNot(contains('131311')));
      expect(out, contains('100% done'));
    });

    test('percentDecode: 바뀌지 않으면 그대로, 한국어도 푼다', () {
      expect(percentDecode('plain 1.0.0+1'), 'plain 1.0.0+1');
      expect(percentDecode('%EC%A7%80%EC%A0%90'), '지점');
    });
  });

  group('소수 2자리 쌍 (검수 권고 4)', () {
    test('쌍이면 2자리부터 지운다', () {
      expect(scrubText('approx 36.52,126.60'), 'approx <coords>');
      expect(scrubText('36.52 126.60'), '<coords>');
      expect(scrubText('(36.52; 126.60)'), '(<coords>)');
    });

    test('홀로 있는 2자리 수와 범위 밖 쌍은 그대로', () {
      expect(scrubText('ratio 36.52 only'), 'ratio 36.52 only');
      expect(scrubText('size 1234.56, 2345.67'), 'size 1234.56, 2345.67');
      expect(scrubText('v1.25,2.5'), 'v1.25,2.5', reason: '한쪽이 1자리면 쌍이 아니다');
    });
  });

  group('JSON', () {
    test('좌표 이름이 아닌 키의 소수도 <num>, 정수는 그대로 (검수 권고 2)', () {
      expect(scrubJson({'v': 36.191915, 'n': 3, 'big': 1234.5, 'whole': 87.0, 'list': [1.5, 2]}),
          {'v': redactedNumber, 'n': 3, 'big': 1234.5, 'whole': 87.0, 'list': [redactedNumber, 2]});
    });

    test('SDK가 double로 읽는 contexts 필드는 그대로 두고, 같은 이름이라도 다른 자리면 지운다', () {
      final out = scrubJson({
        'contexts': {
          'device': {'battery_level': 55.5, 'screen_density': 2.75, 'processor_frequency': 2.4, 'memory_size': 8000},
          'app': {'text_scale': 1.3, 'app_memory': 1000},
          'custom': {'battery_level': 36.191915},
        },
      });
      expect(out, {
        'contexts': {
          'device': {'battery_level': 55.5, 'screen_density': 2.75, 'processor_frequency': 2.4, 'memory_size': 8000},
          'app': {'text_scale': 1.3, 'app_memory': 1000},
          'custom': {'battery_level': redactedNumber},
        },
      });
    });

    test('좌표 키는 값을 지우고, x·y는 소수일 때만, vars는 키째 지운다', () {
      final out = scrubJson({
        'lat': 36.601234,
        'Longitude': '126.661234',
        'location': {'a': 1},
        'x': 126.661234,
        'y': 3,
        'vars': {'pos': 'anything'},
        'ok': 'fine',
        'count': 3,
      });
      expect(out, {
        'lat': redacted,
        'Longitude': redacted,
        'location': redacted,
        'x': redacted,
        'y': 3,
        'ok': 'fine',
        'count': 3,
      });
    });

    test('경로선 [[lat, lng], …]은 칸마다 <coords>, 정수 쌍은 그대로', () {
      expect(
          scrubJson([
            [36.601234, 126.661234],
            [36.602, 126.662],
            [1, 2],
          ]),
          [redactedCoords, redactedCoords, [1, 2]]);
    });

    test('ISO 시각 문자열은 그대로 (초 소수부를 지우지 않는다)', () {
      expect(scrubJson({'timestamp': '2026-12-23T10:00:00.123456Z'}), {'timestamp': '2026-12-23T10:00:00.123456Z'});
    });

    test('너무 깊으면 던진다 (이벤트를 버리게)', () {
      Object deep = 'x';
      for (var i = 0; i < 100; i++) {
        deep = [deep];
      }
      expect(() => scrubJson(deep), throwsStateError);
    });
  });

  group('이벤트 (beforeSend)', () {
    test('message, exception value, mechanism data, frame vars, breadcrumbs, extra, tags, contexts가 모두 깨끗해진다', () {
      final e = eventWith(
        message: 'Could not launch kakaomap://route?ep=36.601234,126.661234&by=CAR',
        frameVars: {'lat': 36.601234, 'dest': 'MapLatLng(36.601234, 126.661234)'},
        crumbs: [
          Breadcrumb(message: 'moved to 36.601234,126.661234', data: {'lng': 126.661234}, timestamp: DateTime.utc(2026)),
        ],
        extra: {'where': 'lat=36.601234'},
        tags: {'dest': '36.601234,126.661234'},
      );
      final out = scrubEvent(e, extraTags: {'role': 'ui'});
      expect(out, isNotNull);
      final json = out!.toJson();
      expectClean('$json');
      expect(json['tags'], containsPair('role', 'ui'));
      final ex = out.exceptions!.single;
      expect(ex.type, 'PlatformException');
      expect(ex.value, 'Could not launch kakaomap://route?<redacted>');
      final frames = ex.stackTrace!.frames;
      expect(frames, hasLength(2), reason: '왕복 뒤에도 frame 수가 그대로');
      expect(frames.first.function, 'RouteGuide.start');
      expect(frames.first.lineNo, 63);
      expect(frames.first.absPath, 'package:proximity_guide/nav/route_guide.dart');
      expect(frames.first.vars, isEmpty, reason: 'vars는 지운다');
      expect(out.timestamp, e.timestamp, reason: '시각은 그대로');
      expect(out.breadcrumbs!.single.message, 'moved to <coords>');
    });

    test('왕복: SDK 구조 필드(줄 번호, 시각, 기기 메모리, contexts 정수·double)가 깨지지 않는다 (검수 권고 2)', () {
      final e = SentryEvent(
        timestamp: DateTime.utc(2026, 12, 24, 9, 30, 15, 250),
        message: SentryMessage('m 36.191915'),
        exceptions: [
          SentryException(
            type: 'StateError',
            value: 'v',
            stackTrace: SentryStackTrace(frames: [SentryStackFrame(function: 'f', lineNo: 321, colNo: 9)]),
            threadId: 7,
          ),
        ],
        contexts: Contexts(
          device: SentryDevice(
            processorCount: 8,
            memorySize: 8000000000,
            freeMemory: 123456,
            batteryLevel: 55.5,
            screenDensity: 2.75,
            processorFrequency: 2.4,
          ),
          app: SentryApp(appMemory: 98765, textScale: 1.3),
          operatingSystem: SentryOperatingSystem(name: 'Android', version: '14'),
        )..['custom'] = {'v': 36.191915, 'n': 5},
      );
      final out = scrubEvent(e);
      expect(out, isNotNull, reason: '구조 필드 때문에 이벤트를 버리면 안 된다');
      expect(out!.timestamp, e.timestamp);
      final f = out.exceptions!.single.stackTrace!.frames.single;
      expect(f.lineNo, 321);
      expect(f.colNo, 9);
      expect(out.exceptions!.single.threadId, 7);
      final d = out.contexts.device!;
      expect(d.processorCount, 8);
      expect(d.memorySize, 8000000000);
      expect(d.freeMemory, 123456);
      expect(d.batteryLevel, 55.5);
      expect(d.screenDensity, 2.75);
      expect(d.processorFrequency, 2.4);
      expect(out.contexts.app!.appMemory, 98765);
      expect(out.contexts.app!.textScale, 1.3);
      expect(out.contexts.operatingSystem!.name, 'Android');
      expect(out.contexts['custom'], {'v': redactedNumber, 'n': 5});
      expect(out.message!.formatted, 'm $redactedNumber');
    });

    test('네이티브 인자 오류 문구는 그대로 지난다', () {
      final out = scrubEvent(eventWith(message: 'PlatformException(args, lat, lng, radiusM, null, null)'));
      expect(out!.exceptions!.single.value, 'PlatformException(args, lat, lng, radiusM, null, null)');
    });

    test('거르다 실패하면 이벤트를 버린다 (null)', () {
      Object deep = 'x';
      for (var i = 0; i < 100; i++) {
        deep = {'a': deep};
      }
      // ignore: deprecated_member_use
      final out = scrubEvent(eventWith(message: 'm', extra: {'deep': deep}));
      expect(out, isNull);
    });
  });

  group('breadcrumb (beforeBreadcrumb)', () {
    test('message와 data를 거른다', () {
      final out = scrubBreadcrumb(Breadcrumb(
        message: 'open kakaomap://route?ep=36.601234,126.661234&by=CAR',
        category: 'navigation',
        data: {'latitude': 36.601234, 'url': 'kakaomap://look?p=36.601234,126.661234', 'n': 2},
        timestamp: DateTime.utc(2026, 12, 23, 10, 0, 0, 5),
      ));
      expect(out, isNotNull);
      expectClean('${out!.toJson()}');
      expect(out.message, 'open kakaomap://route?<redacted>');
      expect(out.data, {'latitude': redacted, 'url': 'kakaomap://look?<redacted>', 'n': 2});
      expect(out.category, 'navigation');
    });

    test('null은 null', () => expect(scrubBreadcrumb(null), isNull));
  });
}
