// 저장 전 검사 (docs/plan.md '저장 전에 웹이 검사하는 규칙', '코스 순서'). 오류는 저장을 막고, 경고는 확인 후 저장.
// DB 제약이 마지막으로 한 번 더 막는다. 숫자는 rules.json에서 읽는다.
import { distanceToSegment, haversine, isValidLatLng } from './geo'
import {
  effectiveEnterRadius, isEnterRadiusInRange, isSummaryTooLong, isTourZoneTooLarge,
  rules, tourZone, type RoadProfile,
} from './rules'

export interface Issue {
  /** 관련 입력 칸 (code, name, lat, enter_radius ...). 없으면 전체 */
  field?: string
  message: string
}

export interface CheckResult {
  errors: Issue[]
  warnings: Issue[]
}

/** 검사에 필요한 지점 필드 */
export interface SpotLike {
  id?: string
  code: string
  name: string
  summary?: string
  lat: number | null
  lng: number | null
  enter_radius?: number | null
  exit_radius?: number | null
  cluster_key?: string | null
  status?: 'draft' | 'active' | 'inactive'
}

const sameCluster = (a: { cluster_key?: string | null }, b: { cluster_key?: string | null }) =>
  !!a.cluster_key && a.cluster_key === b.cluster_key

/**
 * 지점 편집 저장 전 검사.
 * @param spot 편집 중인 값
 * @param others 같은 코스의 다른 지점(모든 상태, 자기 자신 제외)
 * @param profile 코스 road_profile
 */
export function checkSpot(spot: SpotLike, others: readonly SpotLike[], profile: RoadProfile): CheckResult {
  const errors: Issue[] = []
  const warnings: Issue[] = []
  const { min, max } = rules.enter_radius_range_m
  const exitMax = Math.floor(max * rules.exit_radius_ratio) // contracts/rules.md: 진입 상한 × 비율을 내림 (서버와 같음)

  if (!spot.code.trim()) errors.push({ field: 'code', message: '번호가 필요합니다' })
  if (!spot.name.trim()) errors.push({ field: 'name', message: '이름이 필요합니다' })
  const hasCoords = spot.lat != null && spot.lng != null && isValidLatLng(spot.lat, spot.lng)
  if (!hasCoords) errors.push({ field: 'lat', message: '좌표가 필요합니다' })

  const code = spot.code.trim()
  if (code && others.some((o) => o.id !== spot.id && o.code.trim() === code)) {
    errors.push({ field: 'code', message: `이 코스에 번호 ${code} 지점이 이미 있습니다` })
  }

  if (spot.enter_radius != null && !isEnterRadiusInRange(spot.enter_radius)) {
    errors.push({ field: 'enter_radius', message: `진입 반경은 ${min}~${max}m여야 합니다` })
  }
  const enter = effectiveEnterRadius(spot, profile)
  if (spot.exit_radius != null) {
    if (spot.exit_radius <= enter) errors.push({ field: 'exit_radius', message: `이탈 반경은 진입 반경(${enter}m)보다 커야 합니다` })
    else if (spot.exit_radius > exitMax) errors.push({ field: 'exit_radius', message: `이탈 반경은 ${exitMax}m 이하여야 합니다` })
  }

  if (spot.summary && isSummaryTooLong(spot.summary)) {
    warnings.push({ field: 'summary', message: `요약이 ${rules.admin_warnings.summary_max_chars}자를 넘어 알림에서 잘릴 수 있습니다` })
  }

  if (hasCoords) {
    const here = { lat: spot.lat!, lng: spot.lng! }
    const activeOthers = others.filter((o) => o.id !== spot.id && o.status === 'active' && o.lat != null && o.lng != null)
    for (const o of activeOthers) {
      if (sameCluster(spot, o)) continue
      const d = haversine(here, { lat: o.lat!, lng: o.lng! })
      const sum = enter + effectiveEnterRadius(o, profile)
      if (d < sum) {
        warnings.push({
          field: 'enter_radius',
          message: `${o.code}번과 ${Math.round(d)}m 떨어져 진입 반경이 겹칩니다 (합 ${sum}m). 같은 묶음으로 지정하는 것을 고려하세요`,
        })
      }
    }
    const before = tourZone(activeOthers.map((o) => ({ lat: o.lat!, lng: o.lng! })))
    const after = tourZone([...activeOthers.map((o) => ({ lat: o.lat!, lng: o.lng! })), here])
    if (isTourZoneTooLarge(after) && !isTourZoneTooLarge(before)) {
      warnings.push({
        field: 'lat',
        message: `이 지점 때문에 투어 구역 반경이 ${Math.round(after!.radius / 1000)}km로 ${rules.admin_warnings.tour_zone_max_radius_m / 1000}km를 넘습니다 (배터리 사용 증가)`,
      })
    }
  }
  return { errors, warnings }
}

/** 묶음이 순서상 떨어져 있으면 그 키를 돌려준다 (DB broken_cluster와 같은 규칙) */
export function brokenCluster(ordered: readonly { cluster_key?: string | null }[]): string | null {
  const seen = new Set<string>()
  let prev: string | null | undefined
  for (const s of ordered) {
    const k = s.cluster_key ?? null
    if (k !== null && k !== prev) {
      if (seen.has(k)) return k
      seen.add(k)
    }
    prev = k
  }
  return null
}

/**
 * 코스 순서 저장 전 검사.
 * @param ordered 새 순서의 지점들
 * @param activeSpots 이 코스의 공개 지점 전부
 */
export function checkOrder(
  ordered: readonly (SpotLike & { id: string })[],
  activeSpots: readonly (SpotLike & { id: string })[],
  profile: RoadProfile,
): CheckResult {
  const errors: Issue[] = []
  const warnings: Issue[] = []
  const ids = ordered.map((s) => s.id)
  const activeIds = new Set(activeSpots.map((s) => s.id))
  const missing = activeSpots.filter((s) => !ids.includes(s.id))
  if (missing.length) errors.push({ message: `순서에 빠진 공개 지점이 있습니다: ${missing.map((s) => s.code).join(', ')}` })
  if (new Set(ids).size !== ids.length) errors.push({ message: '같은 지점이 두 번 들어 있습니다' })
  const extra = ordered.filter((s) => !activeIds.has(s.id))
  if (extra.length) errors.push({ message: `공개 지점이 아닌 것이 들어 있습니다: ${extra.map((s) => s.code).join(', ')}` })
  const broken = brokenCluster(ordered)
  if (broken) errors.push({ message: `묶음 "${broken}"의 지점이 순서상 떨어져 있습니다` })

  for (const issue of passByWarnings(ordered, profile)) warnings.push(issue)
  return { errors, warnings }
}

/** 순서상 다음 지점으로 가는 직선이 다른 지점 진입 반경을 지나면 '가는 길에 ○번 내용이 먼저 떠요' */
export function passByWarnings(ordered: readonly SpotLike[], profile: RoadProfile): Issue[] {
  const out: Issue[] = []
  const pts = ordered.filter((s) => s.lat != null && s.lng != null)
  for (let i = 1; i < pts.length; i++) {
    const a = pts[i - 1]
    const b = pts[i]
    if (sameCluster(a, b)) continue
    const A = { lat: a.lat!, lng: a.lng! }
    const B = { lat: b.lat!, lng: b.lng! }
    for (const c of pts) {
      if (c === a || c === b || sameCluster(c, a) || sameCluster(c, b)) continue
      const d = distanceToSegment({ lat: c.lat!, lng: c.lng! }, A, B)
      if (d < effectiveEnterRadius(c, profile)) {
        out.push({ message: `${a.code} → ${b.code} 가는 길에 ${c.code}번 내용이 먼저 떠요` })
      }
    }
  }
  return out
}
