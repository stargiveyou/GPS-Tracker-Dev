// 동기화 (docs/plan.md '앱의 데이터 동기화').
//
//   GET /api/version → 앱이 min_app_version보다 낮으면 bundle을 받지 않고 끝 (업데이트 안내)
//                    → 저장된 버전과 같으면 끝 (요청 1건)
//   다르면 GET /api/bundle (If-None-Match: "v<저장된 버전>") → 200이면 저장, 304면 그대로
//   받은 bundle의 min_app_version을 저장 전에 다시 확인한다 (두 요청 사이에 올랐을 수 있다). 낮으면 저장하지 않는다.
//   실패하거나 동기화 전체 시간 예산(SyncPolicy.syncTotalTimeout)을 넘으면 저장된 데이터로 계속한다.
//   시간이 넘으면 진행 중인 요청을 취소하고, 늦게 온 응답은 저장하지 않는다.
//
// ngrok 무료 한도(요청 수, 나가는 데이터) 때문에 버전이 바뀌었을 때만 bundle을 받는다.
// 투어 중(코스를 켜 둔 동안)에는 부르지 않는다. 언제 부를지는 호출하는 쪽(AppState)이 정한다.
//
// min_app_version은 '앱 버전과 DB 구조 호환'(docs/plan.md 기술 보완 14)을 위한 값이다. 낮은 앱은 새 bundle 형식을
// 잘못 읽을 수 있으므로 받지 않고, 기기에 저장된 bundle로 계속 쓰게 한다 (막지 않고 안내만, M3 B2 리더 결정).
//
// sync()는 예외를 던지지 않는다. 저장소 오류도 failed로 돌려준다.
import 'dart:async';

import '../config/sync_policy.dart';
import '../data/bundle.dart';
import '../data/local_store.dart';
import 'api_client.dart';

enum SyncStatus {
  /// 서버 버전이 저장된 버전과 같아 bundle을 받지 않았다.
  upToDate,

  /// 새 bundle을 받아 저장했다.
  updated,

  /// 앱이 서버 min_app_version보다 낮아 bundle을 받지 않았다(또는 받았지만 저장하지 않았다).
  /// 저장된 데이터로 계속하고 업데이트를 안내한다.
  outdated,

  /// 서버에 닿지 못했거나 오류·시간 초과·저장소 오류. 저장된 데이터로 계속한다.
  failed,
}

class SyncResult {
  const SyncResult(this.status, {this.bundle, this.error, this.appOutdated = false, this.minAppVersion});
  final SyncStatus status;

  /// 동기화 뒤 쓸 bundle (저장된 것 또는 새로 받은 것). 아직 한 번도 못 받았거나 저장소를 읽지 못했으면 null.
  final Bundle? bundle;
  final Object? error;

  /// 서버 min_app_version보다 앱 버전이 낮다. 업데이트 안내를 띄운다.
  final bool appOutdated;

  /// 서버가 알려 준 min_app_version (안내 화면 표시용). 서버에 닿지 못했으면 null.
  final String? minAppVersion;
}

class SyncService {
  SyncService({
    required this.api,
    required this.store,
    required this.appVersion,
    this.totalTimeout = SyncPolicy.syncTotalTimeout,
  });

  final ApiClient api;
  final LocalStore store;

  /// pubspec version의 이름 부분 (예: 1.0.0).
  final String appVersion;

  /// 동기화 한 번(version + bundle)에 쓰는 시간 예산.
  final Duration totalTimeout;

  Future<SyncResult> sync() async {
    final Bundle? cached;
    try {
      cached = await store.loadBundle();
    } on Object catch (e) {
      return SyncResult(SyncStatus.failed, error: e);
    }

    final abort = Completer<void>();
    final timedOut = Completer<SyncResult>();
    var committing = false;
    // 저장을 시작한 뒤에는 끊지 않는다 (저장했는데 실패로 보고하는 일이 없게).
    final timer = Timer(totalTimeout, () {
      if (committing) return;
      abort.complete();
      timedOut.complete(SyncResult(
        SyncStatus.failed,
        bundle: cached,
        error: TimeoutException('동기화 시간 초과', totalTimeout),
      ));
    });

    Future<SyncResult> run() async {
      try {
        final v = await api.getVersion(abortTrigger: abort.future);
        final min = v.minAppVersion;
        if (isVersionLower(appVersion, min)) {
          return SyncResult(SyncStatus.outdated, bundle: cached, appOutdated: true, minAppVersion: min);
        }
        if (cached != null && cached.version == v.version) {
          return SyncResult(SyncStatus.upToDate, bundle: cached, minAppVersion: min);
        }
        // 시간 예산이 version 응답 직후에 끝났으면 bundle을 요청하지 않는다 (요청 수 아끼기).
        if (abort.isCompleted) throw TimeoutException('동기화 시간 초과', totalTimeout);
        final res = await api.getBundle(etag: cached?.etag, abortTrigger: abort.future);
        if (res.notModified) {
          return SyncResult(SyncStatus.upToDate, bundle: cached, minAppVersion: min);
        }
        final fresh = res.bundle!;
        final freshMin = fresh.minAppVersion ?? min;
        // 두 요청 사이에 min_app_version이 올랐으면 이 앱이 읽으면 안 되는 형식일 수 있다. 저장하지 않는다.
        if (isVersionLower(appVersion, freshMin)) {
          return SyncResult(SyncStatus.outdated, bundle: cached, appOutdated: true, minAppVersion: freshMin);
        }
        if (abort.isCompleted) throw TimeoutException('동기화 시간 초과', totalTimeout);
        committing = true;
        await store.saveBundle(fresh);
        return SyncResult(SyncStatus.updated, bundle: fresh, minAppVersion: freshMin);
      } on Object catch (e) {
        return SyncResult(SyncStatus.failed, bundle: cached, error: e);
      }
    }

    try {
      return await Future.any([run(), timedOut.future]);
    } finally {
      timer.cancel();
    }
  }
}

/// a < b 인지 (점으로 나눈 숫자 비교, 1.2 == 1.2.0). b가 없거나 읽을 수 없으면 false.
bool isVersionLower(String a, String? b) {
  if (b == null || b.isEmpty) return false;
  List<int>? parts(String s) {
    final out = <int>[];
    for (final p in s.split('+').first.split('.')) {
      final n = int.tryParse(p);
      if (n == null) return null;
      out.add(n);
    }
    return out;
  }

  final pa = parts(a), pb = parts(b);
  if (pa == null || pb == null) return false;
  for (var i = 0; i < pa.length || i < pb.length; i++) {
    final x = i < pa.length ? pa[i] : 0;
    final y = i < pb.length ? pb[i] : 0;
    if (x != y) return x < y;
  }
  return false;
}
