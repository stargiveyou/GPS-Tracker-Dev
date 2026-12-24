// GET /api/bundle 응답 모델 (contracts/api.md). 순수 Dart.
//
// { version, min_app_version, groups: [ { id, title, summary, body, cover_path, sort_order, road_profile,
//   spots: [ { id, code, name, summary, body, lat, lng, enter_radius, exit_radius, cluster_key, sort_order,
//              images: [ { path, caption, width, height } ] } ],
//   route_legs: [ { from_spot, to_spot, path: [[lng, lat], ...], distance_m, duration_s, status } ] } ] }

class Bundle {
  const Bundle({required this.version, required this.minAppVersion, required this.groups});

  final int version;
  final String? minAppVersion;

  /// 공개 코스, 관리자가 정한 순서.
  final List<BundleGroup> groups;

  BundleGroup? group(String? id) {
    for (final g in groups) {
      if (g.id == id) return g;
    }
    return null;
  }

  /// If-None-Match에 보낼 값. 서버 ETag 형식은 `"v<version>"`.
  String get etag => '"v$version"';

  factory Bundle.fromJson(Map<String, dynamic> j) => Bundle(
        version: (j['version'] as num).toInt(),
        minAppVersion: j['min_app_version'] as String?,
        groups: [
          for (final g in (j['groups'] as List? ?? const []))
            BundleGroup.fromJson(g as Map<String, dynamic>),
        ]..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)),
      );

  Map<String, dynamic> toJson() => {
        'version': version,
        'min_app_version': minAppVersion,
        'groups': [for (final g in groups) g.toJson()],
      };
}

class BundleGroup {
  const BundleGroup({
    required this.id,
    required this.title,
    required this.summary,
    required this.body,
    required this.coverPath,
    required this.sortOrder,
    required this.roadProfile,
    required this.spots,
    required this.routeLegs,
  });

  final String id;
  final String title;
  final String summary;
  final String body;
  final String? coverPath;
  final int sortOrder;
  final String roadProfile;

  /// sort_order 순서.
  final List<BundleSpot> spots;
  final List<RouteLeg> routeLegs;

  factory BundleGroup.fromJson(Map<String, dynamic> j) => BundleGroup(
        id: j['id'] as String,
        title: j['title'] as String? ?? '',
        summary: j['summary'] as String? ?? '',
        body: j['body'] as String? ?? '',
        coverPath: j['cover_path'] as String?,
        sortOrder: (j['sort_order'] as num?)?.toInt() ?? 0,
        roadProfile: j['road_profile'] as String? ?? '',
        spots: [
          for (final s in (j['spots'] as List? ?? const []))
            BundleSpot.fromJson(s as Map<String, dynamic>),
        ]..sort((a, b) => a.sortOrder.compareTo(b.sortOrder)),
        routeLegs: [
          for (final r in (j['route_legs'] as List? ?? const []))
            RouteLeg.fromJson(r as Map<String, dynamic>),
        ],
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'summary': summary,
        'body': body,
        'cover_path': coverPath,
        'sort_order': sortOrder,
        'road_profile': roadProfile,
        'spots': [for (final s in spots) s.toJson()],
        'route_legs': [for (final r in routeLegs) r.toJson()],
      };
}

class BundleSpot {
  const BundleSpot({
    required this.id,
    required this.code,
    required this.name,
    required this.summary,
    required this.body,
    required this.lat,
    required this.lng,
    required this.enterRadius,
    required this.exitRadius,
    required this.clusterKey,
    required this.sortOrder,
    required this.images,
  });

  final String id;
  final String code;
  final String name;

  /// 토스트·알림 문구.
  final String summary;

  /// 설명 페이지 본문 (마크다운).
  final String body;
  final double lat;
  final double lng;

  /// m. null이면 코스 road_profile 프리셋.
  final int? enterRadius;

  /// m. null이면 진입 반경 × exit_radius_ratio.
  final int? exitRadius;
  final String? clusterKey;
  final int sortOrder;
  final List<SpotImage> images;

  factory BundleSpot.fromJson(Map<String, dynamic> j) => BundleSpot(
        id: j['id'] as String,
        code: j['code'] as String? ?? '',
        name: j['name'] as String? ?? '',
        summary: j['summary'] as String? ?? '',
        body: j['body'] as String? ?? '',
        lat: (j['lat'] as num).toDouble(),
        lng: (j['lng'] as num).toDouble(),
        enterRadius: (j['enter_radius'] as num?)?.toInt(),
        exitRadius: (j['exit_radius'] as num?)?.toInt(),
        clusterKey: j['cluster_key'] as String?,
        sortOrder: (j['sort_order'] as num?)?.toInt() ?? 0,
        images: [
          for (final i in (j['images'] as List? ?? const []))
            SpotImage.fromJson(i as Map<String, dynamic>),
        ],
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'code': code,
        'name': name,
        'summary': summary,
        'body': body,
        'lat': lat,
        'lng': lng,
        'enter_radius': enterRadius,
        'exit_radius': exitRadius,
        'cluster_key': clusterKey,
        'sort_order': sortOrder,
        'images': [for (final i in images) i.toJson()],
      };
}

class SpotImage {
  const SpotImage({required this.path, required this.caption, this.width, this.height});

  /// /media 아래 경로.
  final String path;
  final String caption;
  final int? width;
  final int? height;

  factory SpotImage.fromJson(Map<String, dynamic> j) => SpotImage(
        path: j['path'] as String,
        caption: j['caption'] as String? ?? '',
        width: (j['width'] as num?)?.toInt(),
        height: (j['height'] as num?)?.toInt(),
      );

  Map<String, dynamic> toJson() => {'path': path, 'caption': caption, 'width': width, 'height': height};
}

class RouteLeg {
  const RouteLeg({
    required this.fromSpot,
    required this.toSpot,
    required this.path,
    required this.distanceM,
    required this.durationS,
    required this.status,
  });

  final String fromSpot;
  final String toSpot;

  /// [[lng, lat], ...] (서버 형식 그대로).
  final List<List<double>> path;
  final num? distanceM;
  final num? durationS;

  /// ok 또는 needs_check. needs_check면 경로선 대신 직선 미리보기.
  final String status;

  bool get needsCheck => status == 'needs_check';

  factory RouteLeg.fromJson(Map<String, dynamic> j) => RouteLeg(
        fromSpot: j['from_spot'] as String,
        toSpot: j['to_spot'] as String,
        path: [
          for (final p in (j['path'] as List? ?? const []))
            [for (final v in (p as List)) (v as num).toDouble()],
        ],
        distanceM: j['distance_m'] as num?,
        durationS: j['duration_s'] as num?,
        status: j['status'] as String? ?? 'ok',
      );

  Map<String, dynamic> toJson() => {
        'from_spot': fromSpot,
        'to_spot': toSpot,
        'path': path,
        'distance_m': distanceM,
        'duration_s': durationS,
        'status': status,
      };
}
