// 지점 화면 테스트용 예제 데이터 (docs/plan.md 홍성 예제 코스 일부)
import type { GroupDetail, SpotWithImages } from '../../api/types'

const T = '2026-12-13T03:00:00.000Z'

export function spot(p: Partial<SpotWithImages> & Pick<SpotWithImages, 'id' | 'code' | 'lat' | 'lng'>): SpotWithImages {
  return {
    group_id: 'g1', sort_order: 1, name: `${p.code}번 지점`, summary: '', body: '',
    enter_radius: null, exit_radius: null, cluster_key: null, status: 'active',
    created_at: T, updated_at: T, images: [],
    ...p,
  }
}

export function makeGroup(): GroupDetail {
  return {
    id: 'g1', title: '홍성 예제', summary: '', body: '', cover_path: null, status: 'draft', sort_order: 1,
    road_profile: 'national', created_at: T, updated_at: T, route_legs: [],
    spots: [
      spot({ id: 's4', code: '4', name: '사거리', lat: 36.517937, lng: 126.597047, sort_order: 1 }),
      spot({ id: 's7', code: '7', name: '정자', lat: 36.516687, lng: 126.598641, sort_order: 2, enter_radius: 80 }),
      spot({ id: 's5', code: '5', name: '북쪽 쉼터', lat: 36.525562, lng: 126.595203, sort_order: 3, cluster_key: 'north' }),
      spot({ id: 's8', code: '8', name: '작성 중 지점', lat: 36.515538, lng: 126.603516, sort_order: 4, status: 'draft', exit_radius: 200, enter_radius: 100 }),
      spot({
        id: 's9', code: '9', name: '해제된 지점', lat: 36.515313, lng: 126.593953, sort_order: 5, status: 'inactive',
        images: [{ id: 'i1', spot_id: 's9', path: 'spots/s9/a.jpg', caption: '', sort_order: 1, width: 1600, height: 1200, bytes: 200000, created_at: T }],
      }),
    ],
  }
}
