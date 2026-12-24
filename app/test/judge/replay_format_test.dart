// CSV 읽기와 재생 표 만들기. [합성] Husky 시나리오가 아니다.
import 'package:flutter_test/flutter_test.dart';
import 'package:proximity_guide/judge/judge.dart';
import 'package:proximity_guide/judge/replay.dart';

import 'synth.dart';

void main() {
  test('CSV: 머리줄, 주석, 빈 값과 음수(모름)를 처리한다', () {
    final s = parseLocationCsv('''
# 주석
t,lat,lng,accuracy,speed,heading
0,36.5153,126.5939,5,8.3,90
1,36.5153,126.5940,6,,
2,36.5153,126.5941,7,-1,-1
''');
    expect(s.length, 3);
    expect(s[0].speedMps, 8.3);
    expect(s[0].headingDeg, 90);
    expect(s[1].speedMps, isNull);
    expect(s[2].headingDeg, isNull);
  });

  test('CSV: 머리줄이 없으면 t, lat, lng, accuracy, speed, heading 순서로 읽는다', () {
    final s = parseLocationCsv('0,36.5,126.5,5,0,0\r\n1,36.5,126.5,5,0,0\r\n');
    expect(s.map((e) => e.t), [0, 1]);
  });

  test('CSV: 필수 열이 없으면 오류', () {
    expect(() => parseLocationCsv('t,lat,lng\n0,1,2\n'), throwsFormatException);
  });

  test('재생 표에는 지점 번호가 나오고 좌표는 나오지 않는다', () {
    final b = PathBuilder()
      ..start(-400, 0)
      ..driveToSpot('9', kmh(30))
      ..driveToSpot('8', kmh(30));
    final events = runJudge(
      JudgeSetup(rules: rules, course: exampleCourse, destinationSpotId: exampleCourse.firstSpotId),
      b.samples,
    );
    final table = formatEventTable(events, course: exampleCourse, includeDiagnostics: true);
    expect(table, contains('| 표시 | 9 |'));
    expect(table, contains('목적지 변경'));
    expect(table, isNot(contains('36.5')));
    expect(table, isNot(contains('126.')));
    expect(formatSummary(events, course: exampleCourse), contains('표시 3회'));
  });
}
