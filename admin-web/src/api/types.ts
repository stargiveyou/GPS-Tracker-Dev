// API 응답 타입. server/src/app.mjs와 server/db/migrations/001_init.sql의 실제 행 모양을 따른다.
// 시각은 ISO 문자열, bigserial(id)은 pg가 문자열로 돌려준다.
import type { RoadProfile } from '../lib/rules'

export type { RoadProfile }
export type Status = 'draft' | 'active' | 'inactive'
export type LegStatus = 'ok' | 'needs_check'

/** groups 행 */
export interface Group {
  id: string
  title: string
  summary: string
  body: string
  cover_path: string | null
  status: Status
  sort_order: number
  road_profile: RoadProfile
  created_at: string
  updated_at: string
}

/** GET /api/admin/groups 의 한 줄 */
export interface GroupListItem extends Group {
  active_spots: number
  total_spots: number
}

/** spot_images 행 */
export interface SpotImage {
  id: string
  spot_id: string
  path: string
  caption: string
  sort_order: number
  width: number | null
  height: number | null
  bytes: number | null
  created_at: string
}

/** spots 행 */
export interface Spot {
  id: string
  group_id: string
  sort_order: number
  code: string
  name: string
  summary: string
  body: string
  lat: number
  lng: number
  enter_radius: number | null
  exit_radius: number | null
  cluster_key: string | null
  status: Status
  created_at: string
  updated_at: string
}

/** GET /api/admin/spots/:id, GET /api/admin/groups/:id 의 spots[] */
export interface SpotWithImages extends Spot {
  images: SpotImage[]
}

/** route_legs (관리자 응답). path는 [[lng, lat], ...], 실패하면 [] */
export interface RouteLeg {
  from_spot: string
  to_spot: string
  distance_m: number | null
  duration_s: number | null
  status: LegStatus
  computed_at: string
  path: [number, number][]
}

/** GET /api/admin/groups/:id */
export interface GroupDetail extends Group {
  spots: SpotWithImages[]
  route_legs: RouteLeg[]
}

/** spot_changes 행 (GET /api/admin/changes) */
export interface Change {
  id: string
  entity: 'group' | 'spot' | 'image'
  entity_id: string
  group_id: string | null
  action: 'insert' | 'update' | 'delete'
  /** 바뀌기 전 행 전체 (insert면 null) */
  before: Record<string, unknown> | null
  /** 바뀐 뒤 행 전체 (delete면 null) */
  after: Record<string, unknown> | null
  actor: string | null
  at: string
}

export interface Me {
  email: string
}

export interface Settings {
  min_app_version: string
}

export interface RecomputeResult {
  computed: number
  skipped: number
  needs_check: number
  removed: number
}

export interface ResolveLinkResult {
  final_url: string
  lat?: number
  lng?: number
  plus_code?: string
}

export interface Ok {
  ok: true
}

// ---- 요청 본문 ---------------------------------------------------------------

export interface GroupCreate {
  title: string
  summary?: string
  body?: string
  road_profile?: RoadProfile
}

export type GroupPatch = Partial<Pick<Group, 'title' | 'summary' | 'body' | 'road_profile' | 'status'>>

export interface SpotCreate {
  code: string
  name: string
  lat: number
  lng: number
  summary?: string
  body?: string
  enter_radius?: number | null
  exit_radius?: number | null
  cluster_key?: string | null
}

export type SpotPatch = Partial<Pick<Spot,
  'code' | 'name' | 'summary' | 'body' | 'lat' | 'lng' | 'enter_radius' | 'exit_radius' | 'cluster_key' | 'status'>>

/**
 * 서버가 사진을 목표 크기(rules.json admin_warnings.upload_target_kb) 안으로 못 맞췄을 때
 * 업로드 성공 응답에 붙는다 (contracts/api.md '사진 크기 맞추기'). 목표 안이면 없다.
 */
export interface SizeWarning {
  /** 저장된 크기 */
  bytes: number
  /** 목표 크기 */
  target_bytes: number
}

/** 사진 업로드 응답 (POST spots/:id/images, POST groups/:id/cover) */
export type Uploaded<T> = T & { size_warning?: SizeWarning }

export type ImagePatch = Partial<Pick<SpotImage, 'caption' | 'sort_order'>>

// ---- 공개 API (앱용, 관리자 웹에서는 앱 미리보기 확인에만 쓸 수 있다) -----------------

export interface VersionInfo {
  version: number
  min_app_version: string
}

export interface BundleSpot {
  id: string
  code: string
  name: string
  summary: string
  body: string
  lat: number
  lng: number
  enter_radius: number | null
  exit_radius: number | null
  cluster_key: string | null
  sort_order: number
  images: { path: string; caption: string; width: number | null; height: number | null }[]
}

export interface BundleGroup {
  id: string
  title: string
  summary: string
  body: string
  cover_path: string | null
  sort_order: number
  road_profile: RoadProfile
  spots: BundleSpot[]
  route_legs: { from_spot: string; to_spot: string; path: [number, number][]; distance_m: number | null; duration_s: number | null; status: LegStatus }[]
}

export interface Bundle extends VersionInfo {
  groups: BundleGroup[]
}
