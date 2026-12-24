// 코스 순서 화면의 순수 계산 (끌어서 놓기 결과, 거리 비교). 카카오맵·dnd-kit 없이 테스트한다.
import { formatDistance, pathLength, type LatLng } from '@/lib'

/** 목록에서 activeId 항목을 overId 자리로 옮긴 새 배열 (dnd-kit onDragEnd 결과). 못 찾으면 그대로 */
export function moveId(ids: readonly string[], activeId: string, overId: string | null | undefined): string[] {
  const from = ids.indexOf(activeId)
  const to = overId == null ? -1 : ids.indexOf(overId)
  if (from < 0 || to < 0 || from === to) return [...ids]
  const next = [...ids]
  const [item] = next.splice(from, 1)
  next.splice(to, 0, item)
  return next
}

/** id를 delta칸 옮긴다 (위·아래 버튼). 끝을 넘으면 그대로 */
export function moveBy(ids: readonly string[], id: string, delta: number): string[] {
  const from = ids.indexOf(id)
  const to = from + delta
  if (from < 0 || to < 0 || to >= ids.length) return [...ids]
  return moveId(ids, id, ids[to])
}

/** id 순서대로 지점을 고른다 (없는 id는 건너뜀) */
export function pickInOrder<S extends { id: string }>(ids: readonly string[], spots: readonly S[]): S[] {
  const byId = new Map(spots.map((s) => [s.id, s]))
  return ids.map((id) => byId.get(id)).filter((s): s is S => !!s)
}

export const sameOrder = (a: readonly string[], b: readonly string[]) =>
  a.length === b.length && a.every((id, i) => id === b[i])

export interface DistanceCompare {
  /** 지금 순서의 직선 합(m) */
  current: number
  /** 저장된 순서의 직선 합(m) */
  saved: number
  /** current - saved (m). 양수면 길어짐 */
  diff: number
}

/** 순서대로 이은 직선 거리 합을 저장된 순서와 비교 */
export function compareDistance(current: readonly LatLng[], saved: readonly LatLng[]): DistanceCompare {
  const c = pathLength(current)
  const s = pathLength(saved)
  return { current: c, saved: s, diff: c - s }
}

/** 차이 표시: '+120m', '−1.2km', '±0m' (1m 미만은 같음으로 본다) */
export function formatDiff(diff: number): string {
  if (Math.round(Math.abs(diff)) === 0) return '±0m'
  return `${diff > 0 ? '+' : '−'}${formatDistance(Math.abs(diff))}`
}

/** 공개 지점을 sort_order 순으로 (서버 응답은 이미 정렬돼 있지만 낙관적 갱신 뒤에도 맞게 다시 정렬) */
export function activeInOrder<S extends { status: string; sort_order: number }>(spots: readonly S[]): S[] {
  return spots.filter((s) => s.status === 'active').sort((a, b) => a.sort_order - b.sort_order)
}

/** 저장 성공 직후 화면 값에 새 순서를 반영한다 (서버 set_spot_order와 같이 1부터) */
export function applyOrder<S extends { id: string; sort_order: number }>(spots: readonly S[], ids: readonly string[]): S[] {
  const pos = new Map(ids.map((id, i) => [id, i + 1]))
  return spots.map((s) => (pos.has(s.id) ? { ...s, sort_order: pos.get(s.id)! } : s))
}

/**
 * 저장 뒤 경로를 다시 불러오는 간격과 횟수. 서버는 순서 저장 뒤 2초 안에 경로 계산을 시작하므로(contracts/api.md)
 * 조금 기다렸다가 불러오고, 구간이 다 채워지지 않았으면 몇 번 더 본다. 판정 상수가 아니라 화면 갱신 타이밍이다.
 */
export const ROUTE_REFRESH = { delayMs: 2500, maxTries: 4 } as const
