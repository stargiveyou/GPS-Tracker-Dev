// Judge.snapshot() (M3 B3 디버그 오버레이용 읽기 전용 상태).
//   - snapshot은 판정 결과를 바꾸지 않는다 (매 위치마다 불러도 이벤트가 같다).
//   - 상태·확인 수·쿨다운·반경·거리가 판정기 이벤트와 맞는다.
// [합성] 위치 열은 synth.dart로 만든다. Husky 시나리오(docs/scenarios/)를 대신하지 않는다.
import 'package:flutter_test/flutter_test.dart';
import 'package:proximity_guide/judge/judge.dart';
import 'package:proximity_guide/judge/models.dart';

import 'judge_test.dart' show inOrderDrive, setup;
import 'synth.dart';

/// 비교용 이벤트 요약 (이벤트 클래스에는 == 가 없다).
String describe(JudgeEvent e) => switch (e) {
      SpotShown() => 'show ${e.t} ${e.spotIds} ${e.kind.name}',
      ZoneStateChanged() => 'zone ${e.t} ${e.spotIds} ${e.from.name}->${e.to.name} ${e.distanceM}',
      DestinationChanged() => 'dest ${e.t} ${e.toSpotId}',
      SampleSkipped() => 'skip ${e.t} ${e.reason.name}',
      ShowSuppressed() => 'suppressed ${e.t} ${e.spotIds} ${e.waitLeftS}',
      _ => '${e.runtimeType} ${e.t}',
    };

SpotSnapshot of(JudgeSnapshot s, String code) => s.spots.firstWhere((x) => x.spotId == id(code));

void main() {
  test('snapshot을 매 위치마다 불러도 판정 이벤트는 그대로다', () {
    for (final samples in [inOrderDrive(kmh(30)), inOrderDrive(kmh(60), noiseM: 10, accuracy: 10, seed: 3)]) {
      final plain = runJudge(setup(), samples).map(describe).toList();
      final judge = Judge(setup());
      final withSnap = <String>[];
      for (final s in samples) {
        withSnap.addAll(judge.update(s).map(describe));
        judge.snapshot();
      }
      expect(withSnap, plain);
    }
  });

  test('켠 코스가 없으면 snapshot은 null', () {
    expect(Judge(setup(courseOff: true)).snapshot(), isNull);
  });

  test('위치를 받기 전에는 거리·속도가 없고, 지점은 코스 순서로 모두 OUTSIDE', () {
    final s = Judge(setup()).snapshot()!;
    expect(s.t, isNull);
    expect(s.speedMps, isNull);
    expect([for (final x in s.spots) codeOf(x.spotId)], [for (final x in exampleCourse.spots) x.code]);
    expect(s.spots.every((x) => x.state == ZoneState.outside && x.distanceM == null && x.cooldownLeftS == null), isTrue);
    expect(s.accuracyCutM, rules.profile(exampleCourse.roadProfile).accuracyCutM);
    expect(s.enterConfirmCount, rules.enterConfirmCount);
  });

  test('ENTERING 확인 수, INSIDE 뒤 쿨다운, 거리·반경이 판정기 이벤트와 맞는다', () {
    final speed = kmh(30);
    final samples = (PathBuilder()
          ..startAt('9', dx: -300)
          ..driveToSpot('9', speed)
          ..stay(5))
        .samples;
    final judge = Judge(setup());
    final profile = rules.profile(exampleCourse.roadProfile);
    var sawEntering = false;
    double? shownT;
    for (final sample in samples) {
      final events = judge.update(sample);
      final snap = judge.snapshot()!;
      final s9 = of(snap, '9');
      expect(snap.t, sample.t);
      // 반경은 판정과 같은 식: max(지점·프로필 진입 반경, 속도 × 계수), 이탈 = 진입 × 비율.
      final rEnter = [spot('9').enterRadiusM ?? profile.enterRadiusM, snap.speedMps! * profile.speedFactorS]
          .reduce((a, b) => a > b ? a : b);
      expect(s9.enterRadiusM, closeTo(rEnter, 1e-9));
      expect(s9.exitRadiusM, closeTo(spot('9').exitRadiusM ?? rEnter * rules.exitRadiusRatio, 1e-9));
      for (final e in events.whereType<ZoneStateChanged>().where((e) => e.spotIds.contains(id('9')))) {
        expect(s9.state, e.to);
        expect(s9.distanceM, closeTo(e.distanceM, 1e-9), reason: '한 지점 구역의 거리 = 이벤트의 가장 가까운 거리');
        if (e.to == ZoneState.entering) {
          sawEntering = true;
          expect(s9.confirm, 1);
        }
      }
      if (events.whereType<SpotShown>().isNotEmpty) shownT = sample.t;
      if (shownT != null) {
        expect(s9.state, ZoneState.inside);
        expect(s9.confirm, rules.enterConfirmCount);
        expect(s9.cooldownLeftS, closeTo(rules.renotifyWaitS - (sample.t - shownT), 1e-9));
      } else {
        expect(s9.cooldownLeftS, isNull);
      }
    }
    expect(sawEntering || rules.enterConfirmCount == 1, isTrue);
    expect(shownT, isNotNull);
  });

  test('정확도 컷에 걸린 위치는 시각만 바뀌고 거리·상태는 그대로다', () {
    final speed = kmh(30);
    final b = PathBuilder()
      ..startAt('9', dx: -300)
      ..driveToSpot('9', speed, dx: -200);
    final judge = Judge(setup());
    for (final s in b.samples) {
      judge.update(s);
    }
    final before = judge.snapshot()!;
    final cut = rules.profile(exampleCourse.roadProfile).accuracyCutM;
    final last = b.samples.last;
    final bad = LocationSample(t: last.t + 1, lat: last.lat, lng: last.lng, accuracyM: cut + 1, speedMps: speed);
    expect(judge.update(bad).whereType<SampleSkipped>().single.reason, SkipReason.poorAccuracy);
    final after = judge.snapshot()!;
    expect(after.t, bad.t);
    expect(of(after, '9').distanceM, of(before, '9').distanceM);
    expect(of(after, '9').state, of(before, '9').state);
  });

  test('묶음(6-2·5)은 같은 상태를 나눠 가진다', () {
    final judge = Judge(setup());
    for (final s in inOrderDrive(kmh(30))) {
      judge.update(s);
      final snap = judge.snapshot()!;
      final a = of(snap, '6-2'), b = of(snap, '5');
      expect(a.state, b.state);
      expect(a.confirm, b.confirm);
      expect(a.clusterKey, isNotNull);
      expect(a.clusterKey, b.clusterKey);
    }
  });
}
