// 화면 상태
//   - 코스를 켠 시각 저장 (active_course_started_at, Husky 승인 2026-12-13).
//     켜면 지금 시각, 다른 코스로 바꾸면 새 시각, 끄면 지운다.
//   - 동기화 중 코스 켜기: 동기화를 기다린 뒤 새 bundle로 구역을 등록한다. 새 bundle에 코스가 없으면 켜지 않고 알린다.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:proximity_guide/app_state.dart';
import 'package:proximity_guide/background/channels.dart';
import 'package:proximity_guide/background/tour_zone.dart';
import 'package:proximity_guide/config/rules_loader.dart';
import 'package:proximity_guide/config/sync_policy.dart';
import 'package:proximity_guide/data/bundle.dart';
import 'package:proximity_guide/data/local_store.dart';
import 'package:proximity_guide/judge/from_bundle.dart';
import 'package:proximity_guide/net/api_client.dart';
import 'package:proximity_guide/net/media_cache.dart';
import 'package:proximity_guide/net/sync_service.dart';

Map<String, dynamic> fixtureJson() =>
    jsonDecode(File('test/fixtures/hongseong_bundle.json').readAsStringSync()) as Map<String, dynamic>;

/// sync()가 부를 때마다 다음 Completer를 기다린다. 테스트가 언제 끝낼지 정한다.
class GatedSync implements SyncService {
  final gates = <Completer<SyncResult>>[];
  var calls = 0;

  @override
  Future<SyncResult> sync() {
    calls++;
    final c = Completer<SyncResult>();
    gates.add(c);
    return c.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const locationChannel = MethodChannel(locationChannelName);

/// 화면 채널 registerZone 호출을 받아 둔다.
List<Map<Object?, Object?>> installZoneMock() {
  final zones = <Map<Object?, Object?>>[];
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(locationChannel,
      (call) async {
    switch (call.method) {
      case 'getPermissionStatus':
        return {'location': 'always', 'precise': true, 'serviceEnabled': true};
      case 'registerZone':
        zones.add(call.arguments as Map<Object?, Object?>);
      case 'unregisterZone':
        zones.add(const {'unregister': true});
    }
    return null;
  });
  return zones;
}

/// 저장된 bundle(버전 1)로 시작하고, 첫 동기화는 바로 끝낸 AppState. 다음 sync() 부터는 테스트가 끝낸다.
Future<(AppState, GatedSync, LocalStore)> startedState(
    {DateTime Function()? now, Duration Function()? elapsed, Bundle? cachedBundle}) async {
  final store = LocalStore(MemoryStore());
  final cached = cachedBundle ?? Bundle.fromJson(fixtureJson());
  await store.saveBundle(cached);
  final sync = GatedSync();
  final state = AppState(
    store: store,
    sync: sync,
    loadRules: loadRules,
    appVersion: '1.0.0',
    platform: MethodChannelLocationPlatform(locationChannel),
    now: now,
    elapsed: elapsed,
  );
  final init = state.init();
  // init이 부른 첫 동기화: 변경 없음.
  await pumpUntil(() => sync.gates.isNotEmpty);
  sync.gates.removeAt(0).complete(SyncResult(SyncStatus.upToDate, bundle: cached));
  await init;
  return (state, sync, store);
}

Future<void> pumpUntil(bool Function() cond) async {
  for (var i = 0; i < 100 && !cond(); i++) {
    await Future<void>.delayed(Duration.zero);
  }
  expect(cond(), isTrue, reason: '기다린 조건이 오지 않음');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('코스를 켜면 켠 시각을 저장하고, 바꾸면 새 시각, 끄면 지운다', () async {
    final j = fixtureJson();
    final g = (j['groups'] as List).first as Map<String, dynamic>;
    j['groups'] = [
      g,
      Map<String, dynamic>.of(g)
        ..['id'] = 'course-copy'
        ..['sort_order'] = 2,
    ];
    final store = LocalStore(MemoryStore());
    await store.saveBundle(Bundle.fromJson(j));
    var clock = DateTime.utc(2026, 12, 13, 9);
    final state = AppState(store: store, sync: null, loadRules: loadRules, appVersion: '1.0.0', now: () => clock);
    await state.init();

    await state.enableCourse('course-hongseong');
    expect(await store.loadCourseStartedAt(), DateTime.utc(2026, 12, 13, 9));
    expect(state.courseStartedAt, DateTime.utc(2026, 12, 13, 9));

    clock = DateTime.utc(2026, 12, 13, 11);
    await state.enableCourse('course-copy');
    expect(await store.loadCourseStartedAt(), DateTime.utc(2026, 12, 13, 11));

    await state.disableCourse();
    expect(await store.loadCourseStartedAt(), isNull);
    expect(state.courseStartedAt, isNull);
  });

  group('동기화 중 코스 켜기', () {
    tearDown(() =>
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(locationChannel, null));

    test('동기화가 끝날 때까지 기다린 뒤 새 bundle의 지점으로 구역을 등록한다', () async {
      final zones = installZoneMock();
      final (state, sync, store) = await startedState();

      final syncing = state.syncNow();
      expect(sync.calls, 2);
      final enabling = state.enableCourse('course-hongseong');
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      // 동기화가 끝나기 전에는 켜지도 등록하지도 않는다.
      expect(state.activeCourseId, isNull);
      expect(zones, isEmpty);

      // 새 bundle: 첫 지점(9)을 북쪽으로 약 5.5km 옮겨 지점 범위의 북쪽 끝으로 만든다. 구역 중심이 바뀐다.
      final j = fixtureJson()..['version'] = 2;
      final g = (j['groups'] as List).first as Map<String, dynamic>;
      final first = (g['spots'] as List).first as Map<String, dynamic>;
      first['lat'] = (first['lat'] as num) + 0.05;
      final fresh = Bundle.fromJson(j);
      final oldZone = tourZoneForCourse(judgeCourseFromGroup(state.bundle!.group('course-hongseong')!), state.rules!);
      sync.gates.single.complete(SyncResult(SyncStatus.updated, bundle: fresh));
      await syncing;
      await enabling;

      expect(state.bundle!.version, 2);
      expect(state.activeCourseId, 'course-hongseong');
      expect(await store.loadActiveCourseId(), 'course-hongseong');
      expect(zones, hasLength(1));
      final newZone = state.activeZone!;
      expect(zones.single['lat'], newZone.lat);
      expect(zones.single['restart'], isTrue);
      expect(newZone.lat, isNot(oldZone!.lat), reason: '옛 bundle의 구역으로 등록하면 안 된다');
      expect(state.courseNotice, isNull);
    });

    test('새 bundle에서 그 코스가 빠졌으면 켜지 않고 화면에 알린다', () async {
      final zones = installZoneMock();
      final (state, sync, store) = await startedState();

      final syncing = state.syncNow();
      final enabling = state.enableCourse('course-hongseong');
      final j = fixtureJson()
        ..['version'] = 2
        ..['groups'] = <Object>[];
      sync.gates.single.complete(SyncResult(SyncStatus.updated, bundle: Bundle.fromJson(j)));
      await syncing;
      await enabling;

      expect(state.activeCourseId, isNull);
      expect(await store.loadActiveCourseId(), isNull);
      expect(await store.loadCourseStartedAt(), isNull);
      expect(zones, isEmpty);
      expect(state.courseNotice, AppState.courseUnavailableNotice);
      state.clearCourseNotice();
      expect(state.courseNotice, isNull);
    });

    test('동기화가 실패하면 저장된 bundle로 켠다', () async {
      final zones = installZoneMock();
      final (state, sync, _) = await startedState();
      final syncing = state.syncNow();
      final enabling = state.enableCourse('course-hongseong');
      sync.gates.single.complete(SyncResult(SyncStatus.failed, bundle: state.bundle, error: 'offline'));
      await syncing;
      await enabling;
      expect(state.activeCourseId, 'course-hongseong');
      expect(zones, hasLength(1));
    });

    test('동기화 중에 다시 동기화를 불러도 요청은 한 번이다', () async {
      installZoneMock();
      final (state, sync, _) = await startedState();
      final a = state.syncNow();
      final b = state.syncNow();
      expect(sync.calls, 2); // init 때 한 번 + 지금 한 번
      sync.gates.single.complete(SyncResult(SyncStatus.upToDate, bundle: state.bundle));
      await Future.wait([a, b]);
      expect(state.loading, isFalse);
    });

    test('앱을 켰을 때 저장된 켠 코스가 bundle에 없으면 끄고 알린다', () async {
      final store = LocalStore(MemoryStore());
      await store.saveBundle(Bundle.fromJson(fixtureJson()));
      await store.saveActiveCourseId('course-gone');
      final state = AppState(store: store, sync: null, loadRules: loadRules, appVersion: '1.0.0');
      await state.init();
      expect(state.activeCourseId, isNull);
      expect(await store.loadActiveCourseId(), isNull);
      expect(state.courseNotice, AppState.courseRemovedNotice);
    });
  });

  group('동기화 시점 (M3 B2)', () {
    tearDown(() =>
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(locationChannel, null));

    test('앱이 다시 앞으로 오면 동기화한다 (마지막 동기화 뒤 최소 간격이 지났을 때)', () async {
      installZoneMock();
      var mono = Duration.zero;
      final (state, sync, _) = await startedState(elapsed: () => mono);
      expect(sync.calls, 1); // 앱 실행 때

      mono += SyncPolicy.resumeMinInterval;
      final f = state.syncOnResume();
      expect(sync.calls, 2);
      sync.gates.single.complete(SyncResult(SyncStatus.upToDate, bundle: state.bundle));
      await f;
      expect(sync.calls, 2);
    });

    test('최소 간격 안에 여러 번 앞으로 와도 요청을 보내지 않는다', () async {
      installZoneMock();
      var mono = Duration.zero;
      final (state, sync, _) = await startedState(elapsed: () => mono);
      for (var i = 0; i < 5; i++) {
        mono += SyncPolicy.resumeMinInterval ~/ 10;
        await state.syncOnResume();
      }
      expect(sync.calls, 1, reason: '앱 실행 때 한 번뿐');
    });

    test('동기화가 도는 중에 앞으로 오면 새로 보내지 않고 그것과 합친다', () async {
      installZoneMock();
      var mono = Duration.zero;
      final (state, sync, _) = await startedState(elapsed: () => mono);
      mono += SyncPolicy.resumeMinInterval * 2;
      final a = state.syncOnResume();
      final b = state.syncOnResume();
      final c = state.syncNow();
      expect(sync.calls, 2);
      sync.gates.single.complete(SyncResult(SyncStatus.upToDate, bundle: state.bundle));
      await Future.wait([a, b, c]);
      expect(sync.calls, 2);
      expect(state.loading, isFalse);
    });

    test('투어 중(코스를 켜 둔 동안)에는 앞으로 와도 동기화하지 않는다', () async {
      installZoneMock();
      var mono = Duration.zero;
      final (state, sync, _) = await startedState(elapsed: () => mono);
      final enabling = state.enableCourse('course-hongseong');
      sync.gates.last.complete(SyncResult(SyncStatus.upToDate, bundle: state.bundle));
      await enabling;
      expect(state.activeCourseId, 'course-hongseong');
      final calls = sync.calls;

      mono += SyncPolicy.resumeMinInterval * 10;
      await state.syncOnResume();
      await state.syncNow();
      expect(sync.calls, calls);
      expect(state.canSync, isFalse);
    });

    test('저장소를 다 읽기 전에 온 resumed는 동기화하지 않는다 (켠 코스를 아직 모름)', () async {
      final store = LocalStore(MemoryStore());
      await store.saveBundle(Bundle.fromJson(fixtureJson()));
      await store.saveActiveCourseId('course-hongseong');
      final sync = GatedSync();
      final state = AppState(store: store, sync: sync, loadRules: loadRules, appVersion: '1.0.0');
      await state.syncOnResume();
      expect(sync.calls, 0);
      await state.init();
      expect(sync.calls, 0, reason: '켠 코스가 있으니 앱 실행 때도 동기화하지 않는다');
    });

    test("'안내 시작'을 누르면 먼저 동기화하고, 끝난 뒤 새 bundle로 켠다 (최소 간격과 무관)", () async {
      final zones = installZoneMock();
      final (state, sync, _) = await startedState();
      final enabling = state.enableCourse('course-hongseong');
      await pumpUntil(() => sync.calls == 2);
      expect(state.activeCourseId, isNull);
      expect(zones, isEmpty);
      final fresh = Bundle.fromJson(fixtureJson()..['version'] = 2);
      sync.gates.last.complete(SyncResult(SyncStatus.updated, bundle: fresh));
      await enabling;
      expect(state.bundle!.version, 2);
      expect(state.activeCourseId, 'course-hongseong');
      expect(zones, hasLength(1));
    });

    test('다른 코스로 바꾸면 켜 둔 코스를 먼저 끄고(이전 투어 끝) 동기화한 뒤 새 코스를 켠다', () async {
      final zones = installZoneMock();
      final j = fixtureJson();
      final g = (j['groups'] as List).first as Map<String, dynamic>;
      j['groups'] = [
        g,
        Map<String, dynamic>.of(g)
          ..['id'] = 'course-copy'
          ..['sort_order'] = 2,
      ];
      final two = Bundle.fromJson(j);
      final (state, sync, store) = await startedState(cachedBundle: two);

      final first = state.enableCourse('course-hongseong');
      sync.gates.last.complete(SyncResult(SyncStatus.upToDate, bundle: two));
      await first;
      zones.clear();

      final switching = state.enableCourse('course-copy');
      await pumpUntil(() => sync.calls == 3);
      // 동기화가 도는 동안: 이전 코스는 꺼져 있고 구역은 내려가 있다.
      expect(state.activeCourseId, isNull);
      expect(await store.loadActiveCourseId(), isNull);
      expect(zones, [const {'unregister': true}]);
      sync.gates.last.complete(SyncResult(SyncStatus.upToDate, bundle: two));
      await switching;
      expect(state.activeCourseId, 'course-copy');
      expect(zones.last['restart'], isTrue);
    });

    test('앱 버전이 낮다는 결과는 다음 동기화가 실패해도 유지한다', () async {
      installZoneMock();
      final (state, sync, _) = await startedState();
      expect(state.appOutdated, isFalse);
      var f = state.syncNow();
      sync.gates.last.complete(
          SyncResult(SyncStatus.outdated, bundle: state.bundle, appOutdated: true, minAppVersion: '2.0.0'));
      await f;
      expect(state.appOutdated, isTrue);
      expect(state.minAppVersion, '2.0.0');
      expect(state.shouldShowUpdateNotice, isTrue);
      state.markUpdateNoticeShown();
      expect(state.shouldShowUpdateNotice, isFalse);
      expect(state.bundle, isNotNull, reason: '저장된 bundle로 계속 쓴다');

      f = state.syncNow();
      sync.gates.last.complete(SyncResult(SyncStatus.failed, bundle: state.bundle, error: 'offline'));
      await f;
      expect(state.appOutdated, isTrue);

      f = state.syncNow();
      sync.gates.last.complete(SyncResult(SyncStatus.upToDate, bundle: state.bundle, minAppVersion: '1.0.0'));
      await f;
      expect(state.appOutdated, isFalse);
    });

    test('앞으로 올 때의 최소 간격은 단조 시계로 잰다 (기기 시각을 바꿔도 영향 없음)', () async {
      installZoneMock();
      var mono = Duration.zero;
      var wall = DateTime.utc(2026, 12, 13, 9);
      final (state, sync, _) = await startedState(now: () => wall, elapsed: () => mono);
      // 기기 시각을 하루 뒤로 돌려도 단조 시계가 그대로면 건너뛴다.
      wall = wall.add(const Duration(days: 1));
      await state.syncOnResume();
      expect(sync.calls, 1);
      // 기기 시각을 앞으로 당겨도 단조 시계로 간격이 지났으면 동기화한다.
      wall = wall.subtract(const Duration(days: 2));
      mono += SyncPolicy.resumeMinInterval;
      final f = state.syncOnResume();
      expect(sync.calls, 2);
      sync.gates.last.complete(SyncResult(SyncStatus.upToDate, bundle: state.bundle));
      await f;
    });

    test('저장소를 읽다 실패하면 이번 실행에서는 어떤 동기화도 하지 않는다 (켠 코스를 모름)', () async {
      final kv = _FailingKeyStore(failKey: LocalStore.keyActiveCourse);
      final store = LocalStore(kv);
      await store.saveBundle(Bundle.fromJson(fixtureJson()));
      final sync = GatedSync();
      var mono = Duration.zero;
      final state =
          AppState(store: store, sync: sync, loadRules: loadRules, appVersion: '1.0.0', elapsed: () => mono);
      await state.init();
      expect(state.error, isNotNull);
      expect(state.canSync, isFalse);
      mono += SyncPolicy.resumeMinInterval * 10;
      await state.syncOnResume();
      await state.syncNow();
      expect(sync.calls, 0, reason: '앱 실행, 앞으로 올 때, 직접 동기화 모두 건너뛴다');
    });

    test('동기화가 예외를 던져도 syncNow는 던지지 않고 lastSync를 failed로 남긴다', () async {
      final store = LocalStore(MemoryStore());
      await store.saveBundle(Bundle.fromJson(fixtureJson()));
      final state = AppState(store: store, sync: _ThrowingSync(), loadRules: loadRules, appVersion: '1.0.0');
      await state.init();
      expect(state.lastSync!.status, SyncStatus.failed);
      expect(state.lastSync!.error, isA<StateError>());
      expect(state.bundle, isNotNull, reason: '저장된 bundle로 계속');
      expect(state.loading, isFalse);
      await state.syncNow();
      expect(state.lastSync!.status, SyncStatus.failed);
    });

    test("'안내 켜기'를 연타해도 동기화·구역 등록은 한 번이고 켠 시각을 덮어쓰지 않는다", () async {
      final zones = installZoneMock();
      var wall = DateTime.utc(2026, 12, 13, 9);
      final (state, sync, store) = await startedState(now: () => wall);
      final a = state.enableCourse('course-hongseong');
      expect(state.enabling, isTrue);
      wall = wall.add(const Duration(seconds: 1));
      final b = state.enableCourse('course-hongseong');
      final c = state.enableCourse('course-other');
      await pumpUntil(() => sync.calls == 2);
      sync.gates.last.complete(SyncResult(SyncStatus.upToDate, bundle: state.bundle));
      await Future.wait([a, b, c]);
      expect(sync.calls, 2);
      expect(zones.where((z) => z['restart'] == true), hasLength(1));
      expect(state.activeCourseId, 'course-hongseong');
      expect(state.enabling, isFalse);
      // 켠 시각은 첫 호출의 것이 아니라 동기화가 끝난 뒤 한 번 정해진다. 덮어쓰이지 않았는지만 본다.
      final startedAt = state.courseStartedAt;
      wall = wall.add(const Duration(minutes: 1));
      await state.enableCourse('course-hongseong'); // 이미 켠 코스: 아무것도 하지 않는다
      expect(state.courseStartedAt, startedAt);
      expect(await store.loadCourseStartedAt(), startedAt);
      expect(zones.where((z) => z['restart'] == true), hasLength(1));
    });

    test('동기화가 실패했고 저장된 bundle에도 코스가 없으면 연결 문구를 띄운다', () async {
      installZoneMock();
      final (state, sync, _) = await startedState();
      final f = state.enableCourse('course-not-cached');
      await pumpUntil(() => sync.calls == 2);
      sync.gates.last.complete(SyncResult(SyncStatus.failed, bundle: state.bundle, error: 'offline'));
      await f;
      expect(state.activeCourseId, isNull);
      expect(state.courseNotice, AppState.courseOfflineNotice);
    });

    test('B2·B7 흐름(동기화, outdated, 바꾸기, 시간 초과, 사진 받기·지우기)을 거쳐도 저장소에는 정해진 키만 남는다',
        () async {
      final tmp = Directory.systemTemp.createTempSync('b7_keys');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final j = twoCoursesWithImages();
      var version = 4;
      var minApp = '1.0.0';
      var slow = false;
      final mediaRequests = <http.Request>[];
      final client = MockClient((req) async {
        if (req.url.path.startsWith('/media/')) {
          mediaRequests.add(req);
          return http.Response.bytes([1, 2], 200, headers: {'content-type': 'image/jpeg'});
        }
        if (slow) await Future<void>.delayed(const Duration(milliseconds: 100));
        if (req.url.path == '/api/version') {
          return http.Response(jsonEncode({'version': version, 'min_app_version': minApp}), 200);
        }
        final body = Map<String, dynamic>.of(j)
          ..['version'] = version
          ..['min_app_version'] = minApp;
        return http.Response.bytes(utf8.encode(jsonEncode(body)), 200, headers: {'etag': '"v$version"'});
      });
      final kv = MemoryStore();
      final store = LocalStore(kv);
      final api = ApiClient(baseUrl: 'https://example.ngrok-free.app', client: client);
      final sync = SyncService(
        api: api,
        store: store,
        appVersion: '1.0.0',
        totalTimeout: const Duration(milliseconds: 30),
      );
      final media = MediaCache(fetch: api.getMedia, directory: () async => Directory('${tmp.path}/media'));
      var mono = Duration.zero;
      final state = AppState(
          store: store, sync: sync, media: media, loadRules: loadRules, appVersion: '1.0.0', elapsed: () => mono);

      await state.init(); // 동기화: updated (사진은 받지 않는다)
      expect(state.lastSync!.status, SyncStatus.updated);
      expect(mediaRequests, isEmpty, reason: '동기화 때 모든 코스 사진을 받지 않는다');

      mono += SyncPolicy.resumeMinInterval;
      minApp = '9.0.0';
      version = 5;
      await state.syncOnResume(); // outdated
      expect(state.lastSync!.status, SyncStatus.outdated);

      minApp = '1.0.0';
      await state.enableCourse('course-hongseong'); // 안내 시작: updated, 사진 미리 받기
      await state.mediaPrefetch!.done;
      await state.enableCourse('course-copy'); // 바꾸기: 끄고 동기화(upToDate) 뒤 켬, 새 코스 사진
      expect(state.activeCourseId, 'course-copy');
      await state.mediaPrefetch!.done;
      expect(mediaRequests.map((r) => r.url.path).toSet(),
          {for (final p in mediaPathsOf(state.bundle!.groups)) '/media/$p'});
      expect(mediaRequests.every((r) => r.headers[ngrokSkipHeader] == '1'), isTrue);
      await state.chooseDestination(state.activeCourse!.spots.last.id);
      await state.disableCourse();

      // 사진 하나를 묶음에서 빼면 다음 동기화 뒤 캐시에서 지운다.
      final dropped = 'spots/copy/1.jpg';
      final copySpots = ((j['groups'] as List)[1] as Map<String, dynamic>)['spots'] as List;
      (copySpots.first as Map<String, dynamic>)['images'] = <Object>[];
      version = 6;
      await state.syncNow();
      expect(state.lastSync!.status, SyncStatus.updated);
      final names = Directory('${tmp.path}/media').listSync().map((e) => e.uri.pathSegments.last).toSet();
      expect(names.contains(MediaCache.fileNameFor(dropped)), isFalse);
      expect(names, {for (final p in mediaPathsOf(state.bundle!.groups)) MediaCache.fileNameFor(p)});

      slow = true;
      version = 7;
      await state.syncNow(); // 시간 초과
      expect(state.lastSync!.status, SyncStatus.failed);
      await state.enableCourse('course-hongseong'); // 시간 초과 뒤 저장된 bundle로 켬
      expect(state.activeCourseId, 'course-hongseong');
      await Future<void>.delayed(const Duration(milliseconds: 150)); // 늦은 응답이 와도 저장하지 않음

      expect(kv.values.keys.toSet().difference(LocalStore.allowedKeys), isEmpty,
          reason: '저장 키: ${kv.values.keys.toList()}');
      expect(state.bundle!.version, 6);
      expect((await store.loadBundle())!.version, 6);
    });
  });

  group('B7 사진 미리 받기와 지우기', () {
    late Directory tmp;
    late List<String> fetched;
    late List<Completer<http.Response>> pending;
    setUp(() {
      tmp = Directory.systemTemp.createTempSync('b7_app');
      fetched = [];
      pending = [];
    });
    tearDown(() {
      tmp.deleteSync(recursive: true);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(locationChannel, null);
    });

    /// 요청을 붙잡아 두는 사진 캐시 (테스트가 끝내지 않으면 영영 안 끝난다).
    MediaCache blockingMedia() => MediaCache(
          fetch: (path, {abortTrigger}) {
            fetched.add(path);
            final c = Completer<http.Response>();
            pending.add(c);
            return c.future;
          },
          directory: () async => Directory('${tmp.path}/media'),
        );

    Future<void> waitFor(bool Function() cond) async {
      for (var i = 0; i < 200 && !cond(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      expect(cond(), isTrue, reason: '기다린 조건이 오지 않음');
    }

    Future<AppState> stateWith(MediaCache media) async {
      final store = LocalStore(MemoryStore());
      await store.saveBundle(Bundle.fromJson(twoCoursesWithImages()));
      final state = AppState(store: store, sync: null, media: media, loadRules: loadRules, appVersion: '1.0.0');
      await state.init();
      return state;
    }

    test('켠 코스 사진 중 캐시에 없는 것만 뒤에서 받고, 코스 켜기는 받기를 기다리지 않는다', () async {
      final media = blockingMedia();
      final state = await stateWith(media);
      final course = state.bundle!.group('course-hongseong')!;
      final paths = mediaPathsOf([course]);
      // 표지는 이미 캐시에 있다.
      Directory('${tmp.path}/media').createSync(recursive: true);
      File('${tmp.path}/media/${MediaCache.fileNameFor(course.coverPath!)}').writeAsBytesSync([1]);

      await state.enableCourse('course-hongseong'); // 사진 요청은 끝나지 않았는데도 돌아온다
      expect(state.activeCourseId, 'course-hongseong');
      final job = state.mediaPrefetch!;
      await waitFor(() => fetched.length == SyncPolicy.mediaPrefetchConcurrency);
      expect(job.queued, paths.length - 1);
      expect(fetched.every(paths.contains), isTrue, reason: '켠 코스 것만');
      expect(fetched.contains(course.coverPath), isFalse, reason: '캐시에 있는 것은 받지 않는다');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(fetched, hasLength(SyncPolicy.mediaPrefetchConcurrency), reason: '동시 수 상한');
    });

    test('코스를 끄면 남은 받기를 멈추고, 바꾸면 이전 것을 멈추고 새 코스 것을 받는다', () async {
      final media = blockingMedia();
      final state = await stateWith(media);
      await state.enableCourse('course-hongseong');
      final first = state.mediaPrefetch!;
      // 동시에 받는 것이 모두 요청을 낸 뒤에 바꾼다. 하나만 보고 바꾸면 멈추기 전에 시작한 받기의 요청이
      // 늦게 나와 '멈춘 뒤 새로 받은 것'으로 세어진다 (시작한 것은 끝까지 가는 것이 정한 동작).
      await waitFor(() => fetched.length == SyncPolicy.mediaPrefetchConcurrency);
      expect(first.queued, greaterThan(SyncPolicy.mediaPrefetchConcurrency), reason: '멈출 남은 것이 있어야 한다');

      final firstCount = fetched.length;
      await state.enableCourse('course-copy'); // sync 없음: 끄지 않고 바로 바꾼다
      expect(first.cancelled, isTrue);
      final second = state.mediaPrefetch!;
      expect(second.paths.toSet(), mediaPathsOf([state.bundle!.group('course-copy')!]));
      await waitFor(() => fetched.length == firstCount + math.min(SyncPolicy.mediaPrefetchConcurrency, second.paths.length));

      await state.disableCourse();
      expect(second.cancelled, isTrue);
      expect(state.mediaPrefetch, isNull);
      final before = fetched.length;
      for (final c in pending) {
        if (!c.isCompleted) c.complete(http.Response.bytes([1], 200, headers: {'content-type': 'image/jpeg'}));
      }
      await first.done;
      await second.done;
      expect(fetched.length, before, reason: '멈춘 뒤에는 새로 받지 않는다');
    });

    test('새 bundle을 저장한 동기화 뒤에는 bundle 전체에 없는 캐시와 .part를 지운다', () async {
      installZoneMock();
      final media = MediaCache(
        fetch: (path, {abortTrigger}) async => http.Response.bytes([1], 200, headers: {'content-type': 'image/jpeg'}),
        directory: () async => Directory('${tmp.path}/media'),
      );
      final fresh = Bundle.fromJson(twoCoursesWithImages()..['version'] = 2);
      final keep = mediaPathsOf(fresh.groups).first;
      await media.file(keep);
      await media.file('spots/gone/x.jpg');
      File('${tmp.path}/media/orphan.jpg.part').writeAsBytesSync([1]);

      final store = LocalStore(MemoryStore());
      await store.saveBundle(Bundle.fromJson(twoCoursesWithImages()));
      final sync = GatedSync();
      final state = AppState(store: store, sync: sync, media: media, loadRules: loadRules, appVersion: '1.0.0');
      final init = state.init();
      await pumpUntil(() => sync.gates.isNotEmpty);
      sync.gates.single.complete(SyncResult(SyncStatus.updated, bundle: fresh));
      await init;
      final names = Directory('${tmp.path}/media').listSync().map((e) => e.uri.pathSegments.last).toSet();
      expect(names, {MediaCache.fileNameFor(keep)});
    });
  });

  group('B2 재검수 권고', () {
    tearDown(() =>
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(locationChannel, null));

    test('켜다가 저장에 실패하면 켜지 않은 상태로 되돌리고 알린다 (구역 등록 없음, 예외 없음)', () async {
      final zones = installZoneMock();
      final kv = _WriteFailStore(failKey: LocalStore.keyCourseStartedAt, failOnce: true);
      final store = LocalStore(kv);
      await store.saveBundle(Bundle.fromJson(fixtureJson()));
      final state = AppState(
          store: store, sync: null, loadRules: loadRules, appVersion: '1.0.0',
          platform: MethodChannelLocationPlatform(locationChannel));
      await state.init();
      kv.failing = true;
      await state.enableCourse('course-hongseong');
      expect(state.activeCourseId, isNull);
      expect(state.destinationSpotId, isNull);
      expect(state.courseStartedAt, isNull);
      expect(await store.loadActiveCourseId(), isNull, reason: '저장소를 이전 값으로 되돌린다');
      expect(await store.loadDestination(), isNull);
      expect(zones.where((z) => z['restart'] == true), isEmpty);
      expect(state.courseNotice, AppState.courseSaveFailedNotice);
      expect(state.mediaPrefetch, isNull);
    });

    test('끄다가 저장에 실패하면 켠 상태로 두고 알린다 (예외 없음)', () async {
      final zones = installZoneMock();
      final kv = _WriteFailStore(failKey: LocalStore.keyActiveCourse, failOnce: true);
      final store = LocalStore(kv);
      await store.saveBundle(Bundle.fromJson(fixtureJson()));
      final state = AppState(
          store: store, sync: null, loadRules: loadRules, appVersion: '1.0.0',
          platform: MethodChannelLocationPlatform(locationChannel));
      await state.init();
      await state.enableCourse('course-hongseong');
      kv.failing = true;
      expect(await state.disableCourse(), isFalse);
      expect(state.activeCourseId, 'course-hongseong');
      expect(await store.loadActiveCourseId(), 'course-hongseong');
      expect(zones.where((z) => z['unregister'] == true), isEmpty, reason: '구역은 그대로');
      expect(state.courseNotice, AppState.courseDisableFailedNotice);
    });

    test('켜기 저장도 되돌리기도 실패하면 다시 실행을 안내하고, 이번 실행에서는 동기화·켜기를 막는다', () async {
      final zones = installZoneMock();
      // 켠 코스 저장은 되고, 목적지 저장이 실패하고, 켠 코스 지우기(되돌리기)도 실패한다.
      final kv = _WriteFailStore(failKey: LocalStore.keyDestination, failRemoveKey: LocalStore.keyActiveCourse);
      final store = LocalStore(kv);
      await store.saveBundle(Bundle.fromJson(fixtureJson()));
      final sync = GatedSync();
      var mono = Duration.zero;
      final state = AppState(
          store: store, sync: sync, loadRules: loadRules, appVersion: '1.0.0', elapsed: () => mono,
          platform: MethodChannelLocationPlatform(locationChannel));
      final init = state.init();
      await pumpUntil(() => sync.gates.isNotEmpty);
      sync.gates.last.complete(SyncResult(SyncStatus.upToDate, bundle: state.bundle));
      await init;

      kv.failing = true;
      final f = state.enableCourse('course-hongseong');
      await pumpUntil(() => sync.calls == 2);
      sync.gates.last.complete(SyncResult(SyncStatus.upToDate, bundle: state.bundle));
      await f;
      expect(state.activeCourseId, isNull);
      expect(await store.loadActiveCourseId(), 'course-hongseong', reason: '되돌리지 못해 저장소에 남았다');
      expect(state.courseNotice, AppState.courseStoreBrokenNotice);
      expect(zones.where((z) => z['restart'] == true), isEmpty);
      expect(state.canSync, isFalse);

      // 이번 실행에서는 동기화도 켜기도 하지 않는다.
      kv.failing = false;
      state.clearCourseNotice();
      mono += SyncPolicy.resumeMinInterval * 10;
      await state.syncOnResume();
      await state.syncNow();
      await state.enableCourse('course-hongseong');
      expect(sync.calls, 2);
      expect(state.activeCourseId, isNull);
      expect(state.courseNotice, AppState.courseStoreBrokenNotice);
      expect(zones.where((z) => z['restart'] == true), isEmpty);
    });

    test('앱 실행 중 해제된 코스를 끄다가 되돌리기까지 실패하면, 나중에 끄기가 성공해도 이번 실행에서는 동기화·켜기를 막는다',
        () async {
      installZoneMock();
      // 켠 코스 지우기(끄기)와 다시 쓰기(되돌리기)가 모두 실패한다.
      final kv = _WriteFailStore(failKey: LocalStore.keyActiveCourse);
      final store = LocalStore(kv);
      await store.saveBundle(Bundle.fromJson(fixtureJson()));
      await store.saveActiveCourseId('course-gone'); // 서버에서 해제된 코스
      kv.failing = true;
      final sync = GatedSync();
      var mono = Duration.zero;
      final state = AppState(
          store: store, sync: sync, loadRules: loadRules, appVersion: '1.0.0', elapsed: () => mono,
          platform: MethodChannelLocationPlatform(locationChannel));
      await state.init();
      expect(state.courseNotice, AppState.courseStoreBrokenNotice);
      expect(state.activeCourseId, 'course-gone');
      expect(sync.calls, 0, reason: '앱 실행 때 동기화하지 않는다');

      // 저장소가 회복돼 끄기에 성공해도(activeCourseId가 null) 이번 실행에서는 열지 않는다.
      kv.failing = false;
      expect(await state.disableCourse(), isTrue);
      expect(state.activeCourseId, isNull);
      expect(state.canSync, isFalse);
      mono += SyncPolicy.resumeMinInterval * 10;
      await state.syncOnResume();
      await state.syncNow();
      state.clearCourseNotice();
      await state.enableCourse('course-hongseong');
      expect(sync.calls, 0);
      expect(state.activeCourseId, isNull);
      expect(state.courseNotice, AppState.courseStoreBrokenNotice);
    });

    test('저장소를 못 읽은 실행에서 저장된 묶음에 없는 코스를 켜려 하면 알린다', () async {
      final store = LocalStore(_FailingKeyStore(failKey: LocalStore.keyActiveCourse));
      await store.saveBundle(Bundle.fromJson(fixtureJson()));
      final sync = GatedSync();
      final state = AppState(store: store, sync: sync, loadRules: loadRules, appVersion: '1.0.0');
      await state.init();
      await state.enableCourse('course-missing');
      expect(sync.calls, 0);
      expect(state.courseNotice, AppState.courseStoreUnreadNotice);
    });

    test('앱이 낮아 묶음을 받지 않았고 저장된 묶음에도 코스가 없으면 업데이트 문구를 띄운다', () async {
      installZoneMock();
      final (state, sync, _) = await startedState();
      final f = state.enableCourse('course-missing');
      await pumpUntil(() => sync.calls == 2);
      sync.gates.last.complete(
          SyncResult(SyncStatus.outdated, bundle: state.bundle, appOutdated: true, minAppVersion: '9.0.0'));
      await f;
      expect(state.activeCourseId, isNull);
      expect(state.courseNotice, AppState.courseNeedsUpdateNotice);
    });
  });
}

/// 예제 코스에 사진·표지를 붙이고, 사진이 다른 복사 코스를 더한 bundle JSON.
Map<String, dynamic> twoCoursesWithImages() {
  final j = fixtureJson();
  final g = (j['groups'] as List).first as Map<String, dynamic>;
  g['cover_path'] = 'groups/hongseong/cover.jpg';
  final spots = (g['spots'] as List).cast<Map<String, dynamic>>();
  for (final (i, s) in spots.take(3).indexed) {
    s['images'] = [
      {'path': 'spots/hongseong/${i + 1}.jpg', 'caption': ''},
    ];
  }
  final copy = jsonDecode(jsonEncode(g)) as Map<String, dynamic>
    ..['id'] = 'course-copy'
    ..['sort_order'] = 2
    ..['cover_path'] = 'groups/copy/cover.jpg';
  for (final (i, s) in (copy['spots'] as List).cast<Map<String, dynamic>>().indexed) {
    s['id'] = 'copy-${s['id']}';
    s['images'] = i < 2
        ? [
            {'path': 'spots/copy/${i + 1}.jpg', 'caption': ''},
          ]
        : <Object>[];
  }
  j['groups'] = [g, copy];
  return j;
}

/// [failing]이면 [failKey] 쓰기(저장·지우기)와 [failRemoveKey] 지우기가 실패하는 저장소.
/// [failOnce]면 첫 실패 뒤에는 다시 성공한다 (되돌리기는 되는 경우).
class _WriteFailStore extends MemoryStore {
  _WriteFailStore({required this.failKey, this.failRemoveKey, this.failOnce = false});
  final String failKey;
  final String? failRemoveKey;
  final bool failOnce;
  var failing = false;

  Future<void>? _fail(String key, {required bool removing}) {
    if (!failing || (key != failKey && !(removing && key == failRemoveKey))) return null;
    if (failOnce) failing = false;
    return Future.error(StateError('저장 실패'));
  }

  @override
  Future<void> setString(String key, String value) =>
      _fail(key, removing: false) ?? super.setString(key, value);

  @override
  Future<void> remove(String key) => _fail(key, removing: true) ?? super.remove(key);
}

class _ThrowingSync implements SyncService {
  @override
  Future<SyncResult> sync() => Future.error(StateError('저장소 오류'));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// 한 키를 읽을 때만 실패하는 저장소 (SharedPreferences 플랫폼 오류 흉내).
class _FailingKeyStore extends MemoryStore {
  _FailingKeyStore({required this.failKey});
  final String failKey;

  @override
  Future<String?> getString(String key) =>
      key == failKey ? Future.error(StateError('저장소 오류')) : super.getString(key);
}
