// 권한 요청 흐름 (docs/plan.md '배터리, 권한, 개인정보').
//   (1) 앱 사용 중 위치 → (2) 알림 → (3) 항상 허용 위치 (Android 11+는 설정 화면에서 고른다)
// 정확한 위치가 꺼져 있으면 다시 요청한다. 제조사 배터리 최적화 예외 안내로 넘어가는 자리를 둔다.
// 설정 앱에 다녀오면(앱이 다시 앞으로 오면) 상태를 다시 읽는다.
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../background/channels.dart';
import 'battery_guide_screen.dart';

class PermissionScreen extends StatefulWidget {
  const PermissionScreen({super.key});

  @override
  State<PermissionScreen> createState() => _PermissionScreenState();
}

class _PermissionScreenState extends State<PermissionScreen> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) AppScope.of(context).refreshPermissions();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.permissions;
    final platform = app.platform;
    final isAndroid = defaultTargetPlatform == TargetPlatform.android;

    Widget step({
      required int n,
      required String title,
      required String desc,
      required bool done,
      required bool enabled,
      required String action,
      required Future<void> Function() onPressed,
    }) =>
        Card(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  CircleAvatar(radius: 14, child: done ? const Icon(Icons.check, size: 16) : Text('$n')),
                  const SizedBox(width: 12),
                  Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
                ]),
                const SizedBox(height: 8),
                Text(desc),
                if (!done) ...[
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: enabled ? () => app.runPermissionStep(onPressed) : null,
                    child: Text(action),
                  ),
                ],
              ],
            ),
          ),
        );

    if (platform == null || p == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('권한')),
        body: const Center(child: Text('이 기기에서는 위치 권한을 확인할 수 없습니다')),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('권한 설정')),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Text('위치는 기기 안에서만 계산하고 어디에도 보내지 않습니다. 투어 구역 안에서만 정밀 위치를 씁니다.'),
          ),
          if (!p.serviceEnabled)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: Text('기기의 위치 서비스가 꺼져 있습니다. 설정에서 켜 주세요.'),
            ),
          step(
            n: 1,
            title: '위치 (앱 사용 중)',
            desc: '등록 지점에 다가갔는지 확인하려면 위치가 필요합니다.',
            done: p.hasForeground,
            enabled: true,
            action: '위치 허용',
            onPressed: platform.requestWhenInUse,
          ),
          step(
            n: 2,
            title: '알림',
            desc: '지점에 다가가면 내비 위에 알림을 잠깐 띄웁니다.',
            done: app.notificationsEnabled == true,
            enabled: p.hasForeground && app.notifications != null,
            action: '알림 허용',
            onPressed: () async => app.notifications?.request(),
          ),
          step(
            n: 3,
            title: "위치 '항상 허용'",
            desc: isAndroid
                ? "카카오내비가 앞에 있는 동안 이 앱은 뒤에 있습니다. 다음 화면(설정)에서 '항상 허용'을 골라 주세요."
                : "카카오내비가 앞에 있는 동안 이 앱은 뒤에 있습니다. 묻는 창에서 '항상 허용으로 변경'을 골라 주세요.",
            done: p.hasAlways,
            enabled: p.hasForeground,
            action: isAndroid ? "설정에서 '항상 허용' 고르기" : "'항상 허용' 요청",
            onPressed: platform.requestAlways,
          ),
          if (p.hasForeground && !p.precise)
            step(
              n: 4,
              title: '정확한 위치',
              desc: '대략적인 위치로는 지점 안내를 할 수 없어 판정을 멈춥니다. 정확한 위치를 켜 주세요.',
              done: false,
              enabled: true,
              action: '정확한 위치 켜기',
              onPressed: platform.requestPrecise,
            ),
          if (p.hasForeground && !p.hasAlways)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text('묻는 창이 다시 뜨지 않으면 앱 설정에서 직접 바꿔 주세요.'),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: OutlinedButton(onPressed: platform.openAppSettings, child: const Text('앱 설정 열기')),
          ),
          if (isAndroid)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: OutlinedButton(
                onPressed: () => Navigator.of(context)
                    .push(MaterialPageRoute<void>(builder: (_) => const BatteryGuideScreen())),
                child: const Text('배터리 최적화 예외 안내'),
              ),
            ),
          if (app.zoneError != null)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text('구역 등록 실패: ${app.zoneError}'),
            ),
        ],
      ),
    );
  }
}

/// 메인 화면 위 경고. '항상 허용'이 없거나 정확한 위치가 꺼져 있으면 보인다. 누르면 권한 화면.
class PermissionBanner extends StatelessWidget {
  const PermissionBanner({super.key});

  /// 항상 허용이 없을 때 문구 (docs/plan.md '거부했을 때').
  static const noAlwaysText = '내비를 쓰는 동안 알림이 오지 않습니다';

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final p = app.permissions;
    if (p == null || p.backgroundReady) return const SizedBox.shrink();
    final String detail;
    if (!p.hasForeground) {
      detail = '위치 권한이 없습니다. 눌러서 권한을 설정하세요.';
    } else if (!p.precise) {
      detail = '정확한 위치가 꺼져 있어 지점 안내를 멈춥니다. 눌러서 켜 주세요.';
    } else if (!p.serviceEnabled) {
      detail = '기기 위치 서비스가 꺼져 있습니다.';
    } else {
      detail = "위치 '항상 허용'이 필요합니다. 눌러서 권한을 설정하세요.";
    }
    return Material(
      color: Theme.of(context).colorScheme.errorContainer,
      child: ListTile(
        leading: const Icon(Icons.location_off_outlined),
        title: Text(p.hasAlways ? '지점 안내를 할 수 없습니다' : noAlwaysText),
        subtitle: Text(detail),
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PermissionScreen())),
      ),
    );
  }
}

/// PermissionInfo를 읽기 쉬운 한 줄로 (디버그 화면용).
String describePermissions(PermissionInfo? p) {
  if (p == null) return '(모름)';
  final loc = switch (p.location) {
    LocationAccess.always => '항상 허용',
    LocationAccess.whenInUse => '앱 사용 중',
    LocationAccess.notDetermined => '묻지 않음',
    LocationAccess.denied => '거부',
  };
  return '$loc · 정확한 위치 ${p.precise ? '켜짐' : '꺼짐'} · 위치 서비스 ${p.serviceEnabled ? '켜짐' : '꺼짐'}';
}
