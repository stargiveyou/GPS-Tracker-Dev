// 로그 재생 테스트: docs/scenarios/*.csv (Husky 작성)를 판정 모듈에 넣어 돌린다.
//
// - docs/scenarios 폴더 자체가 없으면 실패한다 (경로가 틀렸거나 저장소가 덜 받아진 것이라 조용히 넘기면 안 된다).
// - 확정된 시나리오 7개(2026-12-25) 가운데 하나라도 없으면 실패한다.
// - <이름>.expected.md의 ```기대 블록과 자동으로 대조한다 (M3 B5, expected.dart). 블록이 없으면 실패한다.
//   사람이 쓴 문장은 대조하지 않는다. 재생 결과 표는 build/replay/<이름>.md로 남긴다.
// - docs/scenarios/draft/*.csv는 Husky가 확인하기 전 초안이다. 같은 방법으로 돌리되 이름에 '초안'을 붙인다.
// - 코스는 예제 코스(test/fixtures/hongseong_bundle.json)를 쓴다. 시나리오가 다른 코스를 쓰게 되면
//   expected.md에 코스 bundle 파일을 적는 방법을 리더와 정한다.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:proximity_guide/judge/judge.dart';
import 'package:proximity_guide/judge/models.dart';
import 'package:proximity_guide/judge/replay.dart';

import '../judge/synth.dart' show rules, exampleCourse;
import 'expected.dart';

/// 기본은 ../docs/scenarios. 재생 틀 자체를 시험할 때만 SCENARIOS_DIR 환경 변수로 다른 폴더를 준다.
final scenariosDir = Platform.environment['SCENARIOS_DIR'] ?? '../docs/scenarios';

class ExpectedHeader {
  ExpectedHeader({required this.courseLine, required this.profile, required this.courseOff});
  final String courseLine;
  final String? profile;
  final bool courseOff;
}

ExpectedHeader readHeader(String name, String md) {
  String? courseLine;
  for (final l in md.split(RegExp(r'\r?\n'))) {
    final t = l.trim();
    if (t.startsWith('코스:') || t.startsWith('코스 :')) {
      courseLine = t.substring(t.indexOf(':') + 1).trim();
      break;
    }
  }
  if (courseLine == null) throw FormatException("$name: '코스:' 줄이 없다");
  final off = courseLine.contains('켜지 않');
  final profile = RegExp(r'\((city|national|highway)\)').firstMatch(courseLine)?.group(1);
  if (off == (profile != null)) {
    throw FormatException('$name: 코스 줄은 도로 유형 (city|national|highway)이나 "켜지 않음" 가운데 하나를 적는다: $courseLine');
  }
  if (off != name.contains('course-off')) throw FormatException('$name: 파일 이름과 코스 줄이 맞지 않는다: $courseLine');
  return ExpectedHeader(courseLine: courseLine, profile: profile, courseOff: off);
}

void main() {
  final dir = Directory(scenariosDir);
  if (!dir.existsSync()) {
    test('docs/scenarios 로그 재생', () {
      fail('시나리오 폴더가 없습니다: ${dir.absolute.path}\n'
          'app/ 에서 flutter test를 실행했는지, docs/scenarios/ 가 저장소에 있는지 확인하세요.');
    });
    return;
  }
  if (Platform.environment['SCENARIOS_DIR'] == null) {
    test('확정된 시나리오 7개가 모두 있다', () {
      const confirmed = ['01-in-order', '02-out-of-order', '03-cluster', '04-boundary-wait', '05-driving-60', '06-signal-gap', '07-course-off'];
      expect([for (final n in confirmed) if (!File('${dir.path}/$n.csv').existsSync()) n], isEmpty);
    });
  }
  runScenarios(dir, label: '시나리오');
  final draft = Directory('$scenariosDir/draft');
  if (draft.existsSync()) runScenarios(draft, label: '초안 시나리오 (Husky 확인 전)', skipWhenEmpty: false);
}

void runScenarios(Directory dir, {required String label, bool skipWhenEmpty = true}) {
  final csvs = dir.listSync().whereType<File>().where((f) => f.path.endsWith('.csv')).toList()
    ..sort((a, b) => a.path.compareTo(b.path));

  if (csvs.isEmpty) {
    if (!skipWhenEmpty) return;
    test('docs/scenarios 로그 재생', () {}, skip: 'Husky 시나리오 없음');
    return;
  }

  for (final csv in csvs) {
    final name = csv.uri.pathSegments.last.replaceAll(RegExp(r'\.csv$'), '');
    test('$label $name', () {
      final expectedFile = File('${dir.path}/$name.expected.md');
      expect(expectedFile.existsSync(), isTrue,
          reason: '$name.expected.md가 없습니다. 시나리오는 csv와 expected.md 두 파일이다 (docs/scenarios/README.md).');
      final header = readHeader(name, expectedFile.readAsStringSync());

      final course = header.profile == null
          ? exampleCourse
          : JudgeCourse(id: exampleCourse.id, roadProfile: header.profile!, spots: exampleCourse.spots);
      final samples = parseLocationCsv(csv.readAsStringSync());
      expect(samples, isNotEmpty, reason: '$name.csv에 위치가 없습니다');

      final events = runJudge(
        JudgeSetup(
          rules: rules,
          course: header.courseOff ? null : course,
          destinationSpotId: header.courseOff ? null : course.firstSpotId,
        ),
        samples,
      );

      final report = StringBuffer()
        ..writeln('# 재생 결과: $name')
        ..writeln()
        ..writeln('- expected.md 코스 줄: ${header.courseLine}')
        ..writeln('- 재생한 코스: ${header.courseOff ? '켜지 않음' : '예제 코스 (${course.roadProfile})'}')
        ..writeln('- 위치 ${samples.length}개')
        ..writeln()
        ..write(formatEventTable(events, course: course))
        ..writeln()
        ..writeln(formatSummary(events, course: course))
        ..writeln()
        ..writeln('## 진단 이벤트 포함')
        ..writeln()
        ..write(formatEventTable(events, course: course, includeDiagnostics: true));
      final out = File('build/replay/$name.md')..parent.createSync(recursive: true);
      out.writeAsStringSync(report.toString());

      final diffs = compareExpected(parseExpected(expectedFile.readAsStringSync()), events, course);
      expect(diffs, isEmpty, reason: '$name: 기대와 다름. 재생 결과는 ${out.path}\n${diffs.join('\n')}');
      if (header.courseOff) {
        expect(events, isEmpty, reason: '코스를 켜지 않은 시나리오는 이벤트가 0개여야 한다');
      }
    });
  }
}
