// 깨우기 기록 → CSV (M6 D4, 디버그 빌드 전용, 좌표 없음). 순수 함수만 둔다.
//
// 형식 (README '깨우기 기록 CSV 내보내기'와 같게):
//   - 머리 줄: [wakeLogCsvHeader]. 한 기록에 지점 이벤트가 여럿이면 지점 이벤트마다 한 줄 (앞 열은 되풀이),
//     없으면 지점 열을 비운 한 줄. 오래된 기록부터.
//   - time: 기기 현지 시각 ISO 8601 (초까지, UTC 차이 포함. 예: 2026-12-24T10:05:30+09:00).
//   - 숫자: accuracy_m·speed_kmh는 소수 1자리, 거리는 정수 m. 모르면 빈 칸.
//   - 이스케이프 (RFC 4180): 쉼표·큰따옴표·줄바꿈이 든 값은 큰따옴표로 감싸고 안의 큰따옴표는 두 번 쓴다.
//   - 줄 끝 CRLF. 파일 앞에 UTF-8 BOM (한국어 Excel이 UTF-8로 읽게). [wakeLogCsvBytes]가 붙인다.
// 좌표 열은 없다. 기록 항목 타입에 좌표 필드가 없다.
import 'dart:convert';

import 'wake_log.dart';

const wakeLogCsvHeader = [
  'time',
  'cause',
  'accuracy_m',
  'speed_kmh',
  'zone_distance_m',
  'precise',
  'events',
  'spot_event',
  'spot_codes',
  'spot_distance_m',
  'note',
];

/// UTF-8 BOM.
const utf8Bom = [0xEF, 0xBB, 0xBF];

/// CSV 칸 하나를 이스케이프한다 (RFC 4180).
String csvCell(String v) {
  if (v.contains(RegExp(r'[",\r\n]'))) return '"${v.replaceAll('"', '""')}"';
  return v;
}

String _two(int n) => n.toString().padLeft(2, '0');

/// 기기 현지 시각을 ISO 8601로 (초까지, UTC 차이 포함).
String isoLocal(DateTime t) {
  final l = t.toLocal();
  final off = l.timeZoneOffset;
  final sign = off.isNegative ? '-' : '+';
  final m = off.inMinutes.abs();
  return '${l.year.toString().padLeft(4, '0')}-${_two(l.month)}-${_two(l.day)}'
      'T${_two(l.hour)}:${_two(l.minute)}:${_two(l.second)}$sign${_two(m ~/ 60)}:${_two(m % 60)}';
}

String _num1(double? v) => v == null || !v.isFinite ? '' : ((v * 10).round() / 10).toStringAsFixed(1);
String _int(double? v) => v == null || !v.isFinite ? '' : v.round().toString();

/// CSV 글 (BOM 없음). 기록이 없으면 머리 줄만.
String wakeLogToCsv(List<WakeLogEntry> entries) {
  final rows = <List<String>>[wakeLogCsvHeader];
  for (final e in entries) {
    final base = [
      isoLocal(e.at),
      e.cause.wire,
      _num1(e.accuracyM),
      _num1(e.speedMps == null ? null : e.speedMps! * 3.6),
      _int(e.zoneDistanceM),
      e.precise == null ? '' : '${e.precise}',
      e.events.join('; '),
    ];
    final note = e.note ?? '';
    if (e.spots.isEmpty) {
      rows.add([...base, '', '', '', note]);
    } else {
      for (final s in e.spots) {
        rows.add([...base, s.event, s.codes.join('/'), _int(s.distanceM), note]);
      }
    }
  }
  return rows.map((r) => r.map(csvCell).join(',')).join('\r\n') + '\r\n';
}

/// 파일에 쓸 바이트 (UTF-8 BOM + CSV).
List<int> wakeLogCsvBytes(List<WakeLogEntry> entries) => [...utf8Bom, ...utf8.encode(wakeLogToCsv(entries))];
