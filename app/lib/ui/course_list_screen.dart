// 시작 화면 (M3 B4): 코스 목록 → 코스 상세. 진행률은 보여 주지 않는다.
// 홈(HomeScreen): 켠 코스가 있으면 메인 화면, 없으면 코스 목록. 공개 코스가 하나뿐이면 목록을 건너뛰고 코스 상세를 바로 보여 준다.
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import 'permission_screen.dart';
import 'course_detail_screen.dart';
import 'main_screen.dart';
import 'settings_screen.dart';
import 'update_screen.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    if (app.activeCourse != null) return const MainScreen();
    final groups = app.bundle?.groups ?? const [];
    if (groups.length == 1) return CourseDetailScreen(groupId: groups.first.id, isHome: true);
    return const CourseListScreen();
  }
}

class CourseListScreen extends StatelessWidget {
  const CourseListScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final groups = app.bundle?.groups ?? const [];

    return Scaffold(
      appBar: AppBar(
        title: const Text('코스'),
        actions: [
          IconButton(
            key: const ValueKey('open-settings'),
            tooltip: '설정',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => openSettings(context),
          ),
        ],
      ),
      body: Column(children: [
        const UpdateBanner(),
        const CourseNoticeBanner(),
        const PermissionBanner(),
        Expanded(child: RefreshIndicator(
        onRefresh: app.syncNow,
        child: groups.isEmpty
            ? ListView(children: [
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: app.loading
                      ? const Center(child: CircularProgressIndicator())
                      : const Text('코스 데이터가 없습니다.\n서버 주소(API_BASE_URL)와 네트워크를 확인하세요.'),
                ),
              ])
            : ListView.builder(
                itemCount: groups.length,
                itemBuilder: (context, i) {
                  final g = groups[i];
                  final active = g.id == app.activeCourseId;
                  return Card(
                    margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                    child: ListTile(
                      key: ValueKey('course-${g.id}'),
                      title: Text(g.title),
                      subtitle: Text('${g.summary}\n지점 ${g.spots.length}곳'),
                      isThreeLine: true,
                      trailing: active ? const Chip(label: Text('안내 중')) : null,
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(builder: (_) => CourseDetailScreen(groupId: g.id)),
                      ),
                    ),
                  );
                },
              ),
      )),
      ]),
    );
  }
}

/// 코스 관련 안내 한 줄 (켠 코스가 서버에서 내려가 껐을 때 등). 닫으면 사라진다.
class CourseNoticeBanner extends StatelessWidget {
  const CourseNoticeBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final notice = app.courseNotice;
    if (notice == null) return const SizedBox.shrink();
    return Material(
      color: Theme.of(context).colorScheme.secondaryContainer,
      child: ListTile(
        leading: const Icon(Icons.info_outline),
        title: Text(notice),
        trailing: IconButton(
          tooltip: '닫기',
          icon: const Icon(Icons.close),
          onPressed: app.clearCourseNotice,
        ),
      ),
    );
  }
}

/// 설정 화면 (디버그 화면은 설정에서 들어간다).
void openSettings(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen()));
