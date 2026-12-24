// contracts/rules.json 접근 헬퍼. 판정·검증 숫자는 여기서만 읽는다 (코드에 숫자를 박지 않는다).
import rulesJson from '@contracts/rules.json'
import { haversine, type LatLng } from './geo'

export type RoadProfile = 'city' | 'national' | 'highway'

export interface RoadProfilePreset {
  label: string
  enter_radius_m: number
  speed_factor_s: number
  accuracy_cut_m: number
}

export interface Rules {
  road_profiles: Record<RoadProfile, RoadProfilePreset>
  default_road_profile: RoadProfile
  exit_radius_ratio: number
  enter_confirm_count: number
  renotify_wait_s: number
  driving_speed_kmh: number
  signal_gap_s: number
  signal_gap_skip_count: number
  enter_radius_range_m: { min: number; max: number }
  tour_zone_margin_m: number
  admin_warnings: {
    tour_zone_max_radius_m: number
    summary_max_chars: number
    upload_target_kb: number
  }
}

export const rules: Rules = rulesJson as unknown as Rules

/** 도로 유형 목록 (선택 상자용). 순서: city, national, highway */
export const ROAD_PROFILES = Object.keys(rules.road_profiles) as RoadProfile[]

export function roadProfile(profile: RoadProfile | null | undefined): RoadProfilePreset {
  return rules.road_profiles[profile ?? rules.default_road_profile] ?? rules.road_profiles[rules.default_road_profile]
}

export function roadProfileLabel(profile: RoadProfile | null | undefined): string {
  return roadProfile(profile).label
}

/** 코스 프리셋 진입 반경(m) */
export function presetEnterRadius(profile: RoadProfile | null | undefined): number {
  return roadProfile(profile).enter_radius_m
}

/**
 * 관리자 화면에서 보여 줄 실효 진입 반경(m). 정지 상태 기준이라 속도 항은 뺀다.
 * 진입 = 지점.enter_radius ?? 프리셋 반경
 */
export function effectiveEnterRadius(
  spot: { enter_radius?: number | null },
  profile: RoadProfile | null | undefined,
): number {
  return spot.enter_radius ?? presetEnterRadius(profile)
}

/** 실효 이탈 반경(m) = 지점.exit_radius ?? 실효 진입 반경 × exit_radius_ratio */
export function effectiveExitRadius(
  spot: { enter_radius?: number | null; exit_radius?: number | null },
  profile: RoadProfile | null | undefined,
): number {
  return spot.exit_radius ?? Math.round(effectiveEnterRadius(spot, profile) * rules.exit_radius_ratio)
}

/** 앱 판정과 같은 식: max(진입 반경, 속도(m/s) × 프리셋 계수). 미리보기·설명용 */
export function enterRadiusAtSpeed(
  spot: { enter_radius?: number | null },
  profile: RoadProfile | null | undefined,
  speedMps: number,
): number {
  return Math.max(effectiveEnterRadius(spot, profile), speedMps * roadProfile(profile).speed_factor_s)
}

/** 진입 반경 허용 범위 안인지 */
export function isEnterRadiusInRange(r: number): boolean {
  const { min, max } = rules.enter_radius_range_m
  return Number.isFinite(r) && r >= min && r <= max
}

export interface TourZone {
  center: LatLng
  /** 가장 먼 지점 거리 + margin (m) */
  radius: number
  /** margin을 뺀, 중심에서 가장 먼 지점까지 거리 (m) */
  farthest: number
}

/**
 * 투어 구역 = 지점 범위(경계 상자) 중앙, 반경 = 가장 먼 지점 거리 + tour_zone_margin_m.
 * 지점이 없으면 null.
 */
export function tourZone(points: readonly LatLng[]): TourZone | null {
  if (points.length === 0) return null
  let minLat = Infinity, maxLat = -Infinity, minLng = Infinity, maxLng = -Infinity
  for (const p of points) {
    minLat = Math.min(minLat, p.lat); maxLat = Math.max(maxLat, p.lat)
    minLng = Math.min(minLng, p.lng); maxLng = Math.max(maxLng, p.lng)
  }
  const center = { lat: (minLat + maxLat) / 2, lng: (minLng + maxLng) / 2 }
  const farthest = Math.max(...points.map((p) => haversine(center, p)))
  return { center, radius: farthest + rules.tour_zone_margin_m, farthest }
}

/** 투어 구역 반경이 경고 기준(admin_warnings.tour_zone_max_radius_m)을 넘는지 */
export function isTourZoneTooLarge(zone: TourZone | null): boolean {
  return !!zone && zone.radius > rules.admin_warnings.tour_zone_max_radius_m
}

/** 요약이 알림에서 잘릴 만큼 긴지 */
export function isSummaryTooLong(summary: string): boolean {
  return [...summary].length > rules.admin_warnings.summary_max_chars
}
