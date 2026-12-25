// 깨우기 기록 CSV 내보내기 (M6 D4): CSV 형식, 좌표 없음, 임시 파일 정리, 쓰기 잠금, 디버그 빌드 게이트, 화면 버튼.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:proximity_guide/app_state.dart';
import 'package:proximity_guide/background/background_runner.dart';
import 'package:proximity_guide/background/channels.dart';
import 'package:proximity_guide/background/tour_zone.dart';
import 'package:proximity_guide/background/ui_bridge.dart';
import 'package:proximity_guide/background/wake_log.dart';
import 'package:proximity_guide/background/wake_log_csv.dart';
import 'package:proximity_guide/config/debug_log_policy.dart';
import 'package:proximity_guide/data/local_store.dart';
import 'package:proximity_guide/judge/models.dart';
import 'package:proximity_guide/ui/wake_log_export.dart';
import 'package:proximity_guide/ui/wake_log_section.dart';

import '../judge/judge_test.dart' show inOrderDrive;
import '../judge/synth.dart';
import 'background_test.dart' show FakeNotifier, Harness, channel;

final at = DateTime(2026, 12, 24, 10, 5, 30, 987);

/// 열 이름으로 칸을 찾는다 (따옴표가 없는 줄 전용).
Map<String, String> row(String line) => Map.fromIterables(wakeLogCsvHeader, line.split(','));

List<String> lines(String csv) => const LineSplitter().convert(csv);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('CSV', () {
    test('머리 줄과 열 순서가 README와 같다', () {
      const header =
          'time,cause,accuracy_m,speed_kmh,zone_distance_m,precise,events,spot_event,spot_codes,spot_distance_m,note';
      expect(wakeLogToCsv(const []), '$header\r\n', reason: '빈 기록은 머리 줄만');
      expect(File('README.md').readAsStringSync(), contains('`$header`'));
    });

    test('UTF-8 BOM으로 시작하고 한국어가 그대로다', () {
      final bytes = wakeLogCsvBytes([WakeLogEntry(at: at, cause: WakeCause.location, note: '메모')]);
      expect(bytes.take(3), utf8Bom);
      expect(utf8.decode(bytes.sublist(3)), contains('메모'));
    });

    test('시각은 ISO 8601(현지, UTC 차이 포함), 속도는 km/h, 모르는 값은 빈 칸', () {
      final csv = wakeLogToCsv([
        WakeLogEntry(at: at, cause: WakeCause.location, accuracyM: 8.04, speedMps: 10, zoneDistanceM: 512.6, precise: true),
        WakeLogEntry(at: at, cause: WakeCause.geofenceEnter),
      ]);
      expect(csv.endsWith('\r\n'), isTrue);
      final l = lines(csv);
      expect(l, hasLength(3));
      final a = row(l[1]);
      expect(a['time'], matches(RegExp(r'^2026-12-24T10:05:30[+-]\d{2}:\d{2}$')));
      expect(DateTime.parse(a['time']!).isAtSameMomentAs(DateTime(2026, 12, 24, 10, 5, 30)), isTrue);
      expect([a['accuracy_m'], a['speed_kmh'], a['zone_distance_m'], a['precise']], ['8.0', '36.0', '513', 'true']);
      final b = row(l[2]);
      expect(b['cause'], WakeCause.geofenceEnter.wire);
      for (final k in wakeLogCsvHeader.skip(2)) {
        expect(b[k], '', reason: k);
      }
    });

    test('지점 이벤트마다 한 줄, 묶음 번호는 /로 잇는다', () {
      final l = lines(wakeLogToCsv([
        WakeLogEntry(at: at, cause: WakeCause.location, events: const ['SpotShown(toast)', 'ShowSuppressed'], spots: const [
          WakeSpotEvent(event: 'SpotShown(toast)', codes: ['6-2', '5'], distanceM: 83.4),
          WakeSpotEvent(event: 'ShowSuppressed', codes: ['9']),
        ]),
      ]));
      expect(l, hasLength(3));
      expect(row(l[1])['events'], 'SpotShown(toast); ShowSuppressed');
      expect([row(l[1])['spot_codes'], row(l[1])['spot_distance_m']], ['6-2/5', '83']);
      expect([row(l[2])['spot_codes'], row(l[2])['spot_distance_m']], ['9', '']);
    });

    test('쉼표·큰따옴표·줄바꿈을 이스케이프한다 (RFC 4180)', () {
      expect(csvCell('a,b'), '"a,b"');
      expect(csvCell('a"b'), '"a""b"');
      expect(csvCell('a\nb'), '"a\nb"');
      expect(csvCell('6-2'), '6-2');
    });

    test('실제 판정 기록을 내보내도 좌표가 없고, 지점 번호와 거리가 있다', () async {
      final h = Harness();
      await h.setUp();
      await h.wake(WakeCause.geofenceEnter);
      await h.feed(inOrderDrive(kmh(30)));
      final csv = wakeLogToCsv(await h.wakeLog!.load());
      expect(RegExp(r'\d\.\d{2,}|\blat|\blng|latitude|longitude', caseSensitive: false).hasMatch(csv), isFalse, reason: csv);
      final shown = lines(csv).skip(1).map(row).where((r) => r['spot_event']!.startsWith('SpotShown')).toList();
      expect(shown, isNotEmpty);
      final codes = {for (final s in exampleCourse.spots) s.code};
      for (final r in shown) {
        expect(codes.containsAll(r['spot_codes']!.split('/')), isTrue, reason: '$r');
        expect(int.tryParse(r['spot_distance_m']!), isNotNull, reason: '$r');
      }
    });
  });

  group('임시 파일', () {
    late Directory temp;
    late WakeLog log;
    setUp(() async {
      temp = await Directory.systemTemp.createTemp('wake_export_test');
      log = WakeLog(MemoryStore(), ports: MemoryPortDirectory());
      await log.add(WakeLogEntry(at: at, cause: WakeCause.location));
    });
    tearDown(() => temp.delete(recursive: true));

    List<String> files() => [for (final f in temp.listSync(recursive: true).whereType<File>()) f.uri.pathSegments.last];

    test('공유하는 동안만 있고, 끝나면 지운다', () async {
      String? name;
      final n = await exportWakeLog(
        log: log,
        tempDir: () async => temp,
        now: () => at,
        share: (path) async {
          name = File(path).uri.pathSegments.last;
          expect(File(path).readAsBytesSync(), wakeLogCsvBytes(await log.load()));
        },
      );
      expect(n, 1);
      expect(name, 'wake_log_20261224_100530.csv');
      expect(temp.listSync(), isEmpty);
    });

    test('공유가 실패해도 지우고, 오류는 부르는 쪽에 넘긴다', () async {
      await expectLater(
        exportWakeLog(log: log, tempDir: () async => temp, share: (_) async => throw StateError('share')),
        throwsStateError,
      );
      expect(temp.listSync(), isEmpty);
    });

    test('정리는 우리 파일만 지운다 (share_plus 사본 포함)', () async {
      for (final p in ['wake_log_export/wake_log_1.csv', 'share_plus/wake_log_1.csv', 'share_plus/other.csv', 'wake_log_x.csv']) {
        File('${temp.path}/$p')
          ..createSync(recursive: true)
          ..writeAsStringSync('x');
      }
      expect(await cleanupWakeLogExports(temp), 2);
      expect(files().toSet(), {'other.csv', 'wake_log_x.csv'});
    });

    test('임시 폴더를 못 얻어도 정리는 던지지 않는다', () async {
      await cleanupWakeLogExportsInTemp(tempDir: () async => throw StateError('no temp'));
    });
  });

  group('쓰기 잠금', () {
    test('두 엔진(인스턴스)이 동시에 써도 기록이 사라지지 않는다', () async {
      final kv = _SlowStore();
      final ports = MemoryPortDirectory();
      final a = WakeLog(kv, ports: ports, lockTimeout: const Duration(seconds: 30));
      final b = WakeLog(kv, ports: ports, lockTimeout: const Duration(seconds: 30));
      await Future.wait([
        for (var i = 0; i < 5; i++) ...[
          a.add(WakeLogEntry(at: at, cause: WakeCause.location, note: 'a$i')),
          b.add(WakeLogEntry(at: at, cause: WakeCause.boot, note: 'b$i')),
        ],
      ]);
      expect((await a.load()).map((e) => e.note).toSet(), {for (var i = 0; i < 5; i++) ...['a$i', 'b$i']});
      expect(a.lockSteals + b.lockSteals, 0);
      expect(ports.lookup(WakeLog.lockName), isNull, reason: '끝나면 잠금을 푼다');
    });

    test('죽은 엔진이 남긴 잠금은 시간이 지나면 가져온다', () async {
      final ports = MemoryPortDirectory();
      final dead = ReceivePort();
      addTearDown(dead.close);
      ports.register(dead.sendPort, WakeLog.lockName);
      final log = WakeLog(MemoryStore(), ports: ports, lockTimeout: const Duration(milliseconds: 30));
      await log.add(WakeLogEntry(at: at, cause: WakeCause.location));
      expect(await log.load(), hasLength(1));
      expect(log.lockSteals, 1);
      expect(ports.lookup(WakeLog.lockName), isNull);
    });
  });

  group('판정과 중지를 막지 않는다', () {
    test('중지 요청 전에 기록을 남긴다 (요청 뒤에는 엔진이 없어질 수 있다)', () async {
      final h = Harness();
      await h.setUp();
      String? atStop;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'stopLocationService') atStop = h.kv.values[WakeLog.debugKey];
        return null;
      });
      await h.wake(WakeCause.geofenceExit);
      expect(atStop, contains('stop_requested:os_exit'));
    });

    test('위치로 구역 이탈을 판단해도 중지 요청 전에 기록을 남긴다', () async {
      final h = Harness();
      await h.setUp();
      String? atStop;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'stopLocationService') atStop = h.kv.values[WakeLog.debugKey];
        return null;
      });
      final zone = tourZoneForCourse(exampleCourse, rules)!;
      await h.wake(WakeCause.geofenceEnter, zone: zone);
      LocationSample sample(double t, double lat) =>
          LocationSample(t: t, lat: lat, lng: zone.lng, accuracyM: 5, speedMps: 10, precise: true);
      await h.feed([sample(1000, zone.lat), sample(1001, zone.lat + 1)]);
      expect(atStop, contains('stop_requested:zone_exit'));
    });

    test('기록이 실패해도 구역 이탈 중지는 한다', () async {
      final h = Harness();
      await h.setUp();
      final failing = _FailingLogStore();
      var stops = 0;
      final runner = BackgroundRunner(
        store: h.store,
        rules: rules,
        host: _StopHost(() => stops++),
        notifier: FakeNotifier(),
        wakeLog: WakeLog(failing, ports: MemoryPortDirectory()),
      );
      await runner.start();
      await runner.onWake(WakeCause.geofenceExit);
      expect(failing.writes, greaterThan(0));
      expect(stops, 1);
    });

    test('기록 저장이 끝나지 않아도 상한 뒤에 중지한다', () async {
      final h = Harness();
      await h.setUp();
      var stops = 0;
      final runner = BackgroundRunner(
        store: h.store,
        rules: rules,
        host: _StopHost(() => stops++),
        notifier: FakeNotifier(),
        wakeLog: WakeLog(_HangingLogStore(), ports: MemoryPortDirectory()),
      );
      await runner.start();
      await runner.onWake(WakeCause.geofenceExit);
      expect(stops, 1);
    });

    test('유한하지 않은 값은 빼고 남긴다', () {
      final j = WakeLogEntry(
              at: at, cause: WakeCause.location, accuracyM: double.nan, speedMps: double.nan, zoneDistanceM: double.infinity)
          .toJson();
      expect(j.keys, ['at', 'cause']);
    });
  });

  group('디버그 빌드에만 있다 (소스 확인)', () {
    String src(String p) => File(p).readAsStringSync();

    test('기록 화면과 시작 때 정리는 kDebugMode 안에 있고, 다른 곳에서 쓰지 않는다', () {
      expect(src('lib/ui/debug_screen.dart'),
          matches(RegExp(r"if \(kDebugMode\) \.\.\.\[\s*header\([^\n]*\),\s*WakeLogSection\(")));
      expect(src('lib/main.dart'), contains('if (kDebugMode && _isMobile) unawaited(cleanupWakeLogExportsInTemp());'));
      final users = <String, Set<String>>{};
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
        final path = f.path.replaceAll(r'\', '/');
        for (final m in RegExp(r'\bWakeLogSection\(log|\bexportWakeLog\(|package:share_plus|\bcleanupWakeLogExportsInTemp\b')
            .allMatches(f.readAsStringSync())) {
          users.putIfAbsent(m[0]!, () => {}).add(path);
        }
      }
      expect(users, {
        'WakeLogSection(log': {'lib/ui/debug_screen.dart'},
        'exportWakeLog(': {'lib/ui/wake_log_export.dart', 'lib/ui/wake_log_section.dart'},
        'package:share_plus': {'lib/ui/wake_log_export.dart'},
        'cleanupWakeLogExportsInTemp': {'lib/main.dart', 'lib/ui/wake_log_export.dart', 'lib/ui/wake_log_section.dart'},
      });
    });

    test('기록 객체는 debugWakeLog(kDebugMode)와 디버그 화면에서만 만든다', () {
      expect(src('lib/background/wake_log.dart'),
          contains('WakeLog? debugWakeLog(KeyValueStore kv) => kDebugMode ? WakeLog(kv) : null;'));
      final makers = <String>[];
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
        for (final _ in RegExp(r'(?<![\w.])WakeLog\((?!\s*this\.)').allMatches(f.readAsStringSync())) {
          makers.add(f.path.replaceAll(r'\', '/'));
        }
      }
      expect(makers..sort(), ['lib/background/wake_log.dart', 'lib/ui/debug_screen.dart'],
          reason: 'wake_log.dart는 debugWakeLog 한 곳 (생성자 선언 제외)');
    });

    test('share_plus 사본 폴더 이름이 정책 값과 같다 (share_plus를 올리면 확인)', () {
      final config = jsonDecode(src('.dart_tool/package_config.json')) as Map;
      final root = (config['packages'] as List).cast<Map>().firstWhere((p) => p['name'] == 'share_plus')['rootUri'] as String;
      final kt = File.fromUri(Uri.parse('$root/android/src/main/kotlin/dev/fluttercommunity/plus/share/Share.kt'));
      expect(kt.readAsStringSync(), contains('File(getContext().cacheDir, "${DebugLogPolicy.sharePlusCacheDirName}")'));
    });
  });

  group('내보내기 버튼', () {
    final button = find.byKey(const ValueKey('wake-log-export'));

    Future<void> open(WidgetTester tester, WakeLog log,
        {required Future<int> Function(WakeLog) export, Future<void> Function()? cleanup}) async {
      final state =
          AppState(store: LocalStore(MemoryStore()), sync: null, loadRules: () async => rules, appVersion: '1.0.0');
      await tester.pumpWidget(AppScope(
        state: state,
        child: MaterialApp(
          home: Scaffold(
            body: ListView(children: [
              WakeLogSection(log: log, export: export, cleanup: cleanup ?? () async {}),
              for (var i = 0; i < 100; i++) const SizedBox(height: 100),
            ]),
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    Future<WakeLog> filled() async {
      final kv = MemoryStore();
      kv.values[WakeLog.debugKey] = jsonEncode([
        WakeLogEntry(at: at, cause: WakeCause.location, spots: const [
          WakeSpotEvent(event: 'SpotShown(toast)', codes: ['6-2', '5'], distanceM: 83.4),
        ]).toJson(),
      ]);
      return WakeLog(kv, ports: MemoryPortDirectory());
    }

    testWidgets('기록이 없으면 꺼져 있다', (tester) async {
      await open(tester, WakeLog(MemoryStore()), export: (_) async => fail('부르면 안 된다'));
      expect(tester.widget<OutlinedButton>(button).onPressed, isNull);
    });

    testWidgets('누르면 한 번 내보내고, 하는 동안 꺼지고, 결과를 보인다', (tester) async {
      final done = Completer<int>();
      final log = await filled();
      final calls = <WakeLog>[];
      await open(tester, log, export: (l) {
        calls.add(l);
        return done.future;
      });
      expect(find.textContaining('지점 6-2/5 SpotShown(toast) 83m'), findsOneWidget);
      await tester.tap(button);
      await tester.pump();
      expect(tester.widget<OutlinedButton>(button).onPressed, isNull);
      done.complete(1);
      await tester.pumpAndSettle();
      expect(calls, [log]);
      expect(find.textContaining('기록 1건'), findsOneWidget);
      expect(tester.widget<OutlinedButton>(button).onPressed, isNotNull);
    });

    testWidgets('실패하면 이유를 보이고 다시 누를 수 있다', (tester) async {
      await open(tester, await filled(), export: (_) async => throw StateError('x'));
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(find.textContaining('내보내기 실패'), findsOneWidget);
      expect(tester.widget<OutlinedButton>(button).onPressed, isNotNull);
    });

    testWidgets('정리는 화면을 열 때 한 번만 한다 (스크롤해도 다시 하지 않는다)', (tester) async {
      var n = 0;
      await open(tester, await filled(), export: (_) async => 0, cleanup: () async => n++);
      expect(n, 1);
      await tester.drag(find.byType(ListView), const Offset(0, -5000));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, 9000));
      await tester.pumpAndSettle();
      expect(button, findsOneWidget);
      expect(n, 1);
    });
  });
}

/// 읽기·쓰기 사이에 다른 쪽이 끼어들 틈이 있는 저장소.
class _SlowStore extends MemoryStore {
  @override
  Future<String?> getString(String key) async {
    final v = await super.getString(key);
    await Future<void>.delayed(const Duration(milliseconds: 2));
    return v;
  }
}

/// 쓰기가 늘 실패하는 저장소.
class _FailingLogStore extends MemoryStore {
  var writes = 0;
  @override
  Future<void> setString(String key, String value) async {
    writes++;
    throw StateError('write');
  }
}

/// 쓰기가 끝나지 않는 저장소.
class _HangingLogStore extends MemoryStore {
  @override
  Future<void> setString(String key, String value) => Completer<void>().future;
}

class _StopHost implements BackgroundHost {
  _StopHost(this.onStop);
  final void Function() onStop;
  @override
  Future<void> stopLocationService() async => onStop();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
