// 크래시 리포트(M6 D3, Sentry)에 쓰는 이름 붙인 값. 판정 상수가 아니라 rules.json이 아니라 여기에 둔다.
// 좌표 거르기 규칙의 기준은 lib/crash/crash_scrub.dart 머리 주석.

class CrashPolicy {
  CrashPolicy._();

  /// 빌드 때 넣는 값 (--dart-define). 저장소·파일에 두지 않는다.
  static const dsnDefine = 'SENTRY_DSN';
  static const inDebugDefine = 'SENTRY_IN_DEBUG';
  static const releaseDefine = 'SENTRY_RELEASE';

  /// 소수점 아래가 이 자릿수 이상인 수는 좌표일 수 있다고 보고 지운다 (3자리 = 약 110m).
  /// 정수(줄 번호)와 버전 문자열(1.0.0)은 건드리지 않는다.
  static const coordMinFractionDigits = 3;

  /// 두 수가 쌍으로 붙어 있으면(규칙 2) 소수점 아래 이 자릿수부터 지운다 (36.52,126.60. 2자리 = 약 1.1km).
  /// 홀로 있는 수는 [coordMinFractionDigits] 그대로.
  static const coordPairMinFractionDigits = 2;

  /// 퍼센트 인코딩(%XX)을 푸는 최대 횟수 (이중·삼중 인코딩). 거르기 전에 푼다.
  static const maxPercentDecodePasses = 3;

  /// 위도·경도의 절댓값 상한 (이보다 큰 수는 좌표가 아니다).
  static const coordMaxAbs = 180.0;

  /// Sentry.init을 기다리는 상한. 넘으면 크래시 리포트 없이 시작을 이어 간다 (헤드리스 ready를 늦추지 않게).
  static const initTimeout = Duration(seconds: 2);

  /// 이벤트 하나에서 거를 JSON 깊이 상한. 넘으면 이벤트를 버린다 (거르기 실패 = 보내지 않음).
  static const maxScrubDepth = 64;
}
