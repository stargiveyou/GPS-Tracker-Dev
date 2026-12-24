// 다시 보기 (M3 B4, P1 '다시 보기'): 켠 코스의 지점 목록에서 어느 지점이든 지점 카드(B1)를 연다.
// 본 지점 표시와 진행률은 보여 주지 않는다 (plan.md 167줄).
// 목록에서 지점을 골라 길 안내 목적지로 정할 수 있다 (plan.md 168줄 '목록에서 고른 지점').
//   저장소의 nav_destination_spot만 바꾼다. 헤드리스 판정은 위치마다 저장소의 목적지를 읽어 판정기에 넣으므로
//   (BackgroundRunner) 판정기와 같은 목적지가 되고, 그 뒤 목적지 넘기기는 contracts/rules.md '해석'대로 판정기가 한다.
import 'package:material_ui/material_ui.dart';

import '../app_state.dart';
import 'spot_presenter.dart';

class SpotListScreen extends StatelessWidget {
  const SpotListScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final presenter = SpotScope.maybeOf(context);
    final g = app.activeCourse;
    return Scaffold(
      appBar: AppBar(title: const Text('지점 다시 보기')),
      body: g == null
          ? const Center(child: Text('켠 코스가 없습니다'))
          : ListView(
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Text('지점을 누르면 설명을 다시 봅니다. 길 안내 목적지를 직접 고를 수도 있습니다.'),
                ),
                for (final s in g.spots)
                  ListTile(
                    key: ValueKey('spot-row-${s.id}'),
                    title: Text('${s.code}  ${s.name}'),
                    subtitle: Text([
                      if (s.summary.isNotEmpty) s.summary,
                      if (s.clusterKey != null) '묶음 지점',
                    ].join(' · ')),
                    trailing: app.destinationSpotId == s.id
                        ? const Chip(label: Text('목적지'))
                        : TextButton(
                            key: ValueKey('choose-destination-${s.id}'),
                            onPressed: () async {
                              // 저장하지 못하면 false (AppState가 안내 문구도 둔다). 여기서도 바로 알린다.
                              final ok = await app.chooseDestination(s.id);
                              if (!ok && context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text(AppState.destinationSaveFailedNotice)));
                              }
                            },
                            child: const Text('목적지로'),
                          ),
                    onTap: presenter == null ? null : () => presenter.openCardForSpot(s.id),
                  ),
              ],
            ),
    );
  }
}
