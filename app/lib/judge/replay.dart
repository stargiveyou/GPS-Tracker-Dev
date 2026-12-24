// 로그 재생: docs/scenarios/*.csv 읽기와 재생 결과 표 만들기. 순수 Dart (파일 읽기는 호출하는 쪽에서).
//
// CSV 형식 (docs/scenarios/README.md): t(초), lat, lng, accuracy(m), speed(m/s), heading(도)
// - 첫 줄이 열 이름이면 이름으로 열을 찾는다. 없으면 위 순서로 읽는다.
// - 빈 줄과 '#'으로 시작하는 줄은 건너뛴다.
// - speed, heading이 비었거나 음수면 모르는 값(null)으로 본다 (iOS·Android는 모를 때 -1을 준다).
import 'models.dart';

const csvColumns = ['t', 'lat', 'lng', 'accuracy', 'speed', 'heading'];

List<LocationSample> parseLocationCsv(String text) {
  final out = <LocationSample>[];
  var index = {for (var i = 0; i < csvColumns.length; i++) csvColumns[i]: i};
  var lineNo = 0;
  var first = true;
  for (final raw in text.split(RegExp(r'\r?\n'))) {
    lineNo++;
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final cells = line.split(',').map((c) => c.trim()).toList();
    if (first) {
      first = false;
      if (double.tryParse(cells.first) == null) {
        final names = cells.map((c) => c.toLowerCase()).toList();
        index = {};
        for (final col in csvColumns) {
          final i = names.indexOf(col);
          if (i >= 0) index[col] = i;
        }
        for (final req in ['t', 'lat', 'lng', 'accuracy']) {
          if (!index.containsKey(req)) {
            throw FormatException('CSV 머리줄에 "$req" 열이 없습니다: $line');
          }
        }
        continue;
      }
    }
    double? cell(String col) {
      final i = index[col];
      if (i == null || i >= cells.length || cells[i].isEmpty) return null;
      final v = double.tryParse(cells[i]);
      if (v == null) throw FormatException('CSV $lineNo번째 줄 "$col" 값을 읽을 수 없습니다: ${cells[i]}');
      return v;
    }

    double req(String col) =>
        cell(col) ?? (throw FormatException('CSV $lineNo번째 줄에 "$col" 값이 없습니다'));
    final speed = cell('speed');
    final heading = cell('heading');
    out.add(LocationSample(
      t: req('t'),
      lat: req('lat'),
      lng: req('lng'),
      accuracyM: req('accuracy'),
      speedMps: (speed == null || speed < 0) ? null : speed,
      headingDeg: (heading == null || heading < 0) ? null : heading,
    ));
  }
  return out;
}

String _fmt(double v, [int digits = 0]) => v.toStringAsFixed(digits);

/// 재생 결과를 사람이 읽는 마크다운 표로 만든다. 좌표는 넣지 않는다.
/// [includeDiagnostics]가 true면 상태 전이·제외·신호 끊김 같은 진단 이벤트도 넣는다.
String formatEventTable(
  List<JudgeEvent> events, {
  JudgeCourse? course,
  bool includeDiagnostics = false,
}) {
  final codes = {for (final s in course?.spots ?? const <JudgeSpot>[]) s.id: s.code};
  String code(String? id) => id == null ? '(없음)' : (codes[id] ?? id);
  String codes0(List<String> ids) => ids.map(code).join('·');

  final rows = <List<String>>[];
  for (final e in events) {
    if (e.isDiagnostic && !includeDiagnostics) continue;
    final t = _fmt(e.t, e.t == e.t.roundToDouble() ? 0 : 1);
    switch (e) {
      case SpotShown():
        rows.add([
          t,
          '표시',
          codes0(e.spotIds),
          e.kind == ShowKind.headsUp ? '헤드업+음성 (페이지 자동 열림 없음)' : '토스트+설명 페이지',
          _fmt(e.speedMps * 3.6),
          _fmt(e.distanceM),
          e.clusterKey == null ? '' : '묶음 ${e.clusterKey}',
        ]);
      case DestinationChanged():
        rows.add([t, '목적지 변경', '${code(e.fromSpotId)} → ${code(e.toSpotId)}', '', '', '', '']);
      case PreciseLocationRequired():
        rows.add([t, '정확한 위치 필요', '', '판정 중지', '', '', '']);
      case PreciseLocationRestored():
        rows.add([t, '정확한 위치 복귀', '', '판정 재개', '', '', '']);
      case SignalGap():
        rows.add([t, '신호 끊김', '', '', '', '', '${_fmt(e.gapS, 1)}초']);
      case SampleSkipped():
        rows.add([t, '위치 제외', '', '', '', '', e.reason == SkipReason.afterSignalGap ? '끊김 뒤 제외' : '정확도 컷']);
      case ZoneStateChanged():
        rows.add([t, '상태', codes0(e.spotIds), '${e.from.name} → ${e.to.name}', '', _fmt(e.distanceM), '']);
      case ShowSuppressed():
        rows.add([t, '표시 보류', codes0(e.spotIds), '재알림 대기', '', '', '${_fmt(e.waitLeftS)}초 남음']);
    }
  }
  const header = ['t(초)', '이벤트', '지점', '종류', '속도(km/h)', '거리(m)', '비고'];
  final b = StringBuffer()
    ..writeln('| ${header.join(' | ')} |')
    ..writeln('| ${header.map((_) => '---').join(' | ')} |');
  for (final r in rows) {
    b.writeln('| ${r.join(' | ')} |');
  }
  if (rows.isEmpty) b.writeln('| (이벤트 없음) |  |  |  |  |  |  |');
  return b.toString();
}

/// 표 아래에 붙이는 요약 (표시 횟수, 지점별 횟수, 종류별 횟수).
String formatSummary(List<JudgeEvent> events, {JudgeCourse? course}) {
  final codes = {for (final s in course?.spots ?? const <JudgeSpot>[]) s.id: s.code};
  final shows = events.whereType<SpotShown>().toList();
  final perSpot = <String, int>{};
  for (final s in shows) {
    final key = s.spotIds.map((id) => codes[id] ?? id).join('·');
    perSpot[key] = (perSpot[key] ?? 0) + 1;
  }
  final headsUp = shows.where((s) => s.kind == ShowKind.headsUp).length;
  String c(String? id) => id == null ? '(없음)' : (codes[id] ?? id);
  final dest = events.whereType<DestinationChanged>().map((e) => '${c(e.fromSpotId)}→${c(e.toSpotId)}');
  return [
    '표시 ${shows.length}회 (헤드업 $headsUp, 토스트+페이지 ${shows.length - headsUp})',
    '지점별: ${perSpot.isEmpty ? '-' : perSpot.entries.map((e) => '${e.key} ${e.value}회').join(', ')}',
    '목적지 변경: ${dest.isEmpty ? '-' : dest.join(', ')}',
  ].join('\n');
}
