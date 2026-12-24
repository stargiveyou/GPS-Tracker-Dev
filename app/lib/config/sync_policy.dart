// 동기화 시점과 업데이트 안내에 쓰는 앱 설정 값 (판정 상수가 아니다).
//
// 임시 위치: contracts/rules.json에 없는 값이라 여기 한 곳에만 둔다. 계약으로 옮길지는 리더가 정한다 (M3 B2 보고).
// 코드의 다른 곳에 같은 숫자를 다시 쓰지 않는다.
class SyncPolicy {
  const SyncPolicy._();

  /// 앱이 다시 앞으로 올 때(resumed) 동기화하는 최소 간격. 마지막 동기화가 끝난 뒤 이보다 짧으면 건너뛴다.
  /// 단조 시계(Stopwatch)로 잰다. 기기 시각을 바꿔도 간격이 틀어지지 않는다.
  /// 권한 대화상자, 알림 창, 앱 전환으로 resumed가 짧은 시간에 여러 번 와도 요청이 몰리지 않게 한다
  /// (ngrok 무료 한도 월 요청 2만 건). '안내 시작'과 당겨서 새로고침은 이 간격을 보지 않는다.
  static const resumeMinInterval = Duration(minutes: 5);

  /// 동기화 한 번(/api/version과 /api/bundle을 합쳐)에 쓰는 시간 예산. 넘으면 진행 중인 요청을 취소하고
  /// 실패로 보고 저장된 데이터로 계속한다. '안내 시작'은 동기화가 끝난 뒤 코스를 켜므로, 신호가 약한 현장에서
  /// 버튼이 오래 묶이지 않게 한다. 늦게 온 응답은 버린다 (투어가 시작된 뒤 bundle이 바뀌지 않게).
  static const syncTotalTimeout = Duration(seconds: 15);

  /// 코스를 켠 뒤 그 코스 사진을 미리 받을 때 동시에 받는 수 (B7 리더 결정: 1~2건).
  /// 현장 신호가 약할 수 있어 크게 두지 않는다.
  static const mediaPrefetchConcurrency = 2;

  /// 사진 하나를 받을 때 기다리는 최대 시간 (미리 받기와 지점 화면 공통). 넘으면 요청을 취소한다.
  /// 미리 받기에서 넘긴 사진은 이번 투어에서 다시 시도하지 않고, 지점 화면에서 볼 때 다시 받는다.
  /// 둘 다 같은 값을 쓰므로, 같은 경로를 합쳐 기다리는 쪽도 이 시간 안에 끝난다.
  /// 사진은 장당 300KB 이하 권장(docs/plan.md '앱의 데이터 동기화').
  static const mediaRequestTimeout = Duration(seconds: 20);

  /// 앱 스토어 업데이트 링크. 아직 없다 (스토어 등록 전). 정해지면 여기에만 넣는다.
  static const String? storeUrl = null;
}
