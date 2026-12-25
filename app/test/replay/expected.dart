// 시나리오 expected.md의 ```기대 블록 읽기와 대조 (M3 B5). 형식: docs/scenarios/README.md.
import 'package:proximity_guide/judge/models.dart';

class ExpectedShow {
  const ExpectedShow(this.t0, this.t1, this.codes, this.kind, [this.d0, this.d1]);
  final double t0, t1;
  final String codes;
  final ShowKind kind;
  final double? d0, d1;
}

class ExpectedBlock {
  const ExpectedBlock(this.shows, this.destinations);
  final List<ExpectedShow> shows;

  /// '9 → 8' 꼴.
  final List<String> destinations;
}

/// ```기대 블록을 읽는다. 블록이 없거나 비었거나 모르는 줄이 있으면 [FormatException] (조용히 넘기지 않는다).
ExpectedBlock parseExpected(String md) {
  final block = RegExp(r'^```기대[ \t]*\r?\n([\s\S]*?)^```', multiLine: true).allMatches(md).toList();
  if (block.length != 1) throw FormatException('```기대 블록이 하나 있어야 한다 (지금 ${block.length}개)');
  final lines = [for (final l in block.single[1]!.split('\n')) if (l.trim().isNotEmpty) l.trim()];
  if (lines.isEmpty) throw const FormatException('기대 블록이 비었다. 아무 일도 없어야 하면 "없음"');
  if (lines.length == 1 && lines.single == '없음') return const ExpectedBlock([], []);
  final show = RegExp(r'^표시 \| ([\d.]+)~([\d.]+) \| (\S+) \| (헤드업|토스트)(?: \| ([\d.]+)~([\d.]+)m)?$');
  final dest = RegExp(r'^목적지 \| (\S+) → (\S+)$');
  final shows = <ExpectedShow>[];
  final dests = <String>[];
  for (final l in lines) {
    if (show.firstMatch(l) case final m?) {
      shows.add(ExpectedShow(double.parse(m[1]!), double.parse(m[2]!), m[3]!,
          m[4] == '헤드업' ? ShowKind.headsUp : ShowKind.toastAndPage,
          m[5] == null ? null : double.parse(m[5]!), m[6] == null ? null : double.parse(m[6]!)));
    } else if (dest.firstMatch(l) case final m?) {
      dests.add('${m[1]} → ${m[2]}');
    } else {
      throw FormatException('기대 블록에서 읽을 수 없는 줄: $l');
    }
  }
  return ExpectedBlock(shows, dests);
}

/// 다른 점을 사람이 읽는 문장으로. 비었으면 통과. 적지 않은 표시·목적지 변경도 다른 점이다.
List<String> compareExpected(ExpectedBlock want, List<JudgeEvent> events, JudgeCourse course) {
  final codes = {for (final s in course.spots) s.id: s.code};
  String code(String? id) => id == null ? '없음' : (codes[id] ?? id);
  final diffs = <String>[];
  final shows = events.whereType<SpotShown>().toList();
  for (var i = 0; i < shows.length || i < want.shows.length; i++) {
    final got = i < shows.length ? shows[i] : null;
    final w = i < want.shows.length ? want.shows[i] : null;
    final g = got == null ? null : 't ${got.t} ${got.spotIds.map(code).join('·')} ${got.kind.name} ${got.distanceM.round()}m';
    if (w == null) {
      diffs.add('기대에 없는 표시: $g');
      continue;
    }
    final ws = 't ${w.t0}~${w.t1} ${w.codes} ${w.kind.name}${w.d0 == null ? '' : ' ${w.d0}~${w.d1}m'}';
    if (got == null) {
      diffs.add('표시가 없음: $ws');
      continue;
    }
    final ok = got.t >= w.t0 && got.t <= w.t1 && got.spotIds.map(code).join('·') == w.codes && got.kind == w.kind &&
        (w.d0 == null || (got.distanceM >= w.d0! && got.distanceM <= w.d1!));
    if (!ok) diffs.add('${i + 1}번째 표시가 다름: 기대 $ws, 실제 $g');
  }
  final dests = [for (final e in events.whereType<DestinationChanged>()) '${code(e.fromSpotId)} → ${code(e.toSpotId)}'];
  if (dests.join(', ') != want.destinations.join(', ')) {
    diffs.add('목적지 변경이 다름: 기대 [${want.destinations.join(', ')}], 실제 [${dests.join(', ')}]');
  }
  // 목적지는 그 목적지 지점을 표시하는 순간에만 바뀐다 (contracts/rules.md).
  for (final e in events.whereType<DestinationChanged>()) {
    if (!shows.any((s) => s.t == e.t && s.spotIds.contains(e.fromSpotId))) {
      diffs.add('목적지 ${code(e.fromSpotId)}을(를) 표시하지 않은 때(t ${e.t}) 목적지가 ${code(e.toSpotId)}(으)로 바뀜');
    }
  }
  return diffs;
}
