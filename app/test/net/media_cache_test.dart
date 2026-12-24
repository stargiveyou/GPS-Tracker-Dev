// 사진 캐시 (A4): 같은 경로는 다시 받지 않는다 (ngrok 한도). 요청에는 ngrok 헤더가 붙는다.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:proximity_guide/net/api_client.dart';
import 'package:proximity_guide/net/media_cache.dart';

void main() {
  late Directory tmp;
  late List<http.Request> requests;
  late String contentType;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('media_cache_test');
    requests = [];
    contentType = 'image/jpeg';
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  MediaCache cache() {
    final api = ApiClient(
      baseUrl: 'https://dev.example.ngrok-free.app',
      client: MockClient((req) async {
        requests.add(req);
        return http.Response.bytes([1, 2, 3, 4], 200, headers: {'content-type': contentType});
      }),
    );
    return MediaCache(fetch: api.getMedia, directory: () async => Directory('${tmp.path}/media'));
  }

  test('같은 사진을 두 번 열어도 한 번만 받는다 (ngrok 헤더, /media 경로)', () async {
    final c = cache();
    final a = await c.file('spots/9/a.jpg');
    final b = await c.file('spots/9/a.jpg');
    expect(requests, hasLength(1));
    expect(requests.single.url.toString(), 'https://dev.example.ngrok-free.app/media/spots/9/a.jpg');
    expect(requests.single.headers[ngrokSkipHeader], '1');
    expect(a!.path, b!.path);
    expect(await a.readAsBytes(), [1, 2, 3, 4]);
  });

  test('동시에 여러 번 요청해도 한 번만 받는다', () async {
    final c = cache();
    final files = await Future.wait([c.file('x.jpg'), c.file('x.jpg'), c.file('x.jpg')]);
    expect(requests, hasLength(1));
    expect(files.every((f) => f != null), isTrue);
  });

  test('앱을 다시 켜도(새 캐시 객체) 캐시 폴더에 있으면 받지 않는다', () async {
    await cache().file('x.jpg');
    await cache().file('x.jpg');
    expect(requests, hasLength(1));
  });

  test('시간 제한 없이 받는 길은 없다: 기본값으로도 시간이 넘으면 끝난다 (합쳐 기다리는 쪽이 멈추지 않게)', () async {
    final c = MediaCache(
      fetch: (path, {abortTrigger}) => Completer<http.Response>().future, // 영영 오지 않는다
      directory: () async => Directory('${tmp.path}/media'),
    );
    final viewer = c.file('x.jpg', timeout: const Duration(milliseconds: 20)); // 지점 화면이 먼저
    final job = c.prefetch(['x.jpg'], concurrency: 1, timeout: const Duration(seconds: 30)); // 합쳐 기다림
    expect(await viewer, isNull);
    await job.done;
    expect(job.failed, {'x.jpg'});
  });

  test('이미지가 아닌 응답(ngrok 경고 HTML 등)은 저장하지 않고 다음에 다시 시도한다', () async {
    contentType = 'text/html';
    final c = cache();
    expect(await c.file('x.jpg'), isNull);
    contentType = 'image/jpeg';
    expect(await c.file('x.jpg'), isNotNull);
    expect(requests, hasLength(2));
  });

  test('파일 이름은 경로 해시 + 확장자 (경로 구분자 없음)', () {
    expect(MediaCache.fileNameFor('x.a/b'), isNot(contains('/')));
    expect(MediaCache.fileNameFor('x.a/b'), hasLength(40), reason: '확장자가 [a-z0-9]{1,4}가 아니면 붙이지 않는다');
    expect(MediaCache.fileNameFor('a.jpeg'), endsWith('.jpeg'));
    expect(MediaCache.fileNameFor('a.toolong'), hasLength(40));
    final n = MediaCache.fileNameFor('spots/9/a.JPG');
    expect(n, endsWith('.jpg'));
    expect(n.contains('/'), isFalse);
    expect(MediaCache.fileNameFor('spots/9/a.JPG'), n);
    expect(MediaCache.fileNameFor('spots/9/b.JPG'), isNot(n));
  });

  group('B7 지우기', () {
    test('묶음에 없는 사진·표지와 남은 .part는 지우고, 묶음에 있는 것은 남긴다', () async {
      final c = cache();
      for (final p in ['spots/1/a.jpg', 'spots/1/old.jpg', 'groups/g/cover.jpg', 'groups/old/cover.jpg']) {
        expect(await c.file(p), isNotNull);
      }
      final dir = Directory('${tmp.path}/media');
      File('${dir.path}/${MediaCache.fileNameFor('spots/1/a.jpg')}.part').writeAsBytesSync([9]);
      File('${dir.path}/${MediaCache.fileNameFor('spots/9/z.jpg')}.part').writeAsBytesSync([9]);

      final removed = await c.prune({'spots/1/a.jpg', 'groups/g/cover.jpg'});
      expect(removed, 4);
      final names = dir.listSync().map((e) => e.uri.pathSegments.last).toSet();
      expect(names, {MediaCache.fileNameFor('spots/1/a.jpg'), MediaCache.fileNameFor('groups/g/cover.jpg')});
      expect(requests, hasLength(4), reason: '지우기는 요청을 보내지 않는다');
    });

    // 지우기는 .part마다 지우기 직전에 받는 중인지 다시 본다(확인과 delete 시작 사이에 await 없음).
    // 그 경쟁 자체는 정해진 순서로 재현할 수 없어, 여기서는 받는 중인 .part를 남기는지만 본다.
    test('받는 중인 경로의 .part는 지우지 않고, 남은 .part는 지운다', () async {
      final hold = Completer<http.Response>();
      final c = MediaCache(
        fetch: (path, {abortTrigger}) => hold.future,
        directory: () async => Directory('${tmp.path}/media'),
      );
      final dir = Directory('${tmp.path}/media')..createSync(recursive: true);
      final busyPart = File('${dir.path}/${MediaCache.fileNameFor('busy.jpg')}.part')..writeAsBytesSync([1]);
      final stalePart = File('${dir.path}/${MediaCache.fileNameFor('stale.jpg')}.part')..writeAsBytesSync([1]);
      final pruning = c.prune({});
      final loading = c.file('busy.jpg');
      await pruning;
      expect(busyPart.existsSync(), isTrue);
      expect(stalePart.existsSync(), isFalse);
      hold.complete(http.Response('', 404));
      await loading;
    });

    test('캐시 폴더가 없어도 실패하지 않는다', () async {
      expect(await cache().prune({'x.jpg'}), 0);
      expect(await cache().stats(), (files: 0, bytes: 0));
    });

    test('파일 수와 크기를 센다', () async {
      final c = cache();
      await c.file('a.jpg');
      await c.file('b.jpg');
      expect(await c.stats(), (files: 2, bytes: 8));
    });
  });

  group('B7 미리 받기', () {
    /// 요청마다 Completer를 두고 테스트가 끝낸다. 동시에 몇 건 받는지 센다.
    late List<(String, Completer<http.Response>)> pending;
    late int active, maxActive;
    late List<String> fetched;
    late List<bool> aborted;

    MediaCache gated() {
      pending = [];
      active = 0;
      maxActive = 0;
      fetched = [];
      aborted = [];
      return MediaCache(
        fetch: (path, {abortTrigger}) async {
          fetched.add(path);
          active++;
          maxActive = active > maxActive ? active : maxActive;
          final done = Completer<http.Response>();
          pending.add((path, done));
          abortTrigger?.then((_) => aborted.add(true));
          try {
            return await done.future;
          } finally {
            active--;
          }
        },
        directory: () async => Directory('${tmp.path}/media'),
      );
    }

    http.Response ok() => http.Response.bytes([1], 200, headers: {'content-type': 'image/jpeg'});

    /// 파일 존재 확인은 실제 IO라 실제 시간을 조금씩 흘린다.
    Future<void> settle() async {
      for (var i = 0; i < 5; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
    }

    Future<void> waitFor(bool Function() cond) async {
      for (var i = 0; i < 200 && !cond(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 2));
      }
      expect(cond(), isTrue, reason: '기다린 조건이 오지 않음');
    }

    test('캐시에 없는 것만, 동시 수 상한을 지켜 받는다', () async {
      await cache().file('p0.jpg'); // 이미 있음
      final c = gated();
      final job = c.prefetch(['p0.jpg', 'p1.jpg', 'p2.jpg', 'p3.jpg', 'p4.jpg', 'p5.jpg'],
          concurrency: 2, timeout: const Duration(seconds: 5));
      await waitFor(() => pending.length == 2);
      expect(job.queued, 5);
      while (pending.isNotEmpty || fetched.length < 5) {
        await settle();
        expect(active, lessThanOrEqualTo(2));
        if (pending.isNotEmpty) pending.removeAt(0).$2.complete(ok());
      }
      await job.done;
      expect(maxActive, 2);
      // 작업자 둘이 각자 파일 IO를 기다리므로 누가 먼저 요청할지는 정해져 있지 않다. 순서는 보지 않는다.
      expect(fetched, unorderedEquals(['p1.jpg', 'p2.jpg', 'p3.jpg', 'p4.jpg', 'p5.jpg']));
      expect(job.fetched, hasLength(5));
    });

    test('멈추면 남은 것은 시작하지 않는다', () async {
      final c = gated();
      final job = c.prefetch(['a.jpg', 'b.jpg', 'c.jpg', 'd.jpg'], concurrency: 1, timeout: const Duration(seconds: 5));
      await waitFor(() => fetched.isNotEmpty);
      expect(fetched, ['a.jpg']);
      job.cancel();
      pending.removeAt(0).$2.complete(ok());
      await job.done;
      expect(fetched, ['a.jpg']);
    });

    test('실패한 사진은 이 작업에서 다시 시도하지 않는다', () async {
      final c = gated();
      final job = c.prefetch(['a.jpg', 'b.jpg'], concurrency: 1, timeout: const Duration(seconds: 5));
      await waitFor(() => pending.isNotEmpty);
      pending.removeAt(0).$2.complete(http.Response('err', 500));
      await waitFor(() => pending.isNotEmpty);
      pending.removeAt(0).$2.complete(ok());
      await job.done;
      expect(fetched, ['a.jpg', 'b.jpg']);
      expect(job.failed, {'a.jpg'});
      expect(job.fetched, {'b.jpg'});
    });

    test('사진마다 시간 제한: 넘으면 요청을 취소하고 실패로 둔다', () async {
      final c = gated();
      final job = c.prefetch(['slow.jpg'], concurrency: 1, timeout: const Duration(milliseconds: 20));
      await job.done;
      await settle();
      expect(job.failed, {'slow.jpg'});
      expect(aborted, [true]);
      // 늦게 와도 저장하지 않는다.
      pending.single.$2.complete(ok());
      await settle();
      expect(Directory('${tmp.path}/media').existsSync(), isFalse);
    });

    test('미리 받기 요청에도 ngrok 헤더가 붙는다', () async {
      final job = cache().prefetch(['a.jpg', 'b.jpg'], concurrency: 2, timeout: const Duration(seconds: 5));
      await job.done;
      expect(requests, hasLength(2));
      for (final r in requests) {
        expect(r.headers[ngrokSkipHeader], '1');
        expect(r.url.path, startsWith('/media/'));
      }
    });
  });
}
