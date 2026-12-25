// 기대 블록 대조가 틀린 결과를 실제로 잡는지 (M3 B5).
import 'package:flutter_test/flutter_test.dart';
import 'package:proximity_guide/judge/models.dart';

import '../judge/synth.dart' show exampleCourse, id;
import 'expected.dart';

SpotShown shown(double t, String code, {ShowKind kind = ShowKind.headsUp, double d = 110}) =>
    SpotShown(t: t, spotIds: [id(code)], kind: kind, speedMps: 8, distanceM: d);
DestinationChanged moved(String a, String? b, {double t = 35}) => DestinationChanged(t: t, fromSpotId: id(a), toSpotId: b == null ? null : id(b));

void main() {
  const md = '코스: 예제 코스 (national)\n\n```기대\n표시 | 34~37 | 9 | 헤드업 | 100~120m\n목적지 | 9 → 8\n```\n';
  List<String> diff(List<JudgeEvent> e, [String text = md]) => compareExpected(parseExpected(text), e, exampleCourse);

  test('맞으면 다른 점이 없다', () => expect(diff([shown(35, '9'), moved('9', '8')]), isEmpty));

  test('시각, 지점, 종류, 거리, 개수, 목적지가 다르면 각각 잡는다', () {
    final dest = moved('9', '8');
    for (final (wrong, count) in <(List<JudgeEvent>, int)>[
      ([shown(38, '9'), moved('9', '8', t: 38)], 1),
      ([shown(33, '9'), moved('9', '8', t: 33)], 1),
      ([shown(35, '8'), dest], 2), // 지점이 다르고, 9를 표시하지 않은 때 목적지가 바뀜
      ([shown(35, '9', kind: ShowKind.toastAndPage), dest], 1),
      ([shown(35, '9', d: 90), dest], 1),
      ([dest], 2),
      ([shown(35, '9'), shown(60, '9'), dest], 1),
      ([shown(35, '9')], 1),
      ([shown(35, '9'), moved('9', '7')], 1),
      ([shown(35, '9'), moved('9', null)], 1),
    ]) {
      expect(diff(wrong), hasLength(count), reason: '$wrong');
    }
  });

  test('목적지 지점을 표시하지 않은 때 목적지가 바뀌면 잡는다', () {
    const two = '```기대\n표시 | 34~37 | 9 | 헤드업\n표시 | 60~63 | 6-1 | 헤드업\n표시 | 90~93 | 8 | 헤드업\n목적지 | 9 → 8\n목적지 | 8 → 7\n```';
    final shows = [shown(35, '9'), shown(61, '6-1'), shown(91, '8')];
    expect(diff([...shows, moved('9', '8'), moved('8', '7', t: 91)], two), isEmpty);
    expect(diff([...shows, moved('9', '8'), moved('8', '7', t: 61)], two), hasLength(1)); // 6-1을 표시할 때
    expect(diff([...shows, moved('9', '8'), moved('8', '7', t: 70)], two), hasLength(1)); // 아무 표시도 없을 때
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
