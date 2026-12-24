// bundle 코스 → 판정 입력. 켠 코스 하나만 판정 모듈에 넘긴다 (켜지 않은 코스는 입력 자체가 없다).
import '../data/bundle.dart';
import 'models.dart';

JudgeCourse judgeCourseFromGroup(BundleGroup g) => JudgeCourse(
      id: g.id,
      roadProfile: g.roadProfile,
      spots: [
        for (final s in g.spots)
          JudgeSpot(
            id: s.id,
            code: s.code,
            lat: s.lat,
            lng: s.lng,
            sortOrder: s.sortOrder,
            enterRadiusM: s.enterRadius?.toDouble(),
            exitRadiusM: s.exitRadius?.toDouble(),
            clusterKey: s.clusterKey,
          ),
      ],
    );
