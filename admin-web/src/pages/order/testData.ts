// 테스트용 예제 코스 (docs/plan.md '예제 코스 데이터', 홍성 7곳). 6-2와 5는 묶음 A. 테스트에서만 쓴다.
import type { GroupDetail, RouteLeg, SpotWithImages, Status } from '@/api'

const BASE = [
  ['s9', '9', 36.515313, 126.593953],
  ['s8', '8', 36.515538, 126.603516],
  ['s7', '7', 36.516687, 126.598641],
  ['s61', '6-1', 36.515262, 126.600047],
  ['s62', '6-2', 36.525462, 126.594953],
  ['s5', '5', 36.525562, 126.595203],
  ['s4', '4', 36.517937, 126.597047],
] as const

export function exampleSpot(id: string, code: string, lat: number, lng: number, sort_order: number, extra: Partial<SpotWithImages> = {}): SpotWithImages {
  return {
    id, group_id: 'g1', sort_order, code, name: `지점 ${code}`, summary: '', body: '', lat, lng,
    enter_radius: null, exit_radius: null, cluster_key: code === '6-2' || code === '5' ? 'A' : null,
    status: 'active' as Status, created_at: '2026-12-01T00:00:00Z', updated_at: '2026-12-01T00:00:00Z', images: [],
    ...extra,
  }
}

export const exampleSpots = (): SpotWithImages[] => BASE.map(([id, code, lat, lng], i) => exampleSpot(id, code, lat, lng, i + 1))

export function leg(from: string, to: string, status: RouteLeg['status'] = 'ok', extra: Partial<RouteLeg> = {}): RouteLeg {
  return {
    from_spot: from, to_spot: to, status, computed_at: '2026-12-01T00:00:00Z',
    distance_m: status === 'ok' ? 1000 : null, duration_s: status === 'ok' ? 120 : null,
    path: status === 'ok' ? [[126.59, 36.51], [126.6, 36.52]] : [],
    ...extra,
  }
}

export function exampleGroup(extra: Partial<GroupDetail> = {}): GroupDetail {
  return {
    id: 'g1', title: '홍성 예제', summary: '', body: '', cover_path: null, status: 'active', sort_order: 1,
    road_profile: 'national', created_at: '2026-12-01T00:00:00Z', updated_at: '2026-12-01T00:00:00Z',
    spots: exampleSpots(),
    // 9→8→7→6-1→(6-2,5)→4: 묶음 안 6-2→5는 구간이 아니다
    route_legs: [leg('s9', 's8'), leg('s8', 's7'), leg('s7', 's61'), leg('s61', 's62'), leg('s5', 's4')],
    ...extra,
  }
}
