// 코스를 켠 시각(active_course_started_at, Husky 승인 2026-12-13) → sessionStartT.
//
// 헤드리스 엔진이 다시 떠도(OS가 서비스를 죽였다 다시 깨운 경우) 이번 투어에서 이미 표시한 지점을
// 길 안내 목적지로 다시 고르지 않는지, 지난 투어의 표시 시각은 목적지 고르기에 쓰지 않는지 본다.
//
// [합성] 위치 열은 test/judge/synth.dart로 만든다. Husky 시나리오(docs/scenarios/)를 대신하지 않는다.
// 시각: 위치 t와 저장 시각은 같은 epoch 초 기준이다. 투어 시작 t0를 크게 잡아 지난 투어 시각을 앞에 둔다.
import 'package:flutter_test/flutter_test.dart';
import 'package:proximity_guide/background/background_runner.dart';
import 'package:proximity_guide/background/channels.dart';
import 'package:proximity_guide/background/tour_zone.dart';
import 'package:proximity_guide/data/local_store.dart';
import 'package:proximity_guide/judge/models.dart';

import '../judge/synth.dart';
import 'background_test.dart' show FakeNotifier;

class FakeHost implements BackgroundHost {
  var stops = 0;
  @override
  Future<String?> ready() async => null;
  @override
  Future<void> stopLocationService() async => stops++;
  @override
  Future<void> registerZone(TourZone zone) async {}
  @override
  Future<void> bootDone({bool retry = false}) async {}
}

const double t0 = 1800000000; // 투어를 켠 시각 (epoch 초)
DateTime at(double t) => DateTime.fromMillisecondsSinceEpoch((t * 1000).round(), isUtc: true);

/// 헤드리스 엔진 하나 = BackgroundRunner 하나. 같은 저장소로 새로 만들면 엔진 재시작과 같다.
Future<(BackgroundRunner, FakeNotifier)> startEngine(LocalStore store) async {
  final notifier = FakeNotifier();
  final r = BackgroundRunner(
    store: store,
    rules: rules,
    host: FakeHost(),
    notifier: notifier,
    now: () => DateTime.utc(2026, 12, 13, 10),
  );
  await r.start();
  return (r, notifier);
}

Future<void> feed(BackgroundRunner r, Iterable<LocationSample> samples) async {
  for (final s in samples) {
    await r.onLocation(s);
  }
}

/// 지점 8만 지나간다 (동쪽에서 들어와 북쪽으로 나감, 다른 지점 반경 밖). 목적지(9)가 아니라 목적지는 그대로.
List<LocationSample> passBy8(double startT) {
  final (x8, y8) = xy('8');
  return (PathBuilder(t: startT)
        ..start(x8 + 400, y8)
        ..driveToSpot('8', kmh(30))
        ..driveTo(x8, y8 + 400, kmh(30)))
      .samples;
}

/// 지점 9에 들렀다 나간다 (서쪽에서).
List<LocationSample> visit9(double startT) => (PathBuilder(t: startT)
      ..startAt('9', dx: -400)
      ..driveToSpot('9', kmh(30))
      ..driveTo(-400, -100, kmh(30)))
    .samples;

Future<LocalStore> tourStore({DateTime? startedAt, Map<String, DateTime> lastShown = const {}}) async {
  final store = LocalStore(MemoryStore());
  await store.saveBundle(exampleBundle);
  await store.saveActiveCourseId(exampleCourse.id);
  await store.saveDestination(id('9'));
  await store.saveCourseStartedAt(startedAt);
  await store.saveLastShown(lastShown);
  return store;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('헤드리스를 두 번 시작해도 이번 투어에서 이미 표시한 지점(8)을 목적지로 고르지 않는다', () async {
    final store = await tourStore(startedAt: at(t0));

    // 엔진 1: 8을 스쳐 지난다 → 8 표시, 목적지는 9 그대로.
    final (e1, n1) = await startEngine(store);
    await feed(e1, passBy8(t0 + 10));
    expect(n1.shown.map((s) => codeOf(s.spotId)), ['8']);
    expect(await store.loadDestination(), id('9'));

    // 엔진 재시작 (OS가 죽였다 다시 깨움). 메모리에 남은 것은 없고 저장소만 있다.
    final (e2, n2) = await startEngine(store);
    await feed(e2, visit9(t0 + 1000));
    expect(n2.shown.map((s) => codeOf(s.spotId)), ['9']);
    // 9 다음 순서는 8이지만 이번 투어에서 이미 표시했으므로 7로 넘긴다.
    expect(codeOf(await store.loadDestination()), '7');
  });

  test('대조: 켠 시각이 없으면(A3까지) 재시작한 엔진은 8을 다시 목적지로 고른다', () async {
    final store = await tourStore(startedAt: null);
    final (e1, _) = await startEngine(store);
    await feed(e1, passBy8(t0 + 10));
    final (e2, _) = await startEngine(store);
    await feed(e2, visit9(t0 + 1000));
    expect(codeOf(await store.loadDestination()), '8');
  });

  test('지난 투어(켠 시각 전)에 표시한 지점은 목적지 고르기에서 무시한다', () async {
    // 어제 8을 표시했다 (재알림 대기는 이미 지남). 오늘 다시 켠 투어에서는 아직 안 본 지점이다.
    final store = await tourStore(startedAt: at(t0), lastShown: {id('8'): at(t0 - 86400)});
    final (e, n) = await startEngine(store);
    await feed(e, visit9(t0 + 10));
    expect(n.shown.map((s) => codeOf(s.spotId)), ['9']);
    expect(codeOf(await store.loadDestination()), '8');
  });

  test('켠 시각 직후에 표시한 지점도 이번 투어로 센다 (경계 포함)', () async {
    final store = await tourStore(startedAt: at(t0), lastShown: {id('8'): at(t0)});
    final (e, _) = await startEngine(store);
    await feed(e, visit9(t0 + 1000));
    expect(codeOf(await store.loadDestination()), '7');
  });

  test('돌고 있는 엔진은 화면이 요청한 목적지를 판정기에 넣어 따른다', () async {
    final store = await tourStore(startedAt: at(t0));
    final (e, _) = await startEngine(store);
    // 화면에서 목적지를 8로 바꿨다 (안내 중에는 헤드리스에 요청한다. ui_bridge 'setDestination').
    await e.setDestinationFromUser(id('8'));
    expect(await store.loadDestination(), id('8'));
    await feed(e, passBy8(t0 + 10));
    // 8이 목적지였으므로 표시 뒤 다음 순서(7)로 넘어간다. 엔진이 처음 읽은 9에 머물지 않는다.
    expect(codeOf(await store.loadDestination()), '7');
  });
}
