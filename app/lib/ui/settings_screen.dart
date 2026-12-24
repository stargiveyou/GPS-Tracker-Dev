// 설정 화면 (M3 B4, plan.md 178줄).
//   - 알림, 진동, 동승자 모드: 기기에 저장한다 (LocalStore 설정 키 세 개). 헤드리스도 표시할 때 같은 값을 읽는다.
//   - 본 지점 기록 초기화: spot_last_shown을 지운다 (확인 대화상자). 안내 중이면 헤드리스에 요청한다 (ui_bridge reset).
//   - 디버그 오버레이: 저장하지 않는다 (B3).
//   - 권한 상태와 바로 가기, Android 배터리 최적화 예외 안내.
//   - 디버그 화면: M7 전까지 모든 빌드에서 연다 (M5 현장 테스트용).
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../data/local_store.dart' show AppSettings;
import 'battery_guide_screen.dart';
import 'debug_overlay.dart';
import 'debug_screen.dart';
import 'permission_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  /// 상시 알림 안내 문구.
  static const ongoingNotice = "안내 중 상단에 고정되는 '투어 안내 중' 알림은 위치 안내에 필요해 끌 수 없습니다.";

  /// 시작 실패 알림('안내 상태' 채널, Android StartFailure)은 지점 안내가 아니라 상태 알림이라 이 설정과 상관없이 뜬다 (리더 결정).
  static const statusNotice = '안내를 시작하지 못했을 때의 상태 알림은 따로 뜹니다.';

  Future<void> _confirmReset(BuildContext context, AppState app) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('본 지점 기록을 지울까요?'),
        content: const Text('지점마다 마지막으로 안내한 시각을 지웁니다. 지운 뒤에는 방금 안내한 지점도 다시 다가가면 바로 안내합니다.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('취소')),
          FilledButton(
            key: const ValueKey('reset-shown-confirm'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('지우기'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    // 안내 중이면 헤드리스 판정에 요청한다 (답이 없으면 최대 DisplayPolicy.headlessRequestTimeout 뒤 직접 쓴다).
    final cleared = await app.clearLastShown();
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(cleared ? '본 지점 기록을 지웠습니다' : '기록을 지우지 못했습니다')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final s = app.settings;
    final overlay = DebugOverlayScope.maybeOf(context);
    final p = app.permissions;
    final theme = Theme.of(context);

    Widget header(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
          child: Text(t, style: theme.textTheme.titleSmall),
        );
    Widget state(String k, String v) => ListTile(dense: true, title: Text(k), trailing: Text(v));
    // 저장하지 못했거나 설정을 읽지 못해 막혔으면 알린다 (스위치가 그냥 반응하지 않는 것처럼 보이지 않게).
    Future<void> change(AppSettings next) async {
      final ok = await app.updateSettings(next);
      if (!ok && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(app.settingsUnread ? AppState.settingsUnreadNotice : '설정을 저장하지 못했습니다. 다시 시도해 주세요.')));
      }
    }

    return Scaffold(
      appBar: AppBar(title: const Text('설정')),
      body: ListView(
        children: [
          header('안내'),
          if (app.settingsUnread)
            ListTile(
              key: const ValueKey('settings-unread'),
              leading: Icon(Icons.error_outline, color: theme.colorScheme.error),
              title: const Text(AppState.settingsUnreadNotice),
              subtitle: const Text('그동안은 기본값(알림·진동 켜짐, 동승자 모드 꺼짐)으로 안내합니다.'),
            ),
          SwitchListTile(
            key: const ValueKey('setting-notifications'),
            title: const Text('지점 알림'),
            subtitle: const Text('끄면 지점 알림과 음성 안내를 하지 않습니다. 앱이 화면에 있을 때의 안내(토스트)는 그대로 뜹니다.\n'
                '$ongoingNotice $statusNotice'),
            isThreeLine: true,
            value: s.notifications,
            onChanged: (v) => change(s.copyWith(notifications: v)),
          ),
          SwitchListTile(
            key: const ValueKey('setting-vibration'),
            title: const Text('진동'),
            subtitle: const Text('화면 안내(토스트)와 지점 알림의 진동을 함께 켜고 끕니다. iPhone은 진동을 끄면 알림 소리도 내지 않습니다.'),
            value: s.vibration,
            onChanged: (v) => change(s.copyWith(vibration: v)),
          ),
          SwitchListTile(
            key: const ValueKey('setting-passenger'),
            title: const Text('동승자 모드'),
            subtitle: const Text('켜면 차가 달리는 중에도 지점 설명 카드를 자동으로 엽니다. 운전하는 사람은 켜지 마세요.'),
            value: s.passengerMode,
            onChanged: (v) => change(s.copyWith(passengerMode: v)),
          ),
          ListTile(
            key: const ValueKey('reset-shown'),
            leading: const Icon(Icons.restart_alt),
            title: const Text('본 지점 기록 초기화'),
            subtitle: const Text('지점마다 마지막으로 안내한 시각을 지웁니다 (다시 안내까지 기다리는 시간이 풀립니다).'),
            onTap: () => _confirmReset(context, app),
          ),
          header('권한'),
          state("위치 '항상 허용'", p == null ? '모름' : (p.hasAlways ? '허용' : '아님')),
          state('정확한 위치', p == null ? '모름' : (p.precise ? '켜짐' : '꺼짐')),
          state('알림', switch (app.notificationsEnabled) { true => '허용', false => '꺼짐', null => '모름' }),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: OutlinedButton(
              key: const ValueKey('open-permissions'),
              onPressed: () =>
                  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PermissionScreen())),
              child: const Text('권한 설정'),
            ),
          ),
          if (app.platform != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: OutlinedButton(onPressed: app.platform!.openAppSettings, child: const Text('앱 설정 열기')),
            ),
          if (defaultTargetPlatform == TargetPlatform.android)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: OutlinedButton(
                onPressed: () =>
                    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const BatteryGuideScreen())),
                child: const Text('배터리 최적화 예외 안내'),
              ),
            ),
          header('개발·현장 테스트'),
          if (overlay != null)
            SwitchListTile(
              key: const ValueKey('setting-debug-overlay'),
              title: const Text('디버그 오버레이'),
              subtitle: const Text('정확도, 속도, 지점별 거리·반경·판정 상태, 추적 모드 (저장하지 않아 다시 켜면 꺼져 있습니다)'),
              value: overlay.enabled,
              onChanged: overlay.setEnabled,
            ),
          ListTile(
            key: const ValueKey('open-debug'),
            leading: const Icon(Icons.bug_report_outlined),
            title: const Text('디버그 화면'),
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const DebugScreen())),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}
