// 화면 표시(토스트·카드)와 화면↔헤드리스 넘기기에 쓰는 앱 설정 값 (판정 상수가 아니다).
//
// 임시 위치: contracts/rules.json에 없는 값이라 여기 한 곳에만 둔다 (SyncPolicy와 같은 방식, M3 B1 보고).
// 주행 기준 속도(자동 열기)는 판정 상수라 여기 두지 않고 rules.json의 driving_speed_kmh를 쓴다.
class DisplayPolicy {
  const DisplayPolicy._();

  /// 헤드리스가 화면에 지점 표시를 넘길 때 화면의 답(claim/decline)을 기다리는 시간.
  /// 넘으면 시스템 알림을 띄운다 (못 정하면 알림 쪽으로). 화면 엔진이 살아 있으면 보통 수 ms 안에 답한다.
  /// 화면 엔진이 죽었는데 포트 이름이 남은 경우에만 이만큼 늦어진다.
  static const uiHandoffTimeout = Duration(seconds: 1);

  /// 화면이 claim을 보낸 뒤 헤드리스의 grant를 기다리는 시간. 헤드리스 결정 시간의 두 배보다 길어야 한다
  /// (UiSpotReceiver가 assert로 확인). 기다림이 끝나도 그 전에 도착한 grant는 버리지 않는다 (ui_bridge.dart 참고).
  static const uiGrantWait = Duration(seconds: 5);

  /// 화면이 헤드리스에 판정 상태 바꾸기(목적지 고르기, 본 지점 기록 초기화)를 요청한 뒤 ack를 기다리는 시간.
  /// 넘으면 화면이 저장소에 직접 쓴다. 헤드리스는 요청을 위치 처리 뒤에 줄 세워 처리하므로, 위치 하나 처리
  /// (화면 넘기기 최대 uiHandoffTimeout 포함)보다 넉넉히 길어야 한다.
  static const headlessRequestTimeout = Duration(seconds: 3);

  /// 직접 쓴 뒤 늦은 ack를 기다리는 시간. 오면 헤드리스 값으로 저장소를 다시 맞춘다(sync).
  static const headlessLateAckWait = Duration(minutes: 1);

  /// 인앱 토스트가 화면에 머무는 시간 (뒤에 줄을 선 토스트가 없을 때).
  static const toastDuration = Duration(seconds: 6);

  /// 뒤에 줄을 선 토스트가 있을 때 지금 토스트를 보여 주는 최소 시간. 지나면 다음 토스트로 넘긴다.
  /// 같은 위치 갱신에서 여러 지점이 떠도 모두 차례로 보인다. toastDuration보다 길 수 없다.
  static const toastQueuedDuration = Duration(seconds: 3);
}
