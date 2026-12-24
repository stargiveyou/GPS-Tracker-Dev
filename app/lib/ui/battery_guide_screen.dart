// 제조사 배터리 최적화 예외 안내 (자리만). 제조사별 단계별 안내와 그림은 실기기 확인(A6) 뒤 채운다.
// 앱이 직접 예외를 요청(REQUEST_IGNORE_BATTERY_OPTIMIZATIONS)하지 않고 설정 화면으로 보낸다
// (Google Play 정책상 이 앱 목적으로는 직접 요청 권한이 허용되지 않을 수 있다).
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';

class BatteryGuideScreen extends StatelessWidget {
  const BatteryGuideScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('배터리 최적화 예외')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('일부 휴대폰은 화면이 꺼진 동안 앱을 멈춰 지점 알림이 늦거나 오지 않습니다. '
              '아래 설정에서 이 앱을 배터리 최적화 예외(제한 없음)로 바꿔 주세요.'),
          const SizedBox(height: 16),
          const Text('삼성: 설정 > 애플리케이션 > 근접 안내 > 배터리 > 제한 없음  (자리: A6에서 확인 후 고침)'),
          const Text('그 밖의 제조사: 자리 (A6에서 채움)'),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: app.platform?.openBatteryOptimizationSettings,
            child: const Text('배터리 최적화 설정 열기'),
          ),
        ],
      ),
    );
  }
}
