// 공통 HTTP 클라이언트와 동기화. http는 MockClient로 흉내 낸다.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:proximity_guide/data/bundle.dart';
import 'package:proximity_guide/data/local_store.dart';
import 'package:proximity_guide/net/api_client.dart';
import 'package:proximity_guide/net/sync_service.dart';

const base = 'https://example.ngrok-free.app';

Map<String, dynamic> bundleJson(int version) {
  final j = jsonDecode(File('test/fixtures/hongseong_bundle.json').readAsStringSync()) as Map<String, dynamic>;
  return j..['version'] = version;
}

/// 서버 흉내: 요청을 모두 기록한다.
class FakeServer {
  FakeServer({required this.version, this.minAppVersion = '1.0.0'});
  int version;
  String minAppVersion;
  bool down = false;
  final List<http.Request> requests = [];

  late final client = MockClient((req) async {
    requests.add(req);
    if (down) throw const SocketException('연결 실패');
    switch (req.url.path) {
      case '/api/version':
        return http.Response(jsonEncode({'version': version, 'min_app_version': minAppVersion}), 200,
            headers: {'content-type': 'application/json'});
      case '/api/bundle':
        final etag = '"v$version"';
        if (req.headers['If-None-Match'] == etag) return http.Response('', 304, headers: {'etag': etag});
        final body = bundleJson(version)..['min_app_version'] = minAppVersion;
        return http.Response.bytes(utf8.encode(jsonEncode(body)), 200,
            headers: {'content-type': 'application/json; charset=utf-8', 'etag': etag});
      default:
        if (req.url.path.startsWith('/media/')) return http.Response.bytes([1, 2, 3], 200);
        return http.Response.bytes(utf8.encode(jsonEncode({'error': '없는 경로'})), 404);
    }
  });

  List<String> get paths => requests.map((r) => r.url.path).toList();
}

void main() {
  late MemoryStore kv;
  late LocalStore store;
  setUp(() {
    kv = MemoryStore();
    store = LocalStore(kv);
  });

  SyncService service(FakeServer s, {String appVersion = '1.0.0'}) =>
      SyncService(api: ApiClient(baseUrl: base, client: s.client), store: store, appVersion: appVersion);

  test('모든 요청에 ngrok-skip-browser-warning: 1 헤더를 붙인다', () async {
    final s = FakeServer(version: 3);
    final api = ApiClient(baseUrl: base, client: s.client);
    await api.getVersion();
    await api.getBundle();
    await api.getMedia('spots/a.jpg');
    expect(s.requests, hasLength(3));
    for (final r in s.requests) {
      expect(r.headers[ngrokSkipHeader], '1', reason: r.url.toString());
    }
    expect(s.requests.last.url.toString(), '$base/media/spots/a.jpg');
  });

  test('처음에는 version 뒤 bundle을 받아 저장한다', () async {
    final s = FakeServer(version: 3);
    final r = await service(s).sync();
    expect(r.status, SyncStatus.updated);
    expect(s.paths, ['/api/version', '/api/bundle']);
    expect(s.requests[1].headers.containsKey('If-None-Match'), isFalse);
    expect((await store.loadBundle())!.version, 3);
    expect(r.bundle!.groups.single.spots.length, 7);
  });

  test('버전이 같으면 bundle을 받지 않는다 (요청 1건)', () async {
    await store.saveBundle(Bundle.fromJson(bundleJson(3)));
    final s = FakeServer(version: 3);
    final r = await service(s).sync();
    expect(r.status, SyncStatus.upToDate);
    expect(s.paths, ['/api/version']);
  });

  test('버전이 바뀌면 If-None-Match에 저장된 버전을 보내고 새 bundle을 저장한다', () async {
    await store.saveBundle(Bundle.fromJson(bundleJson(3)));
    final s = FakeServer(version: 4);
    final r = await service(s).sync();
    expect(r.status, SyncStatus.updated);
    expect(s.requests[1].headers['If-None-Match'], '"v3"');
    expect((await store.loadBundle())!.version, 4);
  });

  test('bundle이 304면 저장된 것을 그대로 쓴다', () async {
    await store.saveBundle(Bundle.fromJson(bundleJson(3)));
    final s = FakeServer(version: 3);
    final api = ApiClient(baseUrl: base, client: s.client);
    final res = await api.getBundle(etag: '"v3"');
    expect(res.notModified, isTrue);
    expect(res.bundle, isNull);
  });

  test('서버에 닿지 못하면 저장된 데이터로 계속한다', () async {
    await store.saveBundle(Bundle.fromJson(bundleJson(3)));
    final s = FakeServer(version: 4)..down = true;
    final r = await service(s).sync();
    expect(r.status, SyncStatus.failed);
    expect(r.bundle!.version, 3);
    expect((await store.loadBundle())!.version, 3);
  });

  test('ngrok 경고 페이지 같은 HTML 응답은 실패로 처리한다', () async {
    final client = MockClient((req) async => http.Response('<html>ngrok</html>', 200));
    final r = await SyncService(api: ApiClient(baseUrl: base, client: client), store: store, appVersion: '1.0.0').sync();
    expect(r.status, SyncStatus.failed);
  });

  test('min_app_version보다 낮은 앱은 appOutdated', () async {
    final s = FakeServer(version: 3, minAppVersion: '1.2.0');
    expect((await service(s, appVersion: '1.1.9').sync()).appOutdated, isTrue);
    expect((await service(s, appVersion: '1.2.0').sync()).appOutdated, isFalse);
  });

  test('min_app_version보다 낮은 앱은 bundle을 받지 않고 저장된 데이터로 계속한다 (요청 1건)', () async {
    await store.saveBundle(Bundle.fromJson(bundleJson(3)));
    final s = FakeServer(version: 4, minAppVersion: '2.0.0');
    final r = await service(s, appVersion: '1.0.0').sync();
    expect(r.status, SyncStatus.outdated);
    expect(r.appOutdated, isTrue);
    expect(r.minAppVersion, '2.0.0');
    expect(s.paths, ['/api/version']);
    expect(r.bundle!.version, 3);
    expect((await store.loadBundle())!.version, 3);
  });

  test('동기화 시간 예산을 넘으면 실패로 보고, 늦게 온 bundle은 저장하지 않는다', () async {
    await store.saveBundle(Bundle.fromJson(bundleJson(3)));
    final slow = Completer<http.Response>();
    final requests = <http.Request>[];
    final client = MockClient((req) async {
      requests.add(req);
      if (req.url.path == '/api/version') {
        return http.Response(jsonEncode({'version': 4, 'min_app_version': '1.0.0'}), 200);
      }
      return slow.future; // /api/bundle: 시간 초과 뒤에야 온다
    });
    final svc = SyncService(
      api: ApiClient(baseUrl: base, client: client),
      store: store,
      appVersion: '1.0.0',
      totalTimeout: const Duration(milliseconds: 20),
    );
    final r = await svc.sync();
    expect(r.status, SyncStatus.failed);
    expect(r.error, isA<TimeoutException>());
    expect(r.bundle!.version, 3);
    expect(requests.map((q) => q.url.path), ['/api/version', '/api/bundle']);

    slow.complete(http.Response.bytes(utf8.encode(jsonEncode(bundleJson(4))), 200));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect((await store.loadBundle())!.version, 3, reason: '시간이 넘은 응답으로 bundle이 바뀌면 안 된다');
  });

  test('시간 예산은 version과 bundle을 합친 동기화 전체에 한 번 적용한다', () async {
    await store.saveBundle(Bundle.fromJson(bundleJson(3)));
    // 요청 하나는 예산의 절반을 조금 넘는다. 요청마다 재면 통과하지만 합치면 넘는다.
    final client = MockClient((req) async {
      await Future<void>.delayed(const Duration(milliseconds: 60));
      if (req.url.path == '/api/version') {
        return http.Response(jsonEncode({'version': 4, 'min_app_version': '1.0.0'}), 200);
      }
      return http.Response.bytes(utf8.encode(jsonEncode(bundleJson(4))), 200);
    });
    final svc = SyncService(
      api: ApiClient(baseUrl: base, client: client),
      store: store,
      appVersion: '1.0.0',
      totalTimeout: const Duration(milliseconds: 100),
    );
    final r = await svc.sync();
    expect(r.status, SyncStatus.failed);
    expect(r.error, isA<TimeoutException>());
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect((await store.loadBundle())!.version, 3);
  });

  test('version 응답이 시간 예산을 넘겨 오면 bundle을 요청하지 않는다', () async {
    await store.saveBundle(Bundle.fromJson(bundleJson(3)));
    final paths = <String>[];
    final client = MockClient((req) async {
      paths.add(req.url.path);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      return http.Response(jsonEncode({'version': 4, 'min_app_version': '1.0.0'}), 200);
    });
    final r = await SyncService(
      api: ApiClient(baseUrl: base, client: client),
      store: store,
      appVersion: '1.0.0',
      totalTimeout: const Duration(milliseconds: 10),
    ).sync();
    expect(r.status, SyncStatus.failed);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(paths, ['/api/version']);
  });

  test('시간이 넘으면 진행 중인 요청을 취소한다 (abortTrigger)', () async {
    await store.saveBundle(Bundle.fromJson(bundleJson(3)));
    final client = _AbortAwareClient();
    final svc = SyncService(
      api: ApiClient(baseUrl: base, client: client),
      store: store,
      appVersion: '1.0.0',
      totalTimeout: const Duration(milliseconds: 20),
    );
    final r = await svc.sync();
    expect(r.status, SyncStatus.failed);
    await Future<void>.delayed(Duration.zero);
    expect(client.aborted.map((u) => u.path), ['/api/bundle']);
    expect(client.sawNgrokHeader, isTrue);
  });

  test('두 요청 사이에 min_app_version이 오르면 받은 bundle을 저장하지 않고 outdated로 끝낸다', () async {
    await store.saveBundle(Bundle.fromJson(bundleJson(3)));
    final client = MockClient((req) async {
      if (req.url.path == '/api/version') {
        return http.Response(jsonEncode({'version': 4, 'min_app_version': '1.0.0'}), 200);
      }
      final body = bundleJson(4)..['min_app_version'] = '2.0.0';
      return http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
    });
    final r = await SyncService(api: ApiClient(baseUrl: base, client: client), store: store, appVersion: '1.0.0')
        .sync();
    expect(r.status, SyncStatus.outdated);
    expect(r.appOutdated, isTrue);
    expect(r.minAppVersion, '2.0.0');
    expect(r.bundle!.version, 3);
    expect((await store.loadBundle())!.version, 3);
  });

  test('저장소 예외도 던지지 않고 failed로 돌려준다', () async {
    final s = FakeServer(version: 3);
    final broken = LocalStore(_ThrowingStore());
    final r = await SyncService(api: ApiClient(baseUrl: base, client: s.client), store: broken, appVersion: '1.0.0')
        .sync();
    expect(r.status, SyncStatus.failed);
    expect(r.error, isA<StateError>());
    expect(s.requests, isEmpty, reason: '저장된 버전을 모르면 요청하지 않는다');
  });

  test('버전 비교', () {
    expect(isVersionLower('1.0.0', '1.0.1'), isTrue);
    expect(isVersionLower('1.2', '1.2.0'), isFalse);
    expect(isVersionLower('2.0.0', '1.9.9'), isFalse);
    expect(isVersionLower('1.0.0', null), isFalse);
  });

  test('bundle 모델은 저장했다 다시 읽어도 같다', () {
    final b = Bundle.fromJson(bundleJson(5));
    final again = Bundle.fromJson(jsonDecode(jsonEncode(b.toJson())) as Map<String, dynamic>);
    expect(jsonEncode(again.toJson()), jsonEncode(b.toJson()));
    final g = again.groups.single;
    expect(g.roadProfile, 'national');
    expect(g.spots.where((s) => s.clusterKey != null).map((s) => s.code), ['6-2', '5']);
    expect(g.routeLegs.first.path.first.length, 2); // [lng, lat]
  });
}

/// /api/version은 바로 답하고 /api/bundle은 abortTrigger가 올 때까지 붙잡는다. 취소된 요청을 기록한다.
class _AbortAwareClient extends http.BaseClient {
  final aborted = <Uri>[];
  var sawNgrokHeader = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    sawNgrokHeader = request.headers[ngrokSkipHeader] == '1';
    if (request.url.path == '/api/version') {
      final body = utf8.encode(jsonEncode({'version': 4, 'min_app_version': '1.0.0'}));
      return Future.value(http.StreamedResponse(Stream.value(body), 200));
    }
    final c = Completer<http.StreamedResponse>();
    if (request case http.Abortable(:final abortTrigger?)) {
      abortTrigger.then((_) {
        aborted.add(request.url);
        c.completeError(http.RequestAbortedException(request.url));
      });
    }
    return c.future;
  }
}

class _ThrowingStore implements KeyValueStore {
  @override
  Future<String?> getString(String key) => Future.error(StateError('저장소 오류'));
  @override
  Future<void> setString(String key, String value) => Future.error(StateError('저장소 오류'));
  @override
  Future<void> remove(String key) => Future.error(StateError('저장소 오류'));
}
