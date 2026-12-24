// 코스 상세 (M3 B4 시작 화면): 제목, 설명, 표지, 지점 수, '안내 켜기'. 진행률은 보여 주지 않는다.
// '항상 허용' 위치 권한이 왜 필요한지는 권한을 묻기 전에 여기서 먼저 설명한다 (권한 요청은 권한 화면에서 단계별로).
// 지도는 메인 화면의 자리로 옮겼다 (Husky 결정 2026-12-13: 지도 플러그인이 정해지면 채운다).
// 한 번에 한 코스만 켠다. 켜면 홈이 메인 화면으로 바뀌고, 목록에서 들어왔으면 홈으로 돌아간다.
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../data/bundle.dart';
import 'course_list_screen.dart' show CourseNoticeBanner, openSettings;
import 'permission_screen.dart';
import 'spot_image_view.dart';
import 'update_screen.dart';

class CourseDetailScreen extends StatelessWidget {
  const CourseDetailScreen({super.key, required this.groupId, this.isHome = false});

  final String groupId;

  /// 공개 코스가 하나뿐이라 홈 대신 보이는 경우.
  final bool isHome;

  /// '항상 허용'이 필요한 이유 (권한을 묻기 전에 보여 준다).
  static const alwaysReason = "카카오내비로 길 안내를 받는 동안 이 앱은 화면 뒤에 있습니다. 그때도 등록 지점에 다가간 것을 알려 드리려면 "
      "위치 권한을 '항상 허용'으로 주셔야 합니다. 위치는 투어 구역 안에서만 정밀하게 쓰고, 기기 안에서만 계산하며 어디에도 보내지 않습니다.";

  Future<void> _enable(BuildContext context, AppState app, BundleGroup g) async {
    final nav = Navigator.of(context);
    await app.enableCourse(g.id);
    // 켜졌으면 홈(메인 화면)으로 돌아간다. 홈 대신 보이던 상세면 홈이 스스로 메인 화면으로 바뀐다.
    if (app.activeCourseId == g.id && !isHome && nav.mounted) nav.popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final g = app.bundle?.group(groupId);
    if (g == null) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(child: Text(app.courseNotice ?? '코스를 찾을 수 없습니다')),
      );
    }
    final active = app.activeCourseId == g.id;
    final otherActive = app.activeCourseId != null && !active;
    final theme = Theme.of(context);
    final cover = g.coverPath;
    final media = app.media;
    final p = app.permissions;

    return Scaffold(
      appBar: AppBar(
        title: Text(g.title),
        actions: [
          if (isHome)
            IconButton(
              key: const ValueKey('open-settings'),
              tooltip: '설정',
              icon: const Icon(Icons.settings_outlined),
              onPressed: () => openSettings(context),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (isHome) const UpdateBanner(),
          const CourseNoticeBanner(),
          if (cover != null && cover.isNotEmpty && media != null)
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SpotImageView(image: SpotImage(path: cover, caption: ''), cache: media),
            ),
          const SizedBox(height: 12),
          Text(g.title, style: theme.textTheme.headlineSmall),
          if (g.summary.isNotEmpty)
            Padding(padding: const EdgeInsets.only(top: 4), child: Text(g.summary, style: theme.textTheme.titleMedium)),
          if (g.body.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(g.body)),
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('지점 ${g.spots.length}곳', key: const ValueKey('spot-count')),
          ),
          const SizedBox(height: 16),
          // 권한을 묻기 전에 이유부터 (권한이 이미 다 있으면 숨긴다).
          if (p == null || !p.backgroundReady)
            Card(
              key: const ValueKey('always-reason'),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text("왜 위치 '항상 허용'이 필요한가요?", style: theme.textTheme.titleSmall),
                  const SizedBox(height: 8),
                  const Text(alwaysReason),
                  if (p != null) ...[
                    const SizedBox(height: 8),
                    OutlinedButton(
                      onPressed: () => Navigator.of(context)
                          .push(MaterialPageRoute<void>(builder: (_) => const PermissionScreen())),
                      child: const Text('권한 설정으로'),
                    ),
                  ],
                ]),
              ),
            ),
          const SizedBox(height: 8),
          FilledButton.icon(
            key: const ValueKey('enable-course'),
            icon: Icon(active ? Icons.stop_circle_outlined : Icons.play_circle_outline),
            label: Text(active ? '안내 끄기' : (otherActive ? '이 코스로 바꾸기' : '안내 켜기')),
            // '안내 켜기'는 동기화가 끝난 뒤 코스를 켠다. 그동안 버튼을 막아 두 번 눌리지 않게 한다
            // (AppState.enableCourse도 진행 중인 켜기와 합친다).
            onPressed: app.loading || app.enabling
                ? null
                : () => active ? app.disableCourse() : _enable(context, app, g),
          ),
          if ((app.loading || app.enabling) && !active)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text('코스 데이터를 확인하는 중입니다.'),
            ),
          if (otherActive)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text('켜 둔 다른 코스는 꺼집니다. 한 번에 한 코스만 안내합니다.'),
            ),
        ],
      ),
    );
  }
}
