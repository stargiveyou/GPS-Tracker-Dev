// 디버그 빌드의 깨우기 기록(lib/background/wake_log.dart)과 CSV 내보내기(M6 D4)에 쓰는 이름 붙인 값.
// 판정 상수가 아니라 rules.json이 아니라 여기에 둔다. 릴리스 빌드에는 기록도 내보내기도 없다.

class DebugLogPolicy {
  DebugLogPolicy._();

  /// 깨우기 기록을 남길 최대 개수 (넘으면 오래된 것부터 버린다). 디버그 화면·CSV 분량.
  static const wakeLogMaxEntries = 300;

  /// isolate 사이 쓰기 잠금(IsolateNameServer 이름)을 기다리는 상한. 넘으면 잠금을 남기고 죽은 엔진으로 보고 가져온다.
  static const wakeLogLockTimeout = Duration(seconds: 1);

  /// 잠금을 다시 시도하는 간격.
  static const wakeLogLockRetry = Duration(milliseconds: 10);

  /// 기록 한 줄을 기다리는 상한 (잠금 대기보다 길게). 저장이 멈춰도 판정과 중지 요청은 이어 간다.
  static const wakeLogAddTimeout = Duration(seconds: 2);

  /// 내보내기 임시 파일 이름 앞부분과 확장자 (앱 임시 폴더). 공유가 끝나면 지운다.
  static const exportFilePrefix = 'wake_log_';
  static const exportFileExt = '.csv';

  /// 내보내기 임시 파일을 두는 하위 폴더 (앱 임시 폴더 아래).
  static const exportDirName = 'wake_log_export';

  /// share_plus(Android)가 공유할 파일을 복사해 두는 폴더 (앱 임시 폴더 아래, share_plus 13 Share.kt shareCacheFolder).
  /// 다음 공유 때 share_plus가 비우고, 우리도 디버그 화면을 열 때·앱 시작 때(디버그 빌드) 우리 파일만 지운다.
  static const sharePlusCacheDirName = 'share_plus';
}
