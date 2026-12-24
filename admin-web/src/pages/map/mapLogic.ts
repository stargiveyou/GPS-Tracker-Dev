// 지도 화면의 순수 계산 (카카오맵 없이 테스트한다). 반경·투어 구역 숫자는 lib(rules.json)에서만 온다.
import type { RoadProfile, Spot, Status } from '@/api'
import {
  effectiveEnterRadius, effectiveExitRadius, isTourZoneTooLarge, rules, tourZone, type TourZone,
} from '@/lib'

export const STATUSES: readonly Status[] = ['active', 'draft', 'inactive']

export type StatusFilter = Record<Status, boolean>

export const ALL_STATUSES: StatusFilter = { draft: true, active: true, inactive: true }

export function filterByStatus<S extends Pick<Spot, 'status'>>(spots: readonly S[], filter: StatusFilter): S[] {
  return spots.filter((s) => filter[s.status])
}

export interface SpotRadii {
  enter: number
  exit: number
  /** enter_radius가 비어 있어 코스 도로 유형 프리셋을 쓴다 */
  enterIsPreset: boolean
  exitIsDefault: boolean
}

/** 앱 판정과 같은 실효 반경 (정지 기준) */
export function spotRadii(spot: Pick<Spot, 'enter_radius' | 'exit_radius'>, profile: RoadProfile): SpotRadii {
  return {
    enter: effectiveEnterRadius(spot, profile),
    exit: effectiveExitRadius(spot, profile),
    enterIsPreset: spot.enter_radius == null,
    exitIsDefault: spot.exit_radius == null,
  }
}

export interface CourseZone {
  zone: TourZone | null
  tooLarge: boolean
  /** 경고 기준 반경(m) */
  limit: number
}

/** 공개(active) 지점으로 만든 투어 구역 (앱의 OS 지오펜스 하나) */
export function courseTourZone(spots: readonly Pick<Spot, 'status' | 'lat' | 'lng'>[]): CourseZone {
  const zone = tourZone(spots.filter((s) => s.status === 'active').map((s) => ({ lat: s.lat, lng: s.lng })))
  return { zone, tooLarge: isTourZoneTooLarge(zone), limit: rules.admin_warnings.tour_zone_max_radius_m }
}
