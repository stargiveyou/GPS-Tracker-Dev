// 크래시 리포트의 좌표 거르기 (M6 D3, CLAUDE.md '크래시 리포트에 좌표를 넣지 않는다'). 순수 함수만 둔다.
//
// Sentry beforeSend(이벤트)와 beforeBreadcrumb이 이 함수를 지난다. 이벤트는 toJson으로 JSON 전체를 만들어 거른 뒤
// fromJson으로 되돌린다: 필드를 하나씩 고르면 빠뜨리는 칸이 생긴다 (message, exception value, mechanism data,
// stack frame vars, breadcrumbs, extra, tags, contexts가 모두 지나간다). 거르다 실패하면 null(보내지 않음).
//
// 문자열 규칙 (차례대로):
//   1. 지도·내비 URL(kakaomap://, kakaonavi…://, geo:, map.kakao.com 등): 쿼리(카카오내비는 인코딩한 JSON 목적지)와
//      map.kakao.com의 경로를 통째로 지운다. 그다음 퍼센트 인코딩(%XX, UTF-8)을 [CrashPolicy.maxPercentDecodePasses]번까지
//      풀고(이중 인코딩 포함, 잘못된 바이트는 대체 문자, 상한보다 깊으면 남은 %XX를 <enc>로) URL 규칙을 한 번 더 적용한다 (검수 권고 1: %22126.121212,
//      %2036.131311처럼 숫자 바로 앞의 %XX 때문에 좌표를 못 보던 문제). 풀기는 실패하지 않는다.
//   2. 숫자 쌍: 소수점 아래 [CrashPolicy.coordPairMinFractionDigits]자리 이상인 두 수가 , / ; 공백으로 이어지고 둘 다
//      절댓값 [CrashPolicy.coordMaxAbs] 이하 → <coords> (검수 권고 4: 36.52,126.60).
//   3. 키와 값: lat|lng|lon|long|latitude|longitude 뒤 : 또는 = 와 숫자 → 값만 <redacted>. x|y는 소수일 때만
//      (카카오 Location x=경도, y=위도).
//   4. 남은 소수: 소수점 아래 기준 자릿수 이상이고 절댓값 상한 이하 → <num>. 키 없이 홀로 있는 좌표(Invalid double:
//      36.601234). 정확도·속도 같은 값도 지워지지만 크래시 분석에는 지장이 없다. 정수와 1.0.0 같은 버전은 그대로.
// JSON 규칙:
//   - 키가 좌표 이름(lat, lng, latitude, longitude, coords, location, position, ep, sp 등)이면 값을 <redacted>.
//     키가 x·y이면 값이 소수일 때만.
//   - 두 칸짜리 숫자 목록이 둘 다 소수이고 범위 안이면 <coords> (묶음 경로선 [[lat, lng], …]).
//   - vars 키(stack frame 지역 변수)는 지운다. Dart는 만들지 않지만 미리 막는다.
//   - ISO 8601 시각 문자열(이벤트·breadcrumb timestamp)은 건드리지 않는다 (규칙 4가 초 소수부를 지우면 이벤트가 깨진다).
//   - 좌표 이름이 아닌 키의 소수(정수가 아닌 double)도 절댓값 상한 이하면 <num> (검수 권고 2). 정수(줄 번호, 기기
//     메모리, 프로세서 수 등)는 그대로. 예외: SDK가 double로 읽는 구조 필드([_sdkDoubleFields]: contexts.device의
//     battery_level·screen_density·processor_frequency, contexts.app의 text_scale)는 문자열로 바꾸면 fromJson이 깨져
//     이벤트를 버리게 되므로 그대로 둔다 (좌표가 아니다. 순수 Dart SDK는 채우지 않는다).
import 'dart:convert';

import 'package:sentry/sentry.dart';

import '../config/crash_policy.dart';

const redacted = '<redacted>';
const redactedCoords = '<coords>';
const redactedNumber = '<num>';
const redactedEncoding = '<enc>';

final _frac = CrashPolicy.coordMinFractionDigits;
final _decimal = '-?\\d{1,3}\\.\\d{$_frac,}';
final _pairDecimal = '-?\\d{1,3}\\.\\d{${CrashPolicy.coordPairMinFractionDigits},}';
final _pct = RegExp(r'(?:%[0-9A-Fa-f]{2})+');

/// 상한까지 풀고도 남은 인코딩 (%2522처럼 겹친 것까지 통째로). 바로 뒤 숫자가 좌표로 보이게 [redactedEncoding]으로 바꾼다.
final _pctLeft = RegExp(r'%(?:25)*[0-9A-Fa-f]{2}');

final _mapUrl = RegExp(
  r'''(?:\b(?:kakaomap|kakaonavi[\w-]*|comgooglemaps|nmap|tmap)://[^\s"'<>]*)|(?:\bgeo:[^\s"'<>]*)|(?:\bhttps?://(?:m\.)?map\.kakao\.com[^\s"'<>]*)''',
  caseSensitive: false,
);
// 숫자나 '숫자.' 바로 뒤(버전 1.0.0의 가운데)만 빼고 본다. 점만 앞에 있으면(...36.601234) 좌표로 본다.
final _pair = RegExp('(?<!\\d)(?<!\\d\\.)($_pairDecimal)(?:\\s*[,/;]\\s*|\\s+)($_pairDecimal)(?![\\d])');
final _keyValue = RegExp(
  r'''\b(lat|lng|lon|long|latitude|longitude)\b(["']?\s*[:=]\s*["']?)(-?\d+(?:\.\d+)?)''',
  caseSensitive: false,
);
final _xyValue = RegExp('\\b([xy])\\b(["\']?\\s*[:=]\\s*["\']?)($_decimal)(?![\\d])', caseSensitive: false);
final _lone = RegExp('(?<!\\d)(?<!\\d\\.)($_decimal)(?![\\d])');
final _isoTime = RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:?\d{2})?$');

/// SDK가 double로 읽는 구조 필드 (부모 키 → 키). 머리 주석 JSON 규칙.
const _sdkDoubleFields = {
  'device': {'battery_level', 'screen_density', 'processor_frequency'},
  'app': {'text_scale'},
};

const _coordKeys = {
  'lat',
  'lng',
  'lon',
  'long',
  'latitude',
  'longitude',
  'coord',
  'coords',
  'coordinate',
  'coordinates',
  'location',
  'position',
  'latlng',
  'ep',
  'sp',
};

bool _inRange(String s) {
  final v = double.tryParse(s);
  return v != null && v.abs() <= CrashPolicy.coordMaxAbs;
}

/// %XX 묶음을 UTF-8로 한 번 푼다. 잘못된 바이트는 대체 문자로 둔다 (던지지 않는다).
String _percentDecodeOnce(String s) => s.replaceAllMapped(_pct, (m) {
      final hex = m[0]!;
      final bytes = [for (var i = 0; i < hex.length; i += 3) int.parse(hex.substring(i + 1, i + 3), radix: 16)];
      return utf8.decode(bytes, allowMalformed: true);
    });

/// 퍼센트 인코딩을 [CrashPolicy.maxPercentDecodePasses]번까지 푼다 (바뀌지 않으면 멈춘다).
String percentDecode(String s) {
  var out = s;
  for (var i = 0; i < CrashPolicy.maxPercentDecodePasses; i++) {
    final next = _percentDecodeOnce(out);
    if (next == out) return out;
    out = next;
  }
  // 한 번 더 풀어도 바뀌지 않으면 다 푼 것이다. 아니면 상한보다 깊게 겹친 인코딩이라 남은 것을 지운다.
  return _percentDecodeOnce(out) == out ? out : out.replaceAll(_pctLeft, redactedEncoding);
}

/// 문자열에서 좌표로 보이는 값을 지운다 (머리 주석 규칙 1~4).
String scrubText(String s) {
  var out = percentDecode(_scrubMapUrls(s));
  out = _scrubMapUrls(out);
  out = out.replaceAllMapped(_pair, (m) => _inRange(m[1]!) && _inRange(m[2]!) ? redactedCoords : m[0]!);
  out = out.replaceAllMapped(_keyValue, (m) => '${m[1]}${m[2]}$redacted');
  out = out.replaceAllMapped(_xyValue, (m) => _inRange(m[3]!) ? '${m[1]}${m[2]}$redacted' : m[0]!);
  out = out.replaceAllMapped(_lone, (m) => _inRange(m[1]!) ? redactedNumber : m[0]!);
  return out;
}

String _scrubMapUrls(String s) => s.replaceAllMapped(_mapUrl, (m) {
    final url = m[0]!;
    if (m.input.startsWith(redacted, m.end)) return url; // 이미 지운 URL (두 번째 적용)
    final lower = url.toLowerCase();
    if (lower.startsWith('geo:')) return 'geo:$redacted';
    if (lower.contains('map.kakao.com')) {
      final host = RegExp(r'^https?://[^/?#]+', caseSensitive: false).firstMatch(url)?[0] ?? 'https://map.kakao.com';
      return '$host/$redacted';
    }
    final q = url.indexOf('?');
    return q < 0 ? url : '${url.substring(0, q)}?$redacted';
  });

bool _isFractional(Object? v) {
  if (v is double) return v.isFinite && v != v.roundToDouble();
  if (v is String) return RegExp(r'^-?\d+\.\d+$').hasMatch(v.trim());
  return false;
}

bool _isCoordPair(List<Object?> l) =>
    l.length == 2 && l.every((e) => e is double && _isFractional(e) && e.abs() <= CrashPolicy.coordMaxAbs);

/// 소수(정수가 아닌 double)이고 절댓값 상한 이하인지 (좌표일 수 있는 숫자 값).
bool _isCoordLikeNumber(Object? v) => v is double && _isFractional(v) && v.abs() <= CrashPolicy.coordMaxAbs;

/// JSON 값(Map·List·String·숫자) 전체를 거른다 (머리 주석 JSON 규칙). 너무 깊으면 [StateError].
/// [ownerKey]: 이 값이 들어 있는 Map의 키 (SDK double 필드를 가리는 데 쓴다).
Object? scrubJson(Object? v, [int depth = 0, String? ownerKey]) {
  if (depth > CrashPolicy.maxScrubDepth) throw StateError('scrub depth');
  if (v is String) return _isoTime.hasMatch(v) ? v : scrubText(v);
  if (_isCoordLikeNumber(v)) return redactedNumber;
  if (v is List) {
    if (_isCoordPair(v)) return redactedCoords;
    return [for (final e in v) scrubJson(e, depth + 1)];
  }
  if (v is Map) {
    final keep = _sdkDoubleFields[ownerKey] ?? const <String>{};
    final out = <String, dynamic>{};
    for (final e in v.entries) {
      final key = '${e.key}';
      final k = key.toLowerCase();
      if (k == 'vars') continue;
      if (_coordKeys.contains(k)) {
        out[scrubText(key)] = redacted;
      } else if ((k == 'x' || k == 'y') && _isFractional(e.value)) {
        out[key] = redacted;
      } else if (keep.contains(k) && e.value is num) {
        out[key] = e.value; // SDK가 double로 읽는 구조 필드 (좌표 아님)
      } else {
        out[scrubText(key)] = scrubJson(e.value, depth + 1, k);
      }
    }
    return out;
  }
  return v; // 정수, 범위 밖 숫자, bool, null
}

/// beforeSend: 이벤트 JSON 전체를 거르고 [extraTags]를 더한다. 실패하면 null (보내지 않음).
SentryEvent? scrubEvent(SentryEvent event, {Map<String, String> extraTags = const {}}) {
  try {
    final json = event.toJson();
    if (extraTags.isNotEmpty) {
      final tags = json['tags'];
      json['tags'] = <String, dynamic>{if (tags is Map) ...tags.cast<String, dynamic>(), ...extraTags};
    }
    final clean = scrubJson(json);
    if (clean is! Map<String, dynamic>) return null;
    return SentryEvent.fromJson(clean);
  } on Object {
    return null;
  }
}

/// beforeBreadcrumb: message·data를 거른다. 실패하면 null (남기지 않음).
Breadcrumb? scrubBreadcrumb(Breadcrumb? crumb) {
  if (crumb == null) return null;
  try {
    final clean = scrubJson(crumb.toJson());
    if (clean is! Map<String, dynamic>) return null;
    return Breadcrumb.fromJson(clean);
  } on Object {
    return null;
  }
}
