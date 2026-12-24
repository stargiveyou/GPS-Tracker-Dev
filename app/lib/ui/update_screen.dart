// 앱 업데이트 안내 (docs/plan.md 기술 보완 14: 설정 테이블의 min_app_version보다 낮은 앱은 업데이트 안내를 띄운다).
//
// 기획서는 막으라고 하지 않으므로 안내만 한다. 사용자는 '계속 쓰기'로 닫고 기기에 저장된 코스 데이터로 계속 쓴다.
// 낮은 앱은 새 bundle을 받지 않는다 (lib/net/sync_service.dart). 이번 실행에서 화면은 한 번만 자동으로 뜨고,
// 그 뒤에는 홈의 배너로 남는다. 안내를 띄웠는지는 메모리에만 둔다 (기기에 새 키를 만들지 않는다).
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../config/sync_policy.dart';

class UpdateScreen extends StatelessWidget {
  const UpdateScreen({super.key});

  static const title = '앱 업데이트 안내';
  static const continueLabel = '계속 쓰기';
  static const storeLabel = '스토어에서 업데이트';

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final min = app.minAppVersion;
    const storeUrl = SyncPolicy.storeUrl;
    return Scaffold(
      appBar: AppBar(title: const Text(title)),
      body: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Icon(Icons.system_update_outlined, size: 64),
            const SizedBox(height: 16),
            Text('새 버전의 앱이 필요합니다.', style: Theme.of(context).textTheme.titleLarge, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            Text(
              '지금 앱 버전: ${app.appVersion}'
              '${min == null ? '' : '\n필요한 최소 버전: $min'}',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            const Text(
              '업데이트 전까지는 새 코스 내용을 받지 않습니다. '
              '기기에 저장된 코스 데이터로 안내는 계속 쓸 수 있습니다.',
            ),
            const Spacer(),
            // 스토어 링크 자리. SyncPolicy.storeUrl이 정해지면 연결한다 (url_launcher).
            FilledButton.icon(
              icon: const Icon(Icons.open_in_new),
              label: Text(storeUrl == null ? '$storeLabel (준비 중)' : storeLabel),
              onPressed: null,
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () => Navigator.of(context).maybePop(),
              child: const Text(continueLabel),
            ),
          ],
        ),
      ),
    );
  }
}

/// 홈에 남는 한 줄 안내. 누르면 업데이트 안내 화면.
class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key});

  static const text = '새 버전으로 업데이트해 주세요';

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    if (!app.appOutdated) return const SizedBox.shrink();
    return Material(
      color: Theme.of(context).colorScheme.tertiaryContainer,
      child: ListTile(
        leading: const Icon(Icons.system_update_outlined),
        title: const Text(text),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => openUpdateScreen(context),
      ),
    );
  }
}

void openUpdateScreen(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const UpdateScreen()));
