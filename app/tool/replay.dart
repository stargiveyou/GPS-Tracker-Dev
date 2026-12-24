// 위치 로그(CSV)를 판정 모듈에 넣어 이벤트 표를 출력한다. 기대 결과(*.expected.md)와는 사람이 대조한다.
//
// 사용법 (app/ 에서):
//   dart run tool/replay.dart <로그.csv> --course <bundle.json> --course-id <코스 id> [옵션]
//
// 옵션:
//   --profile <city|national|highway>  코스의 road_profile 대신 쓸 도로 유형 (expected.md의 '코스: ... (national)')
//   --destination <지점 번호|id>        처음 길 안내 목적지. 기본은 순서상 첫 지점 (코스_켜기와 같음)
//   --course-off                        코스를 켜지 않은 상태로 재생 (이벤트 0개가 나와야 한다)
//   --all                               상태 전이·위치 제외·신호 끊김 같은 진단 이벤트도 표에 넣기
//   --rules <rules.json>                판정 상수 파일. 기본 assets/rules.json
//
// 예: dart run tool/replay.dart ../docs/scenarios/02-out-of-order.csv \
//       --course test/fixtures/hongseong_bundle.json --course-id course-hongseong
import 'dart:convert';
import 'dart:io';

import 'package:proximity_guide/data/bundle.dart';
import 'package:proximity_guide/judge/from_bundle.dart';
import 'package:proximity_guide/judge/judge.dart';
import 'package:proximity_guide/judge/models.dart';
import 'package:proximity_guide/judge/replay.dart';
import 'package:proximity_guide/judge/rules.dart';

Never _usage([String? error]) {
  if (error != null) stderr.writeln('오류: $error\n');
  stderr.writeln('사용법: dart run tool/replay.dart <로그.csv> --course <bundle.json> --course-id <id> '
      '[--profile <도로 유형>] [--destination <지점>] [--course-off] [--all] [--rules <rules.json>]');
  exit(64);
}

void main(List<String> args) {
  String? csvPath, coursePath, courseId, profile, destination;
  var rulesPath = 'assets/rules.json';
  var all = false, courseOff = false;
  for (var i = 0; i < args.length; i++) {
    String next() => i + 1 < args.length ? args[++i] : _usage('${args[i]} 값이 없습니다');
    switch (args[i]) {
      case '--course':
        coursePath = next();
      case '--course-id':
        courseId = next();
      case '--profile':
        profile = next();
      case '--destination':
        destination = next();
      case '--rules':
        rulesPath = next();
      case '--all':
        all = true;
      case '--course-off':
        courseOff = true;
      case '-h' || '--help':
        _usage();
      default:
        if (args[i].startsWith('--')) _usage('모르는 옵션 ${args[i]}');
        csvPath = args[i];
    }
  }
  if (csvPath == null) _usage('CSV 경로가 없습니다');
  if (coursePath == null || courseId == null) _usage('--course 와 --course-id 가 필요합니다');

  final rules = Rules.parse(File(rulesPath).readAsStringSync());
  final bundle = Bundle.fromJson(jsonDecode(File(coursePath).readAsStringSync()) as Map<String, dynamic>);
  final group = bundle.group(courseId);
  if (group == null) {
    _usage('bundle에 코스 "$courseId"가 없습니다. 있는 코스: ${bundle.groups.map((g) => g.id).join(', ')}');
  }
  var course = judgeCourseFromGroup(group);
  if (profile != null) {
    if (!rules.roadProfiles.containsKey(profile)) _usage('모르는 도로 유형 $profile');
    course = JudgeCourse(id: course.id, roadProfile: profile, spots: course.spots);
  }
  String? dest = course.firstSpotId;
  if (destination != null) {
    final match = course.spots.where((s) => s.code == destination || s.id == destination);
    if (match.isEmpty) _usage('코스에 지점 "$destination"이 없습니다');
    dest = match.first.id;
  }

  final samples = parseLocationCsv(File(csvPath).readAsStringSync());
  final events = runJudge(
    JudgeSetup(rules: rules, course: courseOff ? null : course, destinationSpotId: dest),
    samples,
  );

  final p = rules.profile(course.roadProfile);
  stdout.writeln('# 재생: $csvPath');
  stdout.writeln();
  stdout.writeln('- 코스: ${group.title} ($courseId)${courseOff ? ' — 켜지 않음' : ''}');
  stdout.writeln('- 도로 유형: ${p.key} (${p.label}), 진입 ${p.enterRadiusM.toStringAsFixed(0)}m, '
      '속도 계수 ${p.speedFactorS.toStringAsFixed(0)}초, 정확도 컷 ${p.accuracyCutM.toStringAsFixed(0)}m');
  stdout.writeln('- 처음 목적지: ${course.spots.where((s) => s.id == dest).map((s) => s.code).firstOrNull ?? '(없음)'}');
  stdout.writeln('- 위치 ${samples.length}개'
      '${samples.isEmpty ? '' : ', t ${samples.first.t.toStringAsFixed(0)}~${samples.last.t.toStringAsFixed(0)}초'}');
  stdout.writeln();
  stdout.write(formatEventTable(events, course: course, includeDiagnostics: all));
  stdout.writeln();
  stdout.writeln(formatSummary(events, course: course));
}
