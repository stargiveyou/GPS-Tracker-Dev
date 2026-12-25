// 기대 블록 대조가 틀린 결과를 실제로 잡는지 (M3 B5).
import 'package:flutter_test/flutter_test.dart';
import 'package:proximity_guide/judge/models.dart';

import '../judge/synth.dart' show exampleCourse, id;
import 'expected.dart';

SpotShown shown(double t, String code, {ShowKind kind = ShowKind.headsUp, double d = 110}) =>
    SpotShown(t: t, spotIds: [id(code)], kind: kind, speedMps: 8, distanceM: d);
DestinationChanged moved(String a, String? b) => DestinationChanged(t: 1, fromSpotId: id(a), toSpotId: b == null ? null : id(b));

void main() {
  const md = '코스: 예제 코스 (national)\n\n```기대\n표시 | 34~37 | 9 | 헤드업 | 100~120m\n목적지 | 9 → 8\n```\n';
  List<String> diff(List<JudgeEvent> e, [String text = md]) => compareExpected(parseExpected(text), e, exampleCourse);

  test('맞으면 다른 점이 없다', () => expect(diff([shown(35, '9'), moved('9', '8')]), isEmpty));

  test('시각, 지점, 종류, 거리, 개수, 목적지가 다르면 각각 잡는다', () {
    final dest = moved('9', '8');
    for (final wrong in <List<JudgeEvent>>[
      [shown(38, '9'), dest],
      [shown(33, '9'), dest],
      [shown(35, '8'), dest],
      [shown(35, '9', kind: ShowKind.toastAndPage), dest],
      [shown(35, '9', d: 90), dest],
      [dest],
      [shown(35, '9'), shown(60, '9'), dest],
      [shown(35, '9')],
      [shown(35, '9'), moved('9', '7')],
      [shown(35, '9'), moved('9', null)],
    ]) {
      expect(diff(wrong), hasLength(1), reason: '$wrong');
    }
  });

  test('없음은 이벤트가 하나도 없어야 통과', () {
    const none = '```기대\n없음\n```';
    expect(diff([], none), isEmpty);
    expect(diff([shown(1, '9')], none), isNotEmpty);
  });

  test('블록이 없거나 비었거나 모르는 줄이면 던진다', () {
    for (final bad in ['코스: x', '```기대\n```', '```기대\n표시 | 34 | 9 | 헤드업\n```', '```기대\n없음\n목적지 | 9 → 8\n```']) {
      expect(() => parseExpected(bad), throwsFormatException, reason: bad);
    }
  });
}
