// 코스 편집 폼 값과 '바뀐 필드만' PATCH 본문 (순수 함수)
import type { Group, GroupListItem, GroupPatch, RoadProfile, SpotWithImages, Status } from '../../api/types'
import { effectiveEnterRadius, effectiveExitRadius, roadProfile, roadProfileLabel } from '../../lib/rules'

export interface GroupForm {
  title: string
  summary: string
  body: string
  road_profile: RoadProfile
}

export const FORM_FIELDS = ['title', 'summary', 'body', 'road_profile'] as const

export function formFromGroup(g: Pick<Group, (typeof FORM_FIELDS)[number]>): GroupForm {
  return { title: g.title, summary: g.summary ?? '', body: g.body ?? '', road_profile: g.road_profile }
}

/** 저장된 코스와 폼을 비교해 바뀐 필드만 담는다. 제목은 앞뒤 공백을 빼고 비교한다 (서버도 자른다) */
export function groupPatch(base: Pick<Group, (typeof FORM_FIELDS)[number]>, form: GroupForm): GroupPatch {
  const patch: GroupPatch = {}
  const title = form.title.trim()
  if (title !== base.title) patch.title = title
  if (form.summary !== (base.summary ?? '')) patch.summary = form.summary
  if (form.body !== (base.body ?? '')) patch.body = form.body
  if (form.road_profile !== base.road_profile) patch.road_profile = form.road_profile
  return patch
}

export interface SpotCounts {
  total: number
  active: number
  draft: number
  inactive: number
  /** 반경을 비워 둬 코스 도로 유형 프리셋을 쓰는 지점 수 */
  presetRadius: number
}

export function countSpots(spots: readonly Pick<SpotWithImages, 'status' | 'enter_radius'>[]): SpotCounts {
  const by = (s: Status) => spots.filter((x) => x.status === s).length
  return {
    total: spots.length,
    active: by('active'),
    draft: by('draft'),
    inactive: by('inactive'),
    presetRadius: spots.filter((x) => x.enter_radius == null).length,
  }
}

/** 지금 상태에서 누를 수 있는 공개 상태 버튼 */
export function statusActions(status: Status): { to: Status; label: string; danger?: boolean }[] {
  if (status === 'draft') return [{ to: 'active', label: '공개' }]
  if (status === 'active') return [{ to: 'inactive', label: '해제', danger: true }]
  return [{ to: 'active', label: '다시 공개' }]
}

/** 저장 안 한 순서(order)를 지금 목록에 맞춘다: 없어진 코스는 빼고 새 코스는 뒤에 붙인다 */
export function applyOrder(items: readonly GroupListItem[], order: readonly string[] | null): GroupListItem[] {
  if (!order) return [...items]
  const byId = new Map(items.map((g) => [g.id, g]))
  const out = order.map((id) => byId.get(id)).filter((g): g is GroupListItem => !!g)
  const seen = new Set(out.map((g) => g.id))
  return [...out, ...items.filter((g) => !seen.has(g.id))]
}

/** 도로 유형 설명: '기본 진입 반경 120m · 이탈 180m · 속도 계수 8초' (숫자는 rules.json) */
export function roadProfileHint(p: RoadProfile): string {
  const preset = roadProfile(p)
  return `기본 진입 반경 ${preset.enter_radius_m}m · 이탈 ${effectiveExitRadius({}, p)}m · 속도 계수 ${preset.speed_factor_s}초`
}

/** 도로 유형을 바꾸면 이탈 반경이 새 진입 반경보다 크지 않게 되는 지점 */
export interface ExitRadiusConflict {
  id: string
  code: string
  name: string
  /** 지점에 지정된 이탈 반경(m) */
  exit: number
  /** 새 도로 유형 프리셋으로 계산한 진입 반경(m) */
  enter: number
}

/**
 * 진입 반경을 비워(프리셋 사용) 두고 이탈 반경만 지정한 지점은 도로 유형을 바꾸면
 * 진입 반경이 이탈 반경 이상이 될 수 있다 (앱이 들어가자마자 나간 것으로 판정).
 * 그런 지점을 sort_order 순으로 돌려준다. 계산은 lib/rules의 실효 반경, 숫자는 rules.json.
 */
export function exitRadiusConflicts(
  spots: readonly Pick<SpotWithImages, 'id' | 'code' | 'name' | 'enter_radius' | 'exit_radius'>[],
  profile: RoadProfile,
): ExitRadiusConflict[] {
  return spots
    .filter((s) => s.enter_radius == null && s.exit_radius != null)
    .map((s) => ({
      id: s.id, code: s.code, name: s.name,
      exit: effectiveExitRadius(s, profile),
      enter: effectiveEnterRadius(s, profile),
    }))
    .filter((c) => c.exit <= c.enter)
}

/** 저장을 막을 때 보여 줄 문구 */
export function exitRadiusConflictMessage(profile: RoadProfile, conflicts: readonly ExitRadiusConflict[]): string {
  const list = conflicts.map((c) => `${c.code}번 (이탈 ${c.exit}m ≤ 진입 ${c.enter}m)`).join(', ')
  return `도로 유형을 '${roadProfileLabel(profile)}'(으)로 바꾸면 진입 반경을 비워 둔 지점의 이탈 반경이 진입 반경보다 커야 하는 조건을 어깁니다: ${list}. 지점 편집에서 이탈 반경을 늘리거나 비운 뒤 저장하세요.`
}
