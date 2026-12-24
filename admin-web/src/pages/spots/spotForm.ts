// 지점 편집 폼 값 ↔ API 값 변환, 바뀐 필드 계산, 서버 오류 → 입력 칸 연결. 화면 없이 테스트할 수 있는 순수 함수만 둔다.
import type { RoadProfile, Spot, SpotCreate, SpotImage, SpotPatch, Status } from '../../api/types'
import type { CheckResult, Issue, SpotLike } from '../../lib/checks'
import { round6, isValidLatLng, type LatLng } from '../../lib/geo'
import { effectiveEnterRadius, tourZone } from '../../lib/rules'

/** 입력 칸 그대로의 값 (숫자 칸도 글자로 들고 있다가 저장할 때 바꾼다) */
export interface SpotForm {
  code: string
  name: string
  summary: string
  body: string
  lat: string
  lng: string
  enter_radius: string
  exit_radius: string
  cluster_key: string
  status: Status
}

/** API로 보낼 모양으로 바꾼 값. 숫자 칸이 비면 null, 숫자가 아니면 NaN */
export interface SpotValues {
  code: string
  name: string
  summary: string
  body: string
  lat: number | null
  lng: number | null
  enter_radius: number | null
  exit_radius: number | null
  cluster_key: string | null
  status: Status
}

export type FormField = keyof SpotForm

export const EMPTY_FORM: SpotForm = {
  code: '', name: '', summary: '', body: '', lat: '', lng: '',
  enter_radius: '', exit_radius: '', cluster_key: '', status: 'draft',
}

/** 좌표 표시: 소수 6자리 (DB 저장 정밀도) */
export function formatCoord(v: number): string {
  return round6(v).toFixed(6)
}

export function spotToForm(spot: Spot): SpotForm {
  return {
    code: spot.code,
    name: spot.name,
    summary: spot.summary ?? '',
    body: spot.body ?? '',
    lat: formatCoord(spot.lat),
    lng: formatCoord(spot.lng),
    enter_radius: spot.enter_radius == null ? '' : String(spot.enter_radius),
    exit_radius: spot.exit_radius == null ? '' : String(spot.exit_radius),
    cluster_key: spot.cluster_key ?? '',
    status: spot.status,
  }
}

/** 빈 칸 → null, 숫자가 아니면 NaN */
export function parseOptionalNumber(s: string): number | null {
  const t = s.trim()
  if (!t) return null
  const n = Number(t)
  return Number.isFinite(n) ? n : NaN
}

export function formToValues(f: SpotForm): SpotValues {
  const lat = parseOptionalNumber(f.lat)
  const lng = parseOptionalNumber(f.lng)
  const enter = parseOptionalNumber(f.enter_radius)
  const exit = parseOptionalNumber(f.exit_radius)
  return {
    code: f.code.trim(),
    name: f.name.trim(),
    summary: f.summary,
    body: f.body,
    lat: lat == null || Number.isNaN(lat) ? lat : round6(lat),
    lng: lng == null || Number.isNaN(lng) ? lng : round6(lng),
    enter_radius: enter == null || Number.isNaN(enter) ? enter : Math.round(enter),
    exit_radius: exit == null || Number.isNaN(exit) ? exit : Math.round(exit),
    cluster_key: f.cluster_key.trim() || null,
    status: f.status,
  }
}

/** 좌표가 둘 다 있고 범위 안이면 그 좌표 */
export function valuesLatLng(v: { lat: number | null; lng: number | null }): LatLng | null {
  return v.lat != null && v.lng != null && isValidLatLng(v.lat, v.lng) ? { lat: v.lat, lng: v.lng } : null
}

/** lib/checks 가 보지 않는 '숫자가 아님' 오류 */
export function formatErrors(v: SpotValues): Issue[] {
  const out: Issue[] = []
  if (Number.isNaN(v.lat) || Number.isNaN(v.lng)) out.push({ field: 'lat', message: '위도·경도는 숫자로 넣어 주세요' })
  if (Number.isNaN(v.enter_radius)) out.push({ field: 'enter_radius', message: '진입 반경은 숫자(m)로 넣거나 비워 두세요' })
  if (Number.isNaN(v.exit_radius)) out.push({ field: 'exit_radius', message: '이탈 반경은 숫자(m)로 넣거나 비워 두세요' })
  return out
}

/** checkSpot에 넘길 모양. NaN은 null로 (형식 오류는 formatErrors가 따로 낸다) */
export function valuesToSpotLike(v: SpotValues, id?: string): SpotLike {
  const nn = (x: number | null) => (x == null || Number.isNaN(x) ? null : x)
  return {
    id,
    code: v.code,
    name: v.name,
    summary: v.summary,
    lat: nn(v.lat),
    lng: nn(v.lng),
    enter_radius: nn(v.enter_radius),
    exit_radius: nn(v.exit_radius),
    cluster_key: v.cluster_key,
    status: v.status,
  }
}

/** 저장 전 검사 = 형식 오류 + lib/checks.checkSpot 결과 */
export function mergeChecks(format: Issue[], check: CheckResult): CheckResult {
  const errors = [...format]
  for (const e of check.errors) {
    // 형식 오류와 같은 칸의 범위·필수 오류는 겹쳐 보이지 않게 뺀다
    if (format.some((f) => f.field === e.field)) continue
    errors.push(e)
  }
  return { errors, warnings: check.warnings }
}

/** 새 지점 요청 본문. 빈 반경과 묶음은 null로 보낸다 (프리셋 사용) */
export function valuesToCreate(v: SpotValues): SpotCreate {
  return {
    code: v.code,
    name: v.name,
    lat: v.lat!,
    lng: v.lng!,
    summary: v.summary,
    body: v.body,
    enter_radius: v.enter_radius,
    exit_radius: v.exit_radius,
    cluster_key: v.cluster_key,
  }
}

const PATCH_KEYS = ['code', 'name', 'summary', 'body', 'lat', 'lng', 'enter_radius', 'exit_radius', 'cluster_key', 'status'] as const

/** 기존 지점과 비교해 바뀐 필드만 (PATCH 본문). 좌표는 소수 6자리로 비교 */
export function diffPatch(orig: Spot, v: SpotValues): SpotPatch {
  const before: SpotValues = {
    code: orig.code,
    name: orig.name,
    summary: orig.summary ?? '',
    body: orig.body ?? '',
    lat: round6(orig.lat),
    lng: round6(orig.lng),
    enter_radius: orig.enter_radius,
    exit_radius: orig.exit_radius,
    cluster_key: orig.cluster_key,
    status: orig.status,
  }
  const patch: Record<string, unknown> = {}
  for (const k of PATCH_KEYS) {
    if (!Object.is(before[k], v[k])) patch[k] = v[k]
  }
  return patch as SpotPatch
}

/** 서버 제약 이름 → 입력 칸 */
const CONSTRAINT_FIELD: Record<string, FormField> = {
  spots_code_uniq: 'code',
  spots_exit_gt_enter: 'exit_radius',
  spots_enter_radius_check: 'enter_radius',
  spots_exit_radius_check: 'exit_radius',
}

/** 서버 오류(field 또는 constraint)를 보여 줄 입력 칸. 모르는 칸이면 null */
export function serverErrorField(field?: string, constraint?: string): FormField | null {
  if (field && field in EMPTY_FORM) return field === 'lng' ? 'lat' : (field as FormField)
  if (constraint && CONSTRAINT_FIELD[constraint]) return CONSTRAINT_FIELD[constraint]
  return null
}

/** 입력 칸별 오류 문장 (검사 오류 + 서버 오류). lng 오류는 좌표(lat) 칸에 모은다 */
export function fieldErrorMap(issues: Issue[]): Partial<Record<FormField, string>> {
  const out: Partial<Record<FormField, string>> = {}
  for (const i of issues) {
    if (!i.field) continue
    const f = (i.field === 'lng' ? 'lat' : i.field) as FormField
    out[f] = out[f] ? `${out[f]} / ${i.message}` : i.message
  }
  return out
}

/** 같은 코스에서 쓰는 묶음 값 (중복 없이, 가나다순) */
export function clusterSuggestions(spots: readonly { cluster_key: string | null }[]): string[] {
  const set = new Set<string>()
  for (const s of spots) if (s.cluster_key) set.add(s.cluster_key)
  return [...set].sort((a, b) => a.localeCompare(b, 'ko'))
}

/**
 * 짧은 Plus Code 기준점: 코스 공개 지점의 투어 구역 중심, 공개 지점이 없으면 첫 지점 좌표,
 * 그것도 없으면 지금 입력한 좌표.
 */
export function plusCodeReference(groupSpots: readonly Spot[], current?: LatLng | null): LatLng | null {
  const active = groupSpots.filter((s) => s.status === 'active')
  const zone = tourZone(active.map((s) => ({ lat: s.lat, lng: s.lng })))
  if (zone) return zone.center
  if (groupSpots.length) return { lat: groupSpots[0].lat, lng: groupSpots[0].lng }
  return current ?? null
}

/**
 * 투어 구역(지도 표시용): 다른 공개 지점 + 이 지점(공개 상태로 저장하려는 경우, 지금 좌표).
 */
export function editingTourZone(others: readonly Spot[], self: { status: Status; pos: LatLng | null }) {
  const pts = others.filter((s) => s.status === 'active').map((s) => ({ lat: s.lat, lng: s.lng }))
  if (self.status === 'active' && self.pos) pts.push(self.pos)
  return tourZone(pts)
}

/** 반경 표시: null이면 '프리셋 120m', 아니면 '100m' */
export function enterRadiusLabel(spot: { enter_radius: number | null }, profile: RoadProfile): string {
  const r = effectiveEnterRadius(spot, profile)
  return spot.enter_radius == null ? `프리셋 ${r}m` : `${r}m`
}

/**
 * 사진 하나를 from → to 자리로 옮긴 새 목록과, sort_order가 바뀌는 사진들(1부터 다시 매김).
 */
export function reorderImages(images: readonly SpotImage[], from: number, to: number): {
  list: SpotImage[]
  changes: { id: string; sort_order: number }[]
} {
  const list = [...images]
  if (from < 0 || from >= list.length || to < 0 || to >= list.length || from === to) {
    return { list, changes: [] }
  }
  const [moved] = list.splice(from, 1)
  list.splice(to, 0, moved)
  const changes: { id: string; sort_order: number }[] = []
  const renumbered = list.map((img, i) => {
    const order = i + 1
    if (img.sort_order !== order) changes.push({ id: img.id, sort_order: order })
    return img.sort_order === order ? img : { ...img, sort_order: order }
  })
  return { list: renumbered, changes }
}
