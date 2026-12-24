// 메인 화면 (M3 B4, plan.md 172~178줄). 코스를 켜 두었을 때의 홈.
//   위에서부터: 안내 켜짐 표시(켠 코스 이름, '안내 끄기') → 지도 자리 → 하단 길 안내 패널.
//   토스트·지점 카드·디버그 오버레이는 앱 루트(SpotDisplayHost)에서 뜬다.
//
// 지도: Husky 결정(2026-12-13)으로 자리만 둔다. 지도 플러그인이 정해지면 이 자리를 채운다.
// 길 안내 패널(P1 '길 안내'): 판정기의 길 안내 목적지(nav_destination_spot)를 그대로 쓴다. 화면에서 따로 정하지 않는다
//   (사용자가 다시 보기 목록에서 직접 고른 경우만 저장소에 쓴다). 방향과 직선 거리는 헤드리스가 넘긴 현재 위치로
//   메모리에서만 계산한다. 헤드리스가 목적지를 넘기면 ui_bridge 'tour' 메시지로 저장소를 다시 읽는다.
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import '../background/ui_bridge.dart' show UiPosition;
import '../data/bundle.dart';
import '../judge/geo.dart';
import '../nav/route_guide.dart';
import 'course_list_screen.dart' show CourseNoticeBanner, openSettings;
import 'permission_screen.dart';
import 'spot_list_screen.dart';
import 'spot_presenter.dart';
import 'update_screen.dart';

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  AppLifecycleListener? _lifecycle;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 앱이 뒤에 있는 동안 헤드리스 판정이 목적지를 넘겼을 수 있어, 앞으로 오면 저장소에서 다시 읽는다.
    _lifecycle ??= AppLifecycleListener(onResume: () => AppScope.of(context).reloadTourState());
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final g = app.activeCourse;
    return Scaffold(
      appBar: AppBar(
        title: const Text('근접 안내'),
        actions: [
          IconButton(
            key: const ValueKey('open-spot-list'),
            tooltip: '지점 다시 보기',
            icon: const Icon(Icons.list_alt_outlined),
            onPressed: g == null
                ? null
                : () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SpotListScreen())),
          ),
          IconButton(
            key: const ValueKey('open-settings'),
            tooltip: '설정',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => openSettings(context),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (g != null) TourStatusBar(course: g),
          const UpdateBanner(),
          const CourseNoticeBanner(),
          const PermissionBanner(),
          const Expanded(child: MapPlaceholder()),
          if (g != null) const GuidePanel(),
        ],
      ),
    );
  }
}

/// 안내 켜짐 표시: 켠 코스 이름과 '안내 끄기'.
class TourStatusBar extends StatelessWidget {
  const TourStatusBar({super.key, required this.course});

  final BundleGroup course;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(children: [
          const Icon(Icons.near_me_outlined),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('안내 중', style: theme.textTheme.labelMedium),
              Text(course.title, style: theme.textTheme.titleMedium, key: const ValueKey('active-course-title')),
            ]),
          ),
          TextButton(
            key: const ValueKey('disable-course'),
            onPressed: app.loading || app.enabling ? null : app.disableCourse,
            child: const Text('안내 끄기'),
          ),
        ]),
      ),
    );
  }
}

/// 지도 자리. 지도 플러그인이 정해지면 채운다 (Husky 결정 2026-12-13).
class MapPlaceholder extends StatelessWidget {
  const MapPlaceholder({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ColoredBox(
      key: const ValueKey('map-placeholder'),
      color: theme.colorScheme.surfaceContainerHighest,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.map_outlined, size: 48, color: theme.colorScheme.outline),
            const SizedBox(height: 8),
            const Text('지도 자리', textAlign: TextAlign.center),
            const SizedBox(height: 4),
            Text(
              '지도는 준비 중입니다. 지도가 들어가기 전까지는 아래 길 안내 버튼으로 카카오내비를 여세요.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          ]),
        ),
      ),
    );
  }
}

/// 처음 방위각(도, 북쪽 0, 시계 방향). 화면 표시용 (판정에는 쓰지 않는다).
double bearingDeg(double lat1, double lng1, double lat2, double lng2) {
  double rad(double d) => d * math.pi / 180;
  final p1 = rad(lat1), p2 = rad(lat2), dl = rad(lng2 - lng1);
  final y = math.sin(dl) * math.cos(p2);
  final x = math.cos(p1) * math.sin(p2) - math.sin(p1) * math.cos(p2) * math.cos(dl);
  return (math.atan2(y, x) * 180 / math.pi + 360) % 360;
}

/// 방위각 → 여덟 방위 이름.
String compassName(double deg) {
  const names = ['북', '북동', '동', '남동', '남', '남서', '서', '북서'];
  return names[((deg % 360) / 45).round() % 8];
}

/// 하단 길 안내 패널: 목적지 이름, 방향(현재 위치 기준, 북쪽 기준 방위), 직선 거리, '길 안내' 버튼.
class GuidePanel extends StatelessWidget {
  const GuidePanel({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final presenter = SpotScope.maybeOf(context);
    final g = app.activeCourse;
    final destId = app.destinationSpotId;
    final dest = g?.spots.where((s) => s.id == destId).firstOrNull;
    final theme = Theme.of(context);

    Widget direction(UiPosition? p) {
      if (dest == null) return const SizedBox.shrink();
      if (p == null) {
        return const Text('현재 위치를 아직 받지 못했습니다 (투어 구역 안에서 정밀 위치를 받으면 보입니다)',
            key: ValueKey('guide-direction'));
      }
      final d = haversineM(p.lat, p.lng, dest.lat, dest.lng);
      final b = bearingDeg(p.lat, p.lng, dest.lat, dest.lng);
      return Row(children: [
        // 나침반을 쓰지 않으므로 화면 위쪽 = 북쪽 기준 방위다.
        Transform.rotate(angle: b * math.pi / 180, child: const Icon(Icons.navigation, size: 20)),
        const SizedBox(width: 8),
        Text('${compassName(b)}쪽 · 직선 약 ${formatDistance(d)}', key: const ValueKey('guide-direction')),
      ]);
    }

    return Material(
      elevation: 8,
      color: theme.colorScheme.surface,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            key: const ValueKey('guide-panel'),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('길 안내 목적지', style: theme.textTheme.labelMedium),
              Text(
                dest == null ? '목적지 없음 (지점 목록에서 고를 수 있습니다)' : '${dest.code}  ${dest.name}',
                key: const ValueKey('guide-destination'),
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              if (presenter == null)
                direction(null)
              else
                ValueListenableBuilder<UiPosition?>(
                  valueListenable: presenter.positionListenable,
                  builder: (context, p, _) => direction(p),
                ),
              const SizedBox(height: 8),
              FilledButton.icon(
                key: const ValueKey('guide-button'),
                icon: const Icon(Icons.navigation_outlined),
                label: Text(app.routeGuide == null ? '길 안내 (이 기기에서 쓸 수 없음)' : '길 안내'),
                onPressed: dest == null || app.routeGuide == null ? null : () => startGuide(context, app),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 지금 길 안내 목적지로 카카오내비(없으면 카카오맵 길찾기)를 연다. 둘 다 없으면 설치 안내.
Future<void> startGuide(BuildContext context, AppState app) async {
  final outcome = await app.guideToDestination();
  if (!context.mounted || outcome != GuideOutcome.notInstalled) return;
  final guide = app.routeGuide!;
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('길 안내 앱이 없습니다'),
      content: const Text('카카오내비(또는 카카오맵)를 설치하면 목적지까지 자동차 길 안내를 받을 수 있습니다.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('닫기')),
        if (guide.navi.installPage != null)
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              guide.openInstallPage();
            },
            child: const Text('카카오내비 설치'),
          ),
      ],
    ),
  );
}
