// 표시 방식 규칙 (plan.md 268~279 근접_표시). 화면(SpotPresenter: 카드 자동 열기)과 헤드리스(BackgroundRunner: 음성)가
// 같은 함수를 쓴다. 판정(lib/judge)이 아니라 판정 결과를 어떻게 보여 줄지의 규칙이다. 주행 기준 속도는 rules.json
// driving_speed_kmh(판정 상수)를 쓴다.
//
//   주행중 = 센서 속도 >= driving_speed_kmh 그리고 동승자 모드 아님
//   if 앱이 앞에 있고 주행중 아님: 토스트 + 설명 페이지 열기 (음성 없음)
//   else: 헤드업 알림 + 음성으로 문구 읽기
import '../judge/models.dart';
import '../judge/rules.dart';

/// 주행 중(설명 페이지를 자동으로 열지 않고 음성으로 읽는 상태)인지.
///   - 동승자 모드면 주행 중으로 보지 않는다 (페이지를 연다).
///   - 센서 속도나 판정 상수를 모르면 주행 중으로 본다 (안전한 쪽).
///   - 판정이 headsUp(판정 속도가 주행 기준 이상)으로 낸 표시도 주행 중으로 본다.
///   - 속도가 숫자가 아니면(NaN) 주행 중으로 본다: '기준보다 작다'가 참일 때만 주행이 아니다.
bool isDrivingForDisplay({
  required Rules? rules,
  required ShowKind kind,
  required double? sensorSpeedMps,
  required bool passengerMode,
}) {
  if (passengerMode) return false;
  if (rules == null || sensorSpeedMps == null) return true;
  return kind != ShowKind.toastAndPage || !(sensorSpeedMps < rules.drivingSpeedMps);
}

/// 음성으로 등록 문구를 읽을지 (plan.md 268~279의 else 분기). 알림을 끄면 음성도 없다 (리더 결정 2026-12-13).
/// [appForeground]: 이 표시를 낼 때 앱 화면이 앞에 있었는지 (모르면 false: 읽는 쪽).
bool shouldSpeakSpot({
  required bool notificationsOn,
  required bool appForeground,
  required bool driving,
}) =>
    notificationsOn && (!appForeground || driving);
