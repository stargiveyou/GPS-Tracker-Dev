// 디버그 화면. 환경 값, 동기화 상태, 판정 상수, 켠 코스와 목적지, 지점별 마지막 표시 시각.
// M7 전까지 모든 빌드에서 설정 화면으로 들어온다 (M5 현장 테스트용, M3 B4 리더 결정).
// 좌표와 이동 경로는 보여 주지도 저장하지도 않는다.
// 깨우기 기록과 시험 구역 버튼(A3)은 디버그 빌드에서만 붙는다 (kDebugMode 상수라 릴리스에서는 코드가 빠진다).
// 크래시 리포트 '시험 오류 보내기'(M6 D3)는 디버그 빌드이면서 SENTRY_IN_DEBUG=true일 때만 붙는다.
import 'package:flutter/foundation.dart';
import 'package:kakao_map_sdk/kakao_map_sdk.dart' show KakaoMapSdk;
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../background/ui_bridge.dart' show HeadlessRequester;
import '../background/wake_log.dart';
import '../config/env.dart';
import '../crash/crash_reporting.dart';
import '../net/media_cache.dart';
import 'debug_overlay.dart';
import 'permission_screen.dart';
import 'wake_log_section.dart';

/// 크래시 리포트 시험 (M6 D3). [ui]는 화면 엔진에서, [headless]는 헤드리스 판정 엔진에서 잡히지 않은 오류를 던진다
/// ([headless]는 헤드리스가 받았으면 true).
class CrashTestActions {
  const CrashTestActions({required this.ui, required this.headless});
  final void Function() ui;
  final Future<bool> Function() headless;

  /// 이 빌드의 기본값. 디버그 빌드 + SENTRY_IN_DEBUG=true + DSN이 아니면 null (버튼 없음).
  static CrashTestActions? forBuild() => crashTestEnabled
      ? CrashTestActions(ui: () => throwCrashTestErrorLater('ui'), headless: HeadlessRequester().sendDebugTestError)
      : null;
}

class DebugScreen extends StatelessWidget {
  const DebugScreen({super.key, this.crashTest});

  /// 테스트용. null이면 [CrashTestActions.forBuild].
  final CrashTestActions? crashTest;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final r = app.rules;
    final course = app.activeCourse;
    String code(String? id) =>
        course?.spots.where((s) => s.id == id).map((s) => s.code).firstOrNull ?? id ?? '(없음)';
    final sync = app.lastSync;

    Widget row(String k, String v) => ListTile(dense: true, title: Text(k), subtitle: Text(v));
    Widget header(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
          child: Text(t, style: Theme.of(context).textTheme.titleSmall),
        );

    final overlay = DebugOverlayScope.maybeOf(context);
    return Scaffold(
      appBar: AppBar(title: const Text('디버그')),
      body: ListView(
        children: [
          if (overlay != null)
            // 저장하지 않는다. 앱을 다시 켜면 꺼진 상태다 (설정 화면은 B4).
            SwitchListTile(
              key: const ValueKey('debug-overlay-switch'),
              title: const Text('디버그 오버레이'),
              subtitle: const Text('정확도, 속도, 지점별 거리·반경·판정 상태, 추적 모드 (저장하지 않음)'),
              value: overlay.enabled,
              onChanged: overlay.setEnabled,
            ),
          header('환경'),
          row('API_BASE_URL', Env.hasApiBaseUrl ? Env.apiBaseUrl : '(없음: --dart-define-from-file=env.json)'),
          row('KAKAO_NATIVE_APP_KEY', Env.hasKakaoKey ? '설정됨' : '(없음)'),
          if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
            // 지금 설치된 빌드의 서명 키 해시. 카카오 콘솔 Android 플랫폼에 등록한다 (README '카카오 키 해시').
            FutureBuilder<String?>(
              future: KakaoMapSdk.instance.hashKey(),
              builder: (context, snap) => ListTile(
                dense: true,
                title: const Text('카카오 키 해시 (이 빌드)'),
                subtitle: SelectableText(snap.hasError ? '(읽지 못함)' : (snap.data ?? '...')),
              ),
            ),
          row('앱 버전', app.appVersion),
          header('동기화'),
          row('bundle 버전', app.bundle?.version.toString() ?? '(없음)'),
          row('마지막 동기화', sync == null ? '(안 함)' : '${sync.status.name} · ${app.lastSyncAt}'),
          if (sync?.error != null) row('오류', '${sync!.error}'),
          if (app.appOutdated) row('앱 업데이트', '서버 min_app_version(${app.minAppVersion ?? '?'})보다 낮습니다. bundle을 받지 않습니다'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: OutlinedButton(
              onPressed: app.canSync && !app.loading ? app.syncNow : null,
              child: Text(app.activeCourseId != null ? '안내 중에는 동기화하지 않음' : '지금 동기화'),
            ),
          ),
          header('사진 캐시 (B7)'),
          if (app.media == null)
            row('캐시', '(서버 주소 없음)')
          else
            MediaCacheStatsRow(cache: app.media!),
          if (app.mediaPrefetch case final job?)
            row('켠 코스 미리 받기',
                '받을 것 ${job.queued} · 받음 ${job.fetched.length} · 실패 ${job.failed.length}${job.cancelled ? ' · 멈춤' : ''}'),
          header('판정 상수 (assets/rules.json)'),
          if (r == null)
            row('rules', '(읽지 못함) ${app.error ?? ''}')
          else ...[
            for (final p in r.roadProfiles.values)
              row('${p.key} (${p.label})',
                  '진입 ${p.enterRadiusM}m · 속도 계수 ${p.speedFactorS}s · 정확도 컷 ${p.accuracyCutM}m'),
            row('이탈 비율 · 진입 확정 · 재알림',
                '${r.exitRadiusRatio} · ${r.enterConfirmCount}회 · ${r.renotifyWaitS}s'),
            row('주행 판정 · 신호 끊김',
                '${r.drivingSpeedKmh}km/h · ${r.signalGapS}s 초과, 다음 ${r.signalGapSkipCount}개 제외'),
          ],
          header('안내'),
          row('켠 코스', course?.title ?? '(없음)'),
          row('길 안내 목적지', code(app.destinationSpotId)),
          // 구역 중심 좌표는 보여 주지 않는다. 반경만.
          row('투어 구역 반경', app.activeZone == null ? '(켠 코스 없음)' : '${app.activeZone!.radiusM.round()}m'),
          if (app.zoneError != null) row('구역 등록 오류', app.zoneError!),
          header('권한'),
          row('위치', describePermissions(app.permissions)),
          row('알림', switch (app.notificationsEnabled) { true => '허용', false => '꺼짐', null => '(모름)' }),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: OutlinedButton(
              onPressed: () =>
                  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PermissionScreen())),
              child: const Text('권한 설정'),
            ),
          ),
          if (kDebugMode) ...[
            header('깨우기 기록 (디버그 빌드 전용, 좌표 없음)'),
            WakeLogSection(log: WakeLog(app.store.keyValueStore)),
          ],
          if (kDebugMode ? (crashTest ?? CrashTestActions.forBuild()) : null case final t?) ...[
            header('크래시 리포트 시험 (디버그 빌드, SENTRY_IN_DEBUG)'),
            CrashTestSection(actions: t),
          ],
          header('지점별 마지막 표시 시각'),
          if (app.lastShown.isEmpty) row('(없음)', ''),
          for (final e in app.lastShown.entries) row(code(e.key), e.value.toLocal().toString()),
          Padding(
            padding: const EdgeInsets.all(16),
            child: OutlinedButton(
              onPressed: app.lastShown.isEmpty ? null : app.clearLastShown,
              child: const Text('표시 기록 지우기'),
            ),
          ),
        ],
      ),
    );
  }
}

/// '시험 오류 보내기' 버튼 둘 (화면, 헤드리스). 결과를 한 줄로 보인다. 저장하지 않는다.
class CrashTestSection extends StatefulWidget {
  const CrashTestSection({super.key, required this.actions});
  final CrashTestActions actions;

  @override
  State<CrashTestSection> createState() => _CrashTestSectionState();
}

class _CrashTestSectionState extends State<CrashTestSection> {
  String? _result;

  Future<void> _headless() async {
    setState(() => _result = '헤드리스에 보내는 중');
    final ok = await widget.actions.headless();
    if (!mounted) return;
    setState(() => _result = ok ? '헤드리스가 시험 오류를 던졌습니다' : '헤드리스가 없거나 답이 없습니다 (투어 구역 안에서 시험)');
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('가짜 좌표가 섞인 오류를 보냅니다. Sentry 화면에 숫자가 보이면 거르기 실패입니다.'),
            Wrap(spacing: 8, children: [
              OutlinedButton(
                key: const ValueKey('crash-test-ui'),
                onPressed: () {
                  widget.actions.ui();
                  setState(() => _result = '화면 엔진에서 시험 오류를 던졌습니다');
                },
                child: const Text('시험 오류 보내기 (화면)'),
              ),
              OutlinedButton(
                key: const ValueKey('crash-test-headless'),
                onPressed: _headless,
                child: const Text('시험 오류 보내기 (헤드리스)'),
              ),
            ]),
            if (_result case final r?) Text(r, key: const ValueKey('crash-test-result')),
          ],
        ),
      );
}

/// 사진 캐시 파일 수와 크기. 화면을 열 때와 새로 고침을 누를 때만 폴더를 센다 (다시 그릴 때마다 세지 않는다).
/// 값은 저장하지 않는다.
class MediaCacheStatsRow extends StatefulWidget {
  const MediaCacheStatsRow({super.key, required this.cache});

  final MediaCache cache;

  @override
  State<MediaCacheStatsRow> createState() => _MediaCacheStatsRowState();
}

class _MediaCacheStatsRowState extends State<MediaCacheStatsRow> {
  late Future<({int files, int bytes})> _stats = widget.cache.stats();

  @override
  void didUpdateWidget(MediaCacheStatsRow old) {
    super.didUpdateWidget(old);
    if (!identical(old.cache, widget.cache)) _stats = widget.cache.stats();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<({int files, int bytes})>(
      future: _stats,
      builder: (context, snap) => ListTile(
        dense: true,
        title: const Text('캐시 파일'),
        subtitle: Text(snap.data == null
            ? '...'
            : '${snap.data!.files}개 · ${(snap.data!.bytes / 1024).toStringAsFixed(1)} KB'),
        trailing: IconButton(
          tooltip: '새로 고침',
          icon: const Icon(Icons.refresh),
          onPressed: () => setState(() {
            _stats = widget.cache.stats();
          }),
        ),
      ),
    );
  }
}
