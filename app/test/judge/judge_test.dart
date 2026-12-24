// 판정 모듈 단위 테스트 — 직접 합성한 위치 열로 돌린다.
//
// [합성] 이 테스트는 Husky가 docs/scenarios/에 쓰는 시나리오(실제 주행·모의 로그와 기대 결과)를
// 대신하지 않는다. 판정 규칙(contracts/rules.md)을 코드가 따르는지 확인할 뿐이다.
// 판정 숫자는 assets/rules.json에서 읽어 쓰고, 테스트에 따로 적지 않는다.
//
// 예제 코스 평면 좌표(지점 9 원점, m, 대략): 9 (0,0), 8 (855,25), 7 (419,153), 6-1 (545,-6),
// 6-2 (89,1129), 5 (112,1140), 4 (277,292).
import 'package:flutter_test/flutter_test.dart';
import 'package:proximity_guide/judge/judge.dart';
import 'package:proximity_guide/judge/models.dart';

import 'synth.dart';

final national = rules.profile('national');

JudgeSetup setup({
  JudgeCourse? course,
  bool courseOff = false,
  String? destination = '__first__',
  Map<String, double> lastShown = const {},
}) {
  final c = courseOff ? null : (course ?? exampleCourse);
  return JudgeSetup(
    rules: rules,
    course: c,
    destinationSpotId: destination == '__first__' ? c?.firstSpotId : destination,
    lastShownAt: lastShown,
  );
}

/// 9 → 8 → 7 → 6-1 → (6-2·5) → 4 를 다른 지점 반경을 피해 순서대로 지나는 길.
List<LocationSample> inOrderDrive(double speed, {double noiseM = 0, double accuracy = 5, int seed = 1}) =>
    (PathBuilder(noiseM: noiseM, accuracy: accuracy, seed: seed)
      ..start(-400, 0)
      ..driveToSpot('9', speed)
      ..driveTo(0, -250, speed)
      ..driveTo(855, -250, speed)
      ..driveToSpot('8', speed)
      ..driveTo(855, 400, speed)
      ..driveTo(600, 400, speed)
      ..driveToSpot('7', speed) // 북동쪽에서 들어가 4와 200m 가까이 거리를 둔다
      ..driveToSpot('6-1', speed)
      ..driveTo(650, -6, speed)
      ..driveTo(650, 1135, speed)
      ..driveTo(-150, 1135, speed)
      ..driveToSpot('4', speed)
      ..driveTo(-200, 292, speed))
    .samples;

void main() {
  group('[합성, Husky 시나리오 대체 아님] 순서', () {
    test('순서대로 지나면 지점마다 한 번씩 표시하고 목적지가 순서대로 넘어간다', () {
      final events = runJudge(setup(), inOrderDrive(kmh(30)));
      expect(shownCodes(events), ['9', '8', '7', '6-1', '5·6-2', '4']);
      expect(destChanges(events).map((e) => codeOf(e.toSpotId)).toList(), ['8', '7', '6-1', '6-2', '4', null]);
    });

    test('위치에 잡음(정확도 10m)이 있어도 지점마다 한 번씩만 표시한다', () {
      for (var seed = 1; seed <= 20; seed++) {
        for (final v in [kmh(30), kmh(60)]) {
          final events = runJudge(setup(), inOrderDrive(v, noiseM: 10, accuracy: 10, seed: seed));
          // 묶음은 가까운 지점이 먼저라 순서가 바뀔 수 있어, 묶음 안 번호는 정렬해서 비교한다.
          final got = [for (final c in shownCodes(events)) (c.split('·')..sort()).join('·')];
          expect(got, ['9', '8', '7', '6-1', '5·6-2', '4'], reason: 'seed=$seed, v=${(v * 3.6).round()}km/h');
        }
      }
    });

    test('순서와 다르게 지나면(9→8 사이 6-1) 6-1을 즉시 표시하고 목적지는 8로 남는다', () {
      final s = kmh(30);
      final events = runJudge(
        setup(),
        (PathBuilder()
              ..start(-400, 0)
              ..driveToSpot('9', s)
              ..driveToSpot('8', s) // 6-1 옆 약 21m를 지난다
              ..driveTo(855, 400, s)
              ..driveTo(419, 400, s)
              ..driveToSpot('7', s))
            .samples,
      );
      expect(shownCodes(events), ['9', '6-1', '8', '7']);
      final changes = destChanges(events);
      // 6-1 표시 때는 목적지가 바뀌지 않는다.
      final shown61 = shows(events)[1];
      expect(changes.where((c) => c.t == shown61.t), isEmpty);
      expect(changes.map((e) => '${codeOf(e.fromSpotId)}→${codeOf(e.toSpotId)}').toList(),
          ['9→8', '8→7', '7→6-2']); // 7 다음은 이미 표시한 6-1을 건너뛴다
    });

    test('사용자가 고른 목적지가 아닌 지점을 지나면 목적지는 그대로', () {
      final s = kmh(30);
      final events = runJudge(
        setup(destination: id('4')),
        (PathBuilder()
              ..start(-400, 0)
              ..driveToSpot('9', s)
              ..driveTo(0, -300, s))
            .samples,
      );
      expect(shownCodes(events), ['9']);
      expect(destChanges(events), isEmpty);
    });
  });

  group('[합성, Husky 시나리오 대체 아님] 묶음', () {
    test('같은 cluster_key(6-2·5)는 한 번만 표시하고, 더 가까운 지점이 먼저다', () {
      final s = kmh(30);
      final fromWest = runJudge(
        setup(),
        (PathBuilder()
              ..start(-300, 1129)
              ..driveTo(400, 1135, s)
              ..driveTo(400, 1600, s))
            .samples,
      );
      expect(shownCodes(fromWest), ['6-2·5']);
      expect(shows(fromWest).single.clusterKey, isNotNull);

      final fromEast = runJudge(
        setup(),
        (PathBuilder()
              ..start(500, 1140)
              ..driveTo(-300, 1129, s))
            .samples,
      );
      expect(shownCodes(fromEast), ['5·6-2']);
    });

    test('목적지가 묶음 안 지점이면 묶음 다음 지점(4)으로 넘어간다', () {
      final s = kmh(30);
      final events = runJudge(
        setup(destination: id('5')),
        (PathBuilder()
              ..start(-300, 1129)
              ..driveTo(400, 1135, s))
            .samples,
      );
      expect(destChanges(events).map((e) => codeOf(e.toSpotId)).toList(), ['4']);
    });

    test('묶음 멤버가 순서상 떨어져 있으면 목적지 바로 다음 지점으로 넘어가고, 묶음 다른 멤버만 건너뛴다', () {
      // contracts/rules.md '해석': 코스 순서에서 (목적지) 다음 지점 중 아직 표시하지 않은 첫 지점, 묶음은 한 지점처럼.
      // 순서를 9, 6-2, 8, 5, 4로 바꿔 묶음(6-2·5) 사이에 8을 둔다. 목적지 6-2로 묶음을 표시하면 8이 다음이다
      // (묶음의 마지막 멤버 5 뒤에서 찾으면 8을 건너뛰고 4가 된다).
      JudgeSpot at(String code, int order) {
        final s = spot(code);
        return JudgeSpot(
          id: s.id,
          code: s.code,
          lat: s.lat,
          lng: s.lng,
          sortOrder: order,
          enterRadiusM: s.enterRadiusM,
          exitRadiusM: s.exitRadiusM,
          clusterKey: s.clusterKey,
        );
      }

      final course = JudgeCourse(
        id: exampleCourse.id,
        roadProfile: exampleCourse.roadProfile,
        spots: [at('9', 1), at('6-2', 2), at('8', 3), at('5', 4), at('4', 5)],
      );
      final drive = (PathBuilder()
            ..start(-300, 1129)
            ..driveTo(400, 1135, kmh(30)))
          .samples;
      final fromFirst = runJudge(setup(course: course, destination: id('6-2')), drive);
      expect(shownCodes(fromFirst), hasLength(1));
      expect(destChanges(fromFirst).map((e) => codeOf(e.toSpotId)).toList(), ['8']);

      // 목적지가 뒤쪽 멤버(5)면 5 다음인 4.
      final fromLast = runJudge(setup(course: course, destination: id('5')), drive);
      expect(destChanges(fromLast).map((e) => codeOf(e.toSpotId)).toList(), ['4']);
    });
  });

  group('[합성, Husky 시나리오 대체 아님] 경계와 재알림', () {
    test('진입 반경 경계에서 신호 대기(흔들림)해도 반복 표시하지 않는다', () {
      final rEnter = national.enterRadiusM;
      final rExit = rEnter * rules.exitRadiusRatio;
      final edge = rEnter - 15; // 반경 바로 안쪽에 선다
      final events = runJudge(
        setup(),
        (PathBuilder()
              ..start(-400, 0)
              ..driveTo(-rEnter - 30, 0, kmh(20))
              ..driveTo(-edge, 0, rules.drivingSpeedMps * 0.5) // 신호 앞에서 천천히 선다
              ..stay(300, jitter: (i) {
                // 반경 안팎을 오가는 흔들림, 가끔 이탈 반경 바로 안까지 튄다.
                if (i % 37 == 0) return (-(rExit - 5) + edge, 0);
                return (i.isEven ? -25.0 : 20.0, 0);
              }))
            .samples,
      );
      expect(shownCodes(events), ['9']);
      expect(shows(events).single.kind, ShowKind.toastAndPage);
    });

    test('재알림 대기(renotify_wait_s) 안에 다시 들어오면 표시하지 않고, 지나면 다시 표시한다', () {
      final s = kmh(30);
      final b = PathBuilder()
        ..start(-400, 0)
        ..driveToSpot('9', s)
        ..driveTo(-400, 0, s) // 이탈 반경 밖으로 나감
        ..driveToSpot('9', s) // 대기 안에 다시 들어옴
        ..driveTo(-400, 0, s)
        ..stay(rules.renotifyWaitS.toInt())
        ..driveToSpot('9', s); // 대기가 지난 뒤
      final events = runJudge(setup(destination: null), b.samples);
      final shown = shows(events);
      expect(shown.length, 2);
      expect(shown[1].t - shown[0].t, greaterThanOrEqualTo(rules.renotifyWaitS));
      expect(events.whereType<ShowSuppressed>().length, 1);
    });

    test('기기에 저장된 마지막 표시 시각도 재알림 대기에 쓴다', () {
      final samples = (PathBuilder()
            ..start(-400, 0)
            ..driveToSpot('9', kmh(30)))
          .samples;
      final recent = runJudge(setup(lastShown: {id('9'): samples.first.t - 60}), samples);
      expect(shows(recent), isEmpty);
      final old = runJudge(setup(lastShown: {id('9'): samples.first.t - rules.renotifyWaitS - 60}), samples);
      expect(shownCodes(old), ['9']);
    });
  });

  group('[합성, Husky 시나리오 대체 아님] 주행', () {
    test('60km/h면 헤드업(페이지 자동 열림 없음)이고 진입 반경이 속도 × 계수로 늘어난다', () {
      final v = kmh(60);
      final speedRadius = v * national.speedFactorS;
      expect(speedRadius, greaterThan(national.enterRadiusM)); // 국도 60km/h는 속도 반경이 더 크다
      final probe = (national.enterRadiusM + speedRadius) / 2; // 프리셋 반경 밖, 속도 반경 안
      final events = runJudge(
        setup(),
        (PathBuilder()
              ..start(-probe - 30 * v, 0)
              ..driveTo(-probe, 0, v)
              ..driveToSpot('9', v)
              ..driveTo(0, -600, v))
            .samples,
      );
      expect(shownCodes(events), ['9']);
      final shown = shows(events).single;
      expect(shown.kind, ShowKind.headsUp);
      expect(events.whereType<SpotShown>().where((e) => e.kind == ShowKind.toastAndPage), isEmpty);
      final entering = events.whereType<ZoneStateChanged>().firstWhere((e) => e.to == ZoneState.entering);
      expect(entering.distanceM, greaterThan(national.enterRadiusM));
    });

    test('주행 판정 속도 미만이면 토스트+설명 페이지, 이상이면 헤드업', () {
      List<JudgeEvent> at(double v) => runJudge(
            setup(),
            (PathBuilder()
                  ..start(-400, 0)
                  ..driveToSpot('9', v))
                .samples,
          );
      expect(shows(at(rules.drivingSpeedMps * 0.5)).single.kind, ShowKind.toastAndPage);
      expect(shows(at(rules.drivingSpeedMps)).single.kind, ShowKind.headsUp);
    });
  });

  group('[합성, Husky 시나리오 대체 아님] 신호 끊김', () {
    test('signal_gap_s를 넘게 끊기면 돌아온 위치 signal_gap_skip_count개를 판정에서 뺀다', () {
      final s = kmh(30);
      final b = PathBuilder()
        ..start(-400, 0)
        ..driveTo(-national.enterRadiusM - 40, 0, s)
        ..gap(rules.signalGapS + 3)
        ..start(-national.enterRadiusM + 20, 0); // 끊긴 동안 반경 안으로 들어옴
      final resumeIndex = b.samples.length;
      b.driveToSpot('9', s);
      final events = runJudge(setup(), b.samples);

      expect(events.whereType<SignalGap>().length, 1);
      final skipped = events.whereType<SampleSkipped>().where((e) => e.reason == SkipReason.afterSignalGap);
      expect(skipped.length, rules.signalGapSkipCount);
      // 제외한 뒤 enter_confirm_count개가 이어져야 표시한다.
      final expectedT = b.samples[resumeIndex + rules.signalGapSkipCount + rules.enterConfirmCount - 1].t;
      expect(shows(events).single.t, expectedT);
    });

    test('정확히 signal_gap_s만큼 비는 것은 끊김이 아니다 (초과만)', () {
      final b = PathBuilder()
        ..start(-400, 0)
        ..driveTo(-300, 0, kmh(30))
        ..gap(rules.signalGapS)
        ..driveTo(-200, 0, kmh(30));
      expect(runJudge(setup(), b.samples).whereType<SignalGap>(), isEmpty);
    });

    test('지점 안에서 끊겨도 상태를 유지한다: 이탈로 보지 않고 다시 표시하지 않는다', () {
      final b = PathBuilder()
        ..start(-400, 0)
        ..driveToSpot('9', kmh(30))
        ..stay(5)
        ..gap(60)
        ..stay(20);
      final events = runJudge(setup(destination: null), b.samples);
      expect(shownCodes(events), ['9']);
      expect(events.whereType<ZoneStateChanged>().where((e) => e.to == ZoneState.outside), isEmpty);
    });
  });

  group('[합성, Husky 시나리오 대체 아님] 정확도와 권한', () {
    test('정확도가 코스 프리셋 정확도 컷보다 나쁘면 무시한다 (같으면 쓴다)', () {
      List<JudgeEvent> withAccuracy(double acc, {String profile = 'national'}) => runJudge(
            setup(course: courseWithProfile(profile)),
            (PathBuilder(accuracy: acc)
                  ..start(-400, 0)
                  ..driveToSpot('9', kmh(30))
                  ..driveTo(0, -300, kmh(30)))
                .samples,
          );
      final worse = withAccuracy(national.accuracyCutM + 1);
      expect(shows(worse), isEmpty);
      expect(worse.whereType<SampleSkipped>().every((e) => e.reason == SkipReason.poorAccuracy), isTrue);
      expect(shownCodes(withAccuracy(national.accuracyCutM)), ['9']);

      // 도로 유형마다 컷이 다르다.
      final highway = rules.profile('highway');
      if (highway.accuracyCutM > national.accuracyCutM) {
        final between = (highway.accuracyCutM + national.accuracyCutM) / 2;
        expect(shows(withAccuracy(between)), isEmpty);
        expect(shownCodes(withAccuracy(between, profile: 'highway')), ['9']);
      }
    });

    test('정확한 위치 권한이 아니면 판정을 멈추고 알리는 이벤트를 한 번 낸다', () {
      final b = PathBuilder()
        ..start(-400, 0)
        ..driveToSpot('9', kmh(10))
        ..driveTo(0, -300, kmh(10));
      final half = b.samples.length ~/ 2;
      final samples = [
        for (var i = 0; i < b.samples.length; i++)
          i < half ? _imprecise(b.samples[i]) : b.samples[i],
      ];
      final events = runJudge(setup(), samples);
      expect(events.whereType<PreciseLocationRequired>().length, 1);
      expect(events.whereType<PreciseLocationRestored>().length, 1);
      final restoredAt = events.whereType<PreciseLocationRestored>().single.t;
      expect(shows(events).every((s) => s.t >= restoredAt), isTrue);

      final allImprecise = runJudge(setup(), [for (final s in b.samples) _imprecise(s)]);
      expect(allImprecise.whereType<PreciseLocationRequired>().length, 1);
      expect(shows(allImprecise), isEmpty);
    });
  });

  group('[합성, Husky 시나리오 대체 아님] 켠 코스', () {
    test('켠 코스가 없으면 이벤트 0개', () {
      expect(runJudge(setup(courseOff: true), inOrderDrive(kmh(30))), isEmpty);
    });

    test('지점이 없는 코스도 이벤트 0개', () {
      final empty = JudgeCourse(id: 'empty', roadProfile: 'national', spots: const []);
      expect(runJudge(setup(course: empty), inOrderDrive(kmh(30))), isEmpty);
    });

    test('같은 입력이면 같은 결과 (재생 가능)', () {
      final samples = inOrderDrive(kmh(45));
      final a = runJudge(setup(), samples).map((e) => e.toString()).toList();
      final b = runJudge(setup(), samples).map((e) => e.toString()).toList();
      expect(a, b);
    });

    test('이벤트에 좌표가 들어가지 않는다', () {
      final events = runJudge(setup(), inOrderDrive(kmh(30)));
      final text = events.map((e) => e.toString()).join('\n');
      for (final s in exampleCourse.spots) {
        expect(text.contains(s.lat.toStringAsFixed(3)), isFalse);
        expect(text.contains(s.lng.toStringAsFixed(3)), isFalse);
      }
    });
  });
}

LocationSample _imprecise(LocationSample s) => LocationSample(
      t: s.t,
      lat: s.lat,
      lng: s.lng,
      accuracyM: s.accuracyM,
      speedMps: s.speedMps,
      headingDeg: s.headingDeg,
      precise: false,
    );
