// 화면 자리 연기 시험: 코스 목록 → 상세 → 켜기/끄기(한 번에 한 코스).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:proximity_guide/app_state.dart';
import 'package:proximity_guide/config/rules_loader.dart';
import 'package:proximity_guide/config/sync_policy.dart';
import 'package:proximity_guide/data/bundle.dart';
import 'package:proximity_guide/data/local_store.dart';
import 'package:proximity_guide/main.dart';
import 'package:proximity_guide/net/media_cache.dart';
import 'package:proximity_guide/net/sync_service.dart';
import 'package:proximity_guide/ui/debug_screen.dart' show MediaCacheStatsRow;
import 'package:proximity_guide/ui/update_screen.dart';

Bundle _twoCourses() {
  final j = jsonDecode(File('test/fixtures/hongseong_bundle.json').readAsStringSync()) as Map<String, dynamic>;
  final g = (j['groups'] as List).first as Map<String, dynamic>;
  final g2 = Map<String, dynamic>.of(g)
    ..['id'] = 'course-copy'
    ..['title'] = '복사 코스'
    ..['sort_order'] = 2;
  j['groups'] = [g, g2];
  return Bundle.fromJson(j);
}

/// 부를 때마다 [result]를 바로 돌려주고 횟수를 센다.
class CountingSync implements SyncService {
  CountingSync(this.result);
  SyncResult result;
  var calls = 0;

  @override
  Future<SyncResult> sync() async {
    calls++;
    return result;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// 앱을 뒤로 보냈다가 다시 앞으로 가져온다 (resumed).
void _backAndForth(WidgetTester tester) {
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
  tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
}

void main() {
  testWidgets('서버 주소도 캐시도 없으면 안내 문구를 보여 준다', (tester) async {
    final state = AppState(store: LocalStore(MemoryStore()), sync: null, loadRules: loadRules, appVersion: '1.0.0');
    await tester.pumpWidget(ProximityGuideApp(state: state));
    await tester.runAsync(state.init);
    await tester.pump();
    expect(find.textContaining('코스 데이터가 없습니다'), findsOneWidget);
    expect(state.rules, isNotNull);
  });

  testWidgets('코스 켜기는 한 번에 한 코스, 목적지는 순서상 첫 지점', (tester) async {
    final store = LocalStore(MemoryStore());
    await store.saveBundle(_twoCourses());
    final state = AppState(store: store, sync: null, loadRules: loadRules, appVersion: '1.0.0');
    await tester.pumpWidget(ProximityGuideApp(state: state));
    await tester.runAsync(state.init);
    await tester.pump();

    await tester.tap(find.text('홍성 예제 코스'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('안내 켜기'));
    await tester.pumpAndSettle();
    expect(state.activeCourseId, 'course-hongseong');
    expect(state.destinationSpotId, 'spot-9');
    expect(await store.loadActiveCourseId(), 'course-hongseong');

    // 켜면 홈이 메인 화면으로 바뀐다 (켠 코스 이름).
    expect(tester.widget<Text>(find.byKey(const ValueKey('active-course-title'))).data, '홍성 예제 코스');

    await state.enableCourse('course-copy');
    expect(state.activeCourseId, 'course-copy');
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(find.byKey(const ValueKey('active-course-title'))).data, '복사 코스');

    await state.disableCourse();
    expect(state.activeCourseId, isNull);
    expect(await store.loadDestination(), isNull);
  });

  testWidgets('앱이 다시 앞으로 오면 동기화하고, 코스를 켜 둔 동안(투어 중)에는 하지 않는다', (tester) async {
    var mono = Duration.zero;
    final store = LocalStore(MemoryStore());
    await store.saveBundle(_twoCourses());
    final sync = CountingSync(const SyncResult(SyncStatus.upToDate));
    final state = AppState(store: store, sync: sync, loadRules: loadRules, appVersion: '1.0.0', elapsed: () => mono);
    await tester.pumpWidget(ProximityGuideApp(state: state));
    await tester.runAsync(state.init);
    await tester.pump();
    expect(sync.calls, 1, reason: '앱 실행 때');

    // 최소 간격 안: 건너뜀.
    _backAndForth(tester);
    await tester.pump();
    expect(sync.calls, 1);

    // 최소 간격 뒤: 동기화.
    mono += SyncPolicy.resumeMinInterval;
    _backAndForth(tester);
    await tester.pump();
    expect(sync.calls, 2);

    // '안내 켜기'(안내 시작)는 간격과 상관없이 동기화한 뒤 켠다.
    await tester.tap(find.text('홍성 예제 코스'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('안내 켜기'));
    await tester.pumpAndSettle();
    expect(sync.calls, 3);
    expect(state.activeCourseId, 'course-hongseong');

    // 투어 중: 앞으로 와도 동기화하지 않는다.
    mono += SyncPolicy.resumeMinInterval * 10;
    _backAndForth(tester);
    await tester.pump();
    expect(sync.calls, 3);
  });

  testWidgets('앱 버전이 낮으면 업데이트 안내 화면을 한 번 띄우고, 닫으면 저장된 코스로 계속 쓴다', (tester) async {
    var mono = Duration.zero;
    final store = LocalStore(MemoryStore());
    await store.saveBundle(_twoCourses());
    final sync = CountingSync(
        const SyncResult(SyncStatus.outdated, appOutdated: true, minAppVersion: '2.0.0'));
    final state = AppState(store: store, sync: sync, loadRules: loadRules, appVersion: '1.0.0', elapsed: () => mono);
    await tester.pumpWidget(ProximityGuideApp(state: state));
    await tester.runAsync(state.init);
    await tester.pumpAndSettle();

    expect(find.text(UpdateScreen.title), findsOneWidget);
    expect(find.textContaining('필요한 최소 버전: 2.0.0'), findsOneWidget);
    // 스토어 링크는 아직 없어 자리만 있다 (눌리지 않음).
    expect(find.textContaining(UpdateScreen.storeLabel), findsOneWidget);

    await tester.tap(find.text(UpdateScreen.continueLabel));
    await tester.pumpAndSettle();
    expect(find.text(UpdateScreen.title), findsNothing);
    // 막지 않는다: 저장된 코스 목록과 배너가 보인다.
    expect(find.text('홍성 예제 코스'), findsOneWidget);
    expect(find.text(UpdateBanner.text), findsOneWidget);

    // 같은 실행에서 다시 낮다고 나와도 화면을 다시 자동으로 띄우지 않는다.
    mono += SyncPolicy.resumeMinInterval;
    _backAndForth(tester);
    await tester.pumpAndSettle();
    expect(sync.calls, 2);
    expect(find.text(UpdateScreen.title), findsNothing);

    // 배너를 누르면 다시 볼 수 있다.
    await tester.tap(find.text(UpdateBanner.text));
    await tester.pumpAndSettle();
    expect(find.text(UpdateScreen.title), findsOneWidget);
    await tester.tap(find.text(UpdateScreen.continueLabel));
    await tester.pumpAndSettle();

    // 코스는 켤 수 있다.
    await tester.tap(find.text('홍성 예제 코스'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('안내 켜기'));
    await tester.pumpAndSettle();
    expect(state.activeCourseId, 'course-hongseong');
  });

  testWidgets('디버그 사진 캐시 행은 다시 그려도 폴더를 다시 세지 않고, 새로 고침을 누를 때만 센다', (tester) async {
    final cache = _CountingStatsCache();
    final rebuild = ValueNotifier(0);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ValueListenableBuilder<int>(
          valueListenable: rebuild,
          builder: (_, n, _) => Column(children: [Text('$n'), MediaCacheStatsRow(cache: cache)]),
        ),
      ),
    ));
    await tester.pump();
    expect(find.text('3개 · 2.0 KB'), findsOneWidget);
    for (var i = 1; i <= 3; i++) {
      rebuild.value = i;
      await tester.pump();
    }
    expect(cache.calls, 1);
    await tester.tap(find.byTooltip('새로 고침'));
    await tester.pump();
    expect(cache.calls, 2);
  });
}

class _CountingStatsCache extends MediaCache {
  _CountingStatsCache()
      : super(
          fetch: (path, {abortTrigger}) => throw UnimplementedError(),
          directory: () => throw UnimplementedError(),
        );
  var calls = 0;

  @override
  Future<({int files, int bytes})> stats() async {
    calls++;
    return (files: 3, bytes: 2048);
  }
}
