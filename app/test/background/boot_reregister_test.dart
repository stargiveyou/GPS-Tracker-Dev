// 재부팅·앱 업데이트 뒤 재등록(기술 보완 4)과 위치 서비스 시작 실패 처리(기술 보완 5) (M4 C2·C3).
//   - Dart: runBootTask(bootMain 본문)가 켠 코스의 구역을 앱과 같은 함수·rules로 다시 계산해 등록하고, 다시 시도 여부를
//     bootDone{retry}로 네이티브에 알린다. 무엇이 실패해도 bootDone은 꼭 보낸다.
//   - Dart: runRecordTask(recordWakeMain 본문)가 네이티브의 시작 실패를 깨우기 기록에 남긴다 (좌표 없음).
//   - 네이티브 소스 점검: 이 PC에서 Kotlin 단위 테스트를 돌릴 수 없어(JUnit·Robolectric 없음) 소스와 매니페스트를 읽어
//     지켜야 할 규칙을 본다 (부팅에서 포그라운드 서비스를 시작하지 않음, LOCKED_BOOT_COMPLETED 없음, 채널 이름 일치 등).
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:proximity_guide/background/background_main.dart';
import 'package:proximity_guide/background/channels.dart';
import 'package:proximity_guide/background/tour_zone.dart';
import 'package:proximity_guide/background/wake_log.dart';
import 'package:proximity_guide/data/local_store.dart';

import '../judge/synth.dart';
import 'background_test.dart' show channel;

const kt = 'android/app/src/main/kotlin/com/huskyworks/proximityguide';
String src(String f) => File('$kt/$f').readAsStringSync();

/// 네이티브 흉내: 받은 호출을 남기고, ready에 [readyResult]를 돌려주고, registerZone은 [zoneError]가 있으면 실패.
class NativeFake {
  NativeFake({this.readyResult = 'boot', this.zoneError});
  final Object? readyResult;
  final PlatformException? zoneError;
  final calls = <MethodCall>[];

  void install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'ready':
          return readyResult;
        case 'registerZone':
          if (zoneError != null) throw zoneError!;
          return null;
        default:
          return null;
      }
    });
  }

  List<String> get methods => [for (final c in calls) c.method];
  bool? get retry => (calls.lastWhere((c) => c.method == 'bootDone').arguments as Map)['retry'] as bool?;
}

class _ThrowingStore extends MemoryStore {
  @override
  Future<String?> getString(String key) => Future.error(StateError('읽기 실패'));
}

Future<MemoryStore> tourKv() async {
  final kv = MemoryStore();
  final store = LocalStore(kv);
  await store.saveBundle(exampleBundle);
  await store.saveActiveCourseId(exampleCourse.id);
  return kv;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

  Future<NativeFake> boot(KeyValueStore kv, {Object? ready = 'boot', PlatformException? zoneError,
      Future<dynamic> Function()? loadRulesOverride}) async {
    final fake = NativeFake(readyResult: ready, zoneError: zoneError)..install();
    await runBootTask(
      host: MethodChannelBackgroundHost(channel),
      kv: kv,
      loadRules: () async {
        if (loadRulesOverride != null) await loadRulesOverride();
        return rules;
      },
    );
    return fake;
  }

  group('재부팅·앱 업데이트 뒤 재등록 (runBootTask)', () {
    test('켠 코스가 있으면 앱과 같은 함수·rules로 계산한 구역만 등록하고(위치 추적 시작 없음) 다시 시도하지 않는다', () async {
      final kv = await tourKv();
      final fake = await boot(kv);
      expect(fake.methods, ['ready', 'registerZone', 'bootDone'], reason: 'stopLocationService·위치 시작 같은 다른 호출 없음');
      final args = fake.calls[1].arguments as Map;
      final z = tourZoneForCourse(exampleCourse, rules)!;
      expect([args['lat'], args['lng'], args['radiusM'], args['restart']], [z.lat, z.lng, z.radiusM, false]);
      expect(fake.retry, isFalse);
      final log = await WakeLog(kv).load();
      expect(log.single.cause, WakeCause.boot);
      expect(log.single.note, 'zone_registered');
    });

    test('앱 업데이트(app_updated)로 깨어나면 기록 원인이 app_updated다', () async {
      final kv = await tourKv();
      final fake = await boot(kv, ready: 'app_updated');
      expect(fake.methods, contains('registerZone'));
      expect((await WakeLog(kv).load()).single.cause, WakeCause.appUpdated);
    });

    test('켠 코스가 없으면 아무것도 등록하지 않고 다시 시도하지 않는다', () async {
      final kv = MemoryStore();
      await LocalStore(kv).saveBundle(exampleBundle);
      final fake = await boot(kv);
      expect(fake.methods, ['ready', 'bootDone']);
      expect(fake.retry, isFalse);
      expect((await WakeLog(kv).load()).single.note, 'no_active_course');
    });

    test('앱 데이터를 지운 뒤(저장소가 비어 있음)에도 할 일이 없다', () async {
      final kv = MemoryStore();
      final fake = await boot(kv);
      expect(fake.methods, ['ready', 'bootDone']);
      expect(fake.retry, isFalse);
      expect(kv.values.keys.toSet().difference({WakeLog.debugKey}), isEmpty, reason: '새 키를 만들지 않는다');
    });

    test('Play 서비스가 아직 준비되지 않아 등록이 실패하면(unavailable) 다시 시도한다', () async {
      final kv = await tourKv();
      final fake = await boot(kv, zoneError: PlatformException(code: 'unavailable', message: 'GEOFENCE_NOT_AVAILABLE'));
      expect(fake.retry, isTrue);
      expect((await WakeLog(kv).load()).single.note, 'zone_failed:unavailable');
    });

    test('권한이 없어 등록이 실패하면 다시 시도하지 않는다 (사용자가 고쳐야 한다)', () async {
      final kv = await tourKv();
      final fake = await boot(kv, zoneError: PlatformException(code: 'permission', message: 'background_location'));
      expect(fake.retry, isFalse);
    });

    test('저장소를 읽지 못하면 다시 시도하고, bootDone은 꼭 보낸다', () async {
      final fake = await boot(_ThrowingStore());
      expect(fake.methods.last, 'bootDone');
      expect(fake.retry, isTrue);
    });

    test('판정 상수를 읽지 못해도 bootDone(retry)을 보낸다 (엔진이 남지 않게)', () async {
      final fake = await boot(await tourKv(), loadRulesOverride: () async => throw StateError('asset'));
      expect(fake.methods, ['ready', 'bootDone']);
      expect(fake.retry, isTrue);
    });
  });

  group('위치 서비스 시작 실패 기록 (runRecordTask, 디버그 빌드)', () {
    test('네이티브가 넘긴 원인을 깨우기 기록에 남기고 끝낸다', () async {
      final kv = MemoryStore();
      final fake = NativeFake(readyResult: {'cause': 'geofence_enter', 'note': 'fgs_start_failed:no_background_location'})
        ..install();
      await runRecordTask(channel: channel, kv: kv);
      expect(fake.methods, ['ready', 'bootDone']);
      final e = (await WakeLog(kv).load()).single;
      expect(e.cause, WakeCause.geofenceEnter);
      expect(e.note, 'fgs_start_failed:no_background_location');
      expect(e.zoneDistanceM, isNull);
      expect(e.accuracyM, isNull);
    });

    test('메모에서 숫자와 점은 지운다 (좌표가 섞여도 남지 않는다)', () {
      expect(sanitizeWakeNote('fgs_start_failed:37.5665,126.9780'), 'fgs_start_failed:');
      expect(sanitizeWakeNote('x' * 200), hasLength(80));
    });

    test('ready가 이상한 값을 돌려줘도 bootDone은 보낸다', () async {
      final fake = NativeFake(readyResult: 42)..install();
      await runRecordTask(channel: channel, kv: MemoryStore());
      expect(fake.methods.last, 'bootDone');
    });
  });

  group('네이티브 소스 점검 (Android)', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();

    test('채널의 원인·진입점 이름이 Dart와 같다', () {
      final channels = src('Channels.kt');
      for (final c in [WakeCause.geofenceEnter, WakeCause.geofenceExit, WakeCause.boot, WakeCause.appUpdated,
          WakeCause.serviceRestart]) {
        expect(channels, contains('"${c.wire}"'), reason: c.name);
      }
      expect(channels, contains('ENTRY_BOOT = "$bootEntrypoint"'));
      expect(channels, contains('ENTRY_RECORD = "$recordEntrypoint"'));
      expect(channels, contains('ENTRY_BACKGROUND = "$backgroundEntrypoint"'));
    });

    test('부팅·앱 업데이트에서는 구역 재등록 작업만 예약하고 포그라운드 서비스를 시작하지 않는다 (Android 15)', () {
      final boot = src('BootReceiver.kt');
      final job = src('ZoneReregisterJob.kt');
      final task = src('HeadlessTask.kt');
      for (final s in [boot, job, task]) {
        expect(s, isNot(contains('startForegroundService')));
        expect(s, isNot(contains('TourLocationService.start(')));
      }
      expect(boot, contains('ACTION_BOOT_COMPLETED'));
      expect(boot, contains('ACTION_MY_PACKAGE_REPLACED'));
      expect(boot, contains('ZoneReregisterJob.schedule('));
      expect(job, contains('Channels.ENTRY_BOOT'));
      expect(task, contains('restart = false'));
    });

    test('재등록 작업: 지금 작업을 끝낸 뒤 다음 시도를 예약하고, 시스템이 멈춰도 시도 횟수를 올린다 (상한 있음)', () {
      final job = src('ZoneReregisterJob.kt');
      final onStart = job.substring(job.indexOf('override fun onStartJob'), job.indexOf('override fun onStopJob'));
      expect(onStart.indexOf('jobFinished(params, false)'), lessThan(onStart.indexOf('retryLater(')),
          reason: '같은 JOB_ID로 먼저 예약하면 돌고 있는 작업에 onStopJob이 끼어든다');
      final onStop = job.substring(job.indexOf('override fun onStopJob'), job.indexOf('private fun retryLater'));
      expect(onStop, contains('retryLater('));
      expect(onStop, contains('return false'), reason: 'true면 같은 extras로 다시 돌아 시도 횟수가 오르지 않는다');
      expect(onStop, isNot(contains('return true')));
      final retry = job.substring(job.indexOf('private fun retryLater'));
      expect(retry, contains('retryDelayMs(attempt)'));
      expect(retry, contains('attempt + 1'));
      expect(job, contains('const val MAX_ATTEMPTS = 5'));
    });

    test('LOCKED_BOOT_COMPLETED는 받지 않는다 (Direct Boot 전에는 저장소를 읽을 수 없다)', () {
      expect(manifest, isNot(contains('android.intent.action.LOCKED_BOOT_COMPLETED')));
      expect(manifest, isNot(contains('directBootAware="true"')));
      expect(manifest, contains('android.intent.action.BOOT_COMPLETED'));
      expect(manifest, contains('android.intent.action.MY_PACKAGE_REPLACED'));
      expect(manifest, contains('android.permission.RECEIVE_BOOT_COMPLETED'));
    });

    test('재등록 작업은 시스템만 묶을 수 있다', () {
      final i = manifest.indexOf('android:name=".ZoneReregisterJob"');
      expect(i, greaterThan(0));
      final decl = manifest.substring(i, manifest.indexOf('/>', i));
      expect(decl, contains('android.permission.BIND_JOB_SERVICE'));
    });

    test('위치 포그라운드 서비스: type=location, FOREGROUND_SERVICE_LOCATION, 시작 전 조건 확인, 실패 알림', () {
      expect(manifest, contains('android.permission.FOREGROUND_SERVICE_LOCATION'));
      expect(manifest, contains('android:foregroundServiceType="location"'));
      final svc = src('TourLocationService.kt');
      final start = svc.substring(svc.indexOf('fun start('), svc.indexOf('fun notifyExit('));
      expect(start.indexOf('StartFailure.preflight'), lessThan(start.indexOf('ContextCompat.startForegroundService')),
          reason: '조건이 안 맞으면 startForegroundService를 부르지 않는다 (startForeground를 못 부르면 시스템이 앱을 멈춘다)');
      expect(start, contains('catch (e: IllegalStateException)'), reason: 'ForegroundServiceStartNotAllowedException');
      expect(start, contains('catch (e: SecurityException)'));
      expect(svc, contains('StartFailure.report(this'));
      final geo = src('GeofenceReceiver.kt');
      expect(geo, contains('StartFailure.report('));
      expect(geo, contains('goAsync()'));
    });

    test('네이티브 로그에 좌표를 남기지 않는다', () {
      for (final f in Directory(kt).listSync().whereType<File>().where((f) => f.path.endsWith('.kt'))) {
        for (final line in f.readAsLinesSync()) {
          if (!line.contains('Log.')) continue;
          expect(line, isNot(matches(RegExp(r'\$\{?(lat|lng|latitude|longitude|loc|zone)\b'))),
              reason: '${f.path}: $line');
        }
      }
    });
  });
}
