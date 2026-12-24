// 사진 캐시 (A4 지점 페이지, M3 B7 동기화 때 맞추기).
//
//   bundle 이미지 경로(/media 아래)를 처음 볼 때 한 번 받아 앱 캐시 폴더에 둔다. 같은 경로는 다시 받지 않는다
//   (ngrok 무료 한도: 나가는 데이터·요청 수). 동시에 같은 경로를 여러 번 요청해도 내려받기는 한 번이다.
//   요청은 ApiClient.getMedia(NgrokClient)를 거쳐 ngrok-skip-browser-warning 헤더가 붙는다.
//
// B7 리더 결정 (docs/tasks/M3-basic-app.md):
//   - 지우기(prune): 새 bundle을 저장한 직후, bundle 전체(모든 코스의 지점 사진과 코스 표지)에 없는 캐시 파일과
//     남은 .part 파일을 지운다. 요청이 들지 않는다.
//   - 미리 받기(prefetch): 코스를 켠 뒤 그 코스의 사진 중 캐시에 없는 것만 동시에 몇 건씩 받는다. 사진마다 시간 제한.
//     멈추면(cancel) 남은 것은 시작하지 않는다. 실패한 사진은 이 작업에서 다시 시도하지 않는다
//     (지점 화면에서 볼 때 file()로 다시 받는다).
//
// 가정: 서버는 사진을 바꾸면 새 경로로 올린다 (같은 경로의 내용이 바뀌지 않는다). 그래서 경로를 열쇠로 쓴다.
// 사진은 bundle 내용의 사본(기기 저장 규칙의 '공개 사진의 캐시')이라 앱 캐시 폴더에 두고, 위치와 상관없다.
// OS가 캐시 폴더를 비우면 다음에 다시 받는다.
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../config/sync_policy.dart';
import '../data/bundle.dart';

/// /media 경로 하나를 받는다. 앱은 ApiClient.getMedia. [abortTrigger]가 끝나면 요청을 취소한다.
typedef MediaFetch = Future<http.Response> Function(String path, {Future<void>? abortTrigger});

/// 코스들의 사진 경로 (지점 사진과 코스 표지).
Set<String> mediaPathsOf(Iterable<BundleGroup> groups) => {
      for (final g in groups) ...[
        if (g.coverPath != null && g.coverPath!.isNotEmpty) g.coverPath!,
        for (final s in g.spots)
          for (final i in s.images) i.path,
      ],
    };

class MediaCache {
  MediaCache({required this.fetch, required this.directory});

  final MediaFetch fetch;

  /// 캐시 폴더. 앱은 getApplicationCacheDirectory()/media.
  final Future<Directory> Function() directory;

  final _inflight = <String, Future<File?>>{};

  static const _partSuffix = '.part';

  static final _extPattern = RegExp(r'^\.[a-z0-9]{1,4}$');

  /// 경로 → 캐시 파일 이름. 경로를 그대로 쓰지 않고 해시로 바꾼다 (폴더 구분자·길이 문제 없이).
  /// 확장자는 영문 소문자·숫자 1~4자일 때만 붙인다 ('x.a/b' 같은 경로는 확장자 없이).
  static String fileNameFor(String path) {
    final dot = path.lastIndexOf('.');
    final ext = dot >= 0 ? path.substring(dot).toLowerCase() : '';
    return '${sha1.convert(utf8.encode(path))}${_extPattern.hasMatch(ext) ? ext : ''}';
  }

  File _target(Directory dir, String path) => File('${dir.path}${Platform.pathSeparator}${fileNameFor(path)}');

  /// 캐시에 있으면 그 파일, 없으면 받아서 저장한 파일. 받지 못하면 null (화면은 빈 자리로 둔다). 던지지 않는다.
  /// [timeout] 안에 받지 못하면 요청을 취소하고 null. 같은 경로를 받는 중이면 그것과 합친다 (먼저 시작한 쪽의
  /// 시간 제한을 따른다). 시간 제한 없이 부르는 길은 두지 않는다: 합쳐 기다리는 쪽이 끝없이 멈추지 않게.
  Future<File?> file(String path, {Duration timeout = SyncPolicy.mediaRequestTimeout}) {
    final running = _inflight[path];
    if (running != null) return running;
    // 블록 본문이어야 한다: remove()는 지운 Future(= f 자신)를 돌려주므로 화살표로 쓰면 whenComplete가 자기 자신을 기다린다.
    final f = _load(path, timeout).whenComplete(() {
      _inflight.remove(path);
    });
    _inflight[path] = f;
    return f;
  }

  Future<File?> _load(String path, Duration timeout) async {
    try {
      final dir = await directory();
      final target = _target(dir, path);
      if (await target.exists()) return target;
      final abort = Completer<void>();
      final res = await fetch(path, abortTrigger: abort.future).timeout(timeout, onTimeout: () {
        abort.complete();
        throw TimeoutException('사진 받기 시간 초과', timeout);
      });
      final type = res.headers['content-type'] ?? '';
      // ngrok 경고 페이지(HTML)나 오류 응답은 저장하지 않는다.
      if (res.statusCode != 200 || res.bodyBytes.isEmpty || !type.startsWith('image/')) return null;
      await dir.create(recursive: true);
      // 다 쓴 뒤 이름을 바꿔, 받다 만 파일을 캐시로 보지 않게 한다.
      final part = File('${target.path}$_partSuffix');
      await part.writeAsBytes(res.bodyBytes, flush: true);
      return await part.rename(target.path);
    } on Object {
      return null;
    }
  }

  /// [keep]에 없는 캐시 파일과 남은 .part 파일을 지운다 (지금 받는 중인 경로의 .part는 남긴다).
  /// 받는 중인지는 파일마다 지우기 직전에 다시 본다 (정리 도중 시작한 받기의 .part를 지우지 않게).
  /// 지운 파일 수. 캐시 폴더가 없거나 읽지 못해도 던지지 않는다.
  Future<int> prune(Set<String> keep) async {
    var removed = 0;
    try {
      final dir = await directory();
      if (!await dir.exists()) return 0;
      final keepNames = {for (final p in keep) fileNameFor(p)};
      await for (final e in dir.list(followLinks: false)) {
        if (e is! File) continue;
        final name = e.uri.pathSegments.last;
        final isPart = name.endsWith(_partSuffix);
        // 확인과 delete() 시작 사이에 await가 없어, 그 사이에 새 받기가 .part를 만들 수 없다.
        final drop = isPart ? !_isBusyPart(name) : !keepNames.contains(name);
        if (!drop) continue;
        try {
          await e.delete();
          removed++;
        } on Object {
          // 다른 곳에서 쓰는 중이면 다음 정리 때 지운다.
        }
      }
    } on Object {
      // 폴더를 읽지 못하면 다음 정리 때 다시 한다.
    }
    return removed;
  }

  bool _isBusyPart(String name) => _inflight.keys.any((p) => '${fileNameFor(p)}$_partSuffix' == name);

  /// 캐시 파일 수와 전체 크기 (디버그 화면 표시용, 저장하지 않는다). 폴더가 없으면 0.
  Future<({int files, int bytes})> stats() async {
    var files = 0, bytes = 0;
    try {
      final dir = await directory();
      if (!await dir.exists()) return (files: 0, bytes: 0);
      await for (final e in dir.list(followLinks: false)) {
        if (e is! File) continue;
        files++;
        bytes += await e.length();
      }
    } on Object {
      // 읽지 못하면 센 데까지.
    }
    return (files: files, bytes: bytes);
  }

  /// [paths] 중 캐시에 없는 것만 동시에 [concurrency]건씩 받는다. 사진마다 [timeout].
  /// 기다리지 않아도 된다 (작업은 뒤에서 돈다). 실패한 사진은 이 작업에서 다시 시도하지 않는다.
  MediaPrefetch prefetch(Iterable<String> paths, {required int concurrency, required Duration timeout}) {
    final job = MediaPrefetch._(paths.toSet().toList());
    job.done = _runPrefetch(job, math.max(1, concurrency), timeout);
    return job;
  }

  Future<void> _runPrefetch(MediaPrefetch job, int concurrency, Duration timeout) async {
    try {
      final dir = await directory();
      final queue = Queue<String>();
      for (final p in job.paths) {
        if (job.cancelled) return;
        if (!await _target(dir, p).exists()) queue.add(p);
      }
      job.queued = queue.length;
      Future<void> worker() async {
        while (!job.cancelled && queue.isNotEmpty) {
          final p = queue.removeFirst();
          final f = await file(p, timeout: timeout);
          (f == null ? job.failed : job.fetched).add(p);
        }
      }

      await Future.wait([for (var i = 0; i < math.min(concurrency, queue.length); i++) worker()]);
    } on Object {
      // 미리 받기는 덤이다. 실패해도 지점 화면에서 볼 때 받는다.
    }
  }
}

/// 코스 사진 미리 받기 작업 하나 (코스 한 번 켤 때 하나). 상태는 메모리에만 있다.
class MediaPrefetch {
  MediaPrefetch._(this.paths);

  /// 받을 후보 (코스의 사진 경로 전부).
  final List<String> paths;

  /// 캐시에 없어 받기로 한 수.
  int queued = 0;

  /// 받은 경로, 실패한 경로 (실패한 것은 이 작업에서 다시 시도하지 않는다).
  final Set<String> fetched = {};
  final Set<String> failed = {};

  /// 작업이 끝나면(멈춘 경우 포함) 완료된다. 던지지 않는다.
  late final Future<void> done;

  bool _cancelled = false;
  bool get cancelled => _cancelled;

  /// 남은 받기를 시작하지 않는다. 받는 중인 것(최대 동시 수)은 사진당 시간 제한 안에 끝난다.
  void cancel() => _cancelled = true;
}
