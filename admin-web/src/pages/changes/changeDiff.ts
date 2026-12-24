// 변경 이력 한 줄을 사람이 읽을 수 있게 풀고, '이전 값으로 되돌리기' PATCH 본문을 만든다 (순수 함수).
import type { Change, GroupPatch, SpotPatch } from '../../api/types'
import { STATUS_LABEL, formatDateTime } from '../../lib/format'
import { roadProfileLabel, type RoadProfile } from '../../lib/rules'

/** 서버가 PATCH로 받는 필드 (server/src/validate.mjs groupSchema·spotSchema, contracts/api.md) */
export const EDITABLE_FIELDS = {
  group: ['title', 'summary', 'body', 'road_profile', 'status'],
  spot: ['code', 'name', 'summary', 'body', 'lat', 'lng', 'enter_radius', 'exit_radius', 'cluster_key', 'status'],
} as const

/** 변경 비교에서 뺄 필드 (고칠 때마다 바뀌는 자동 값) */
const IGNORED_FIELDS = new Set(['updated_at'])

export const FIELD_LABEL: Record<string, string> = {
  id: 'id',
  title: '제목',
  summary: '한 줄 설명',
  body: '본문',
  road_profile: '도로 유형',
  status: '상태',
  cover_path: '대표 사진',
  sort_order: '순서',
  code: '번호',
  name: '이름',
  lat: '위도',
  lng: '경도',
  enter_radius: '진입 반경',
  exit_radius: '이탈 반경',
  cluster_key: '묶음',
  group_id: '코스',
  spot_id: '지점',
  path: '사진 파일',
  caption: '캡션',
  width: '가로',
  height: '세로',
  bytes: '파일 크기',
  created_at: '만든 시각',
  updated_at: '고친 시각',
}

export const ACTION_LABEL: Record<Change['action'], string> = { insert: '추가', update: '수정', delete: '삭제' }
export const ENTITY_LABEL: Record<Change['entity'], string> = { group: '코스', spot: '지점', image: '사진' }

export function fieldLabel(key: string): string {
  return FIELD_LABEL[key] ?? key
}

function same(a: unknown, b: unknown): boolean {
  return JSON.stringify(a ?? null) === JSON.stringify(b ?? null)
}

/** before/after 중 값이 다른 필드 (updated_at 제외). 추가·삭제면 남아 있는 쪽의 모든 필드 */
export function changedFields(c: Pick<Change, 'before' | 'after'>): string[] {
  const before = c.before ?? {}
  const after = c.after ?? {}
  const keys = new Set([...Object.keys(before), ...Object.keys(after)])
  return [...keys].filter((k) => !IGNORED_FIELDS.has(k) && (!c.before || !c.after || !same(before[k], after[k])))
}

/** 표에 보여 줄 값 */
export function formatValue(key: string, value: unknown): string {
  if (value === undefined || value === null) return '(없음)'
  if (value === '') return '(빈 값)'
  if (key === 'status' && typeof value === 'string') return STATUS_LABEL[value as keyof typeof STATUS_LABEL] ?? value
  if (key === 'road_profile' && typeof value === 'string') return roadProfileLabel(value as RoadProfile)
  if ((key === 'created_at' || key === 'updated_at') && typeof value === 'string') return formatDateTime(value)
  if (key.endsWith('_radius') && typeof value === 'number') return `${value}m`
  if (typeof value === 'string') return value
  return JSON.stringify(value)
}

/** 대상 이름: 코스 "제목", 지점 6-2 이름, 사진 (캡션) */
export function describeTarget(c: Pick<Change, 'entity' | 'before' | 'after'>): string {
  const row = (c.after ?? c.before ?? {}) as Record<string, unknown>
  const s = (k: string) => (typeof row[k] === 'string' ? (row[k] as string) : '')
  if (c.entity === 'group') return `코스 "${s('title') || '(제목 없음)'}"`
  if (c.entity === 'spot') return `지점 ${[s('code'), s('name')].filter(Boolean).join(' ') || '(이름 없음)'}`
  return `사진${s('caption') ? ` (${s('caption')})` : ''}`
}

/** 동작 설명: '수정: 제목, 본문', '상태 변경: 공개 → 해제', '추가', '삭제' */
export function describeAction(c: Change): string {
  if (c.action !== 'update') return ACTION_LABEL[c.action]
  const fields = changedFields(c)
  if (fields.length === 1 && fields[0] === 'status') {
    return `상태 변경: ${formatValue('status', c.before?.status)} → ${formatValue('status', c.after?.status)}`
  }
  return fields.length ? `수정: ${fields.map(fieldLabel).join(', ')}` : '수정'
}

export type RevertPlan =
  | { ok: true; entity: 'group' | 'spot'; id: string; patch: GroupPatch | SpotPatch; fields: string[]; skipped: string[] }
  | { ok: false; reason: string }

/**
 * '이전 값으로 되돌리기' 계획. 이 기록에서 바뀐 필드 중 서버가 받는 필드만 before 값으로 PATCH 한다.
 * deletedIds: 지금 없는 대상(삭제 기록이 있거나 코스 목록에 없는 것)의 id.
 */
export function planRevert(c: Change, deletedIds: ReadonlySet<string> = new Set()): RevertPlan {
  if (c.entity === 'image') {
    return { ok: false, reason: '사진 변경은 되돌릴 수 없습니다. 지점 편집 화면에서 사진을 다시 올리거나 고쳐 주세요' }
  }
  if (c.action === 'delete') return { ok: false, reason: '삭제된 대상은 되돌릴 수 없습니다' }
  if (c.action === 'insert' || !c.before) return { ok: false, reason: '새로 만든 기록이라 되돌릴 이전 값이 없습니다' }
  if (deletedIds.has(c.entity_id) || (c.entity === 'spot' && c.group_id && deletedIds.has(c.group_id))) {
    return { ok: false, reason: '대상이 삭제되어 되돌릴 수 없습니다' }
  }
  const editable = EDITABLE_FIELDS[c.entity] as readonly string[]
  const changed = changedFields(c)
  const fields = changed.filter((k) => editable.includes(k))
  const skipped = changed.filter((k) => !editable.includes(k))
  if (fields.length === 0) {
    if (skipped.includes('cover_path')) return { ok: false, reason: '대표 사진 변경은 되돌릴 수 없습니다. 코스 편집에서 사진을 다시 올려 주세요' }
    if (skipped.includes('sort_order')) {
      return {
        ok: false,
        reason: c.entity === 'group'
          ? '앱 홈 순서 변경은 코스 목록에서 다시 정해 주세요'
          : '코스 순서 변경은 코스 순서 화면에서 다시 정해 주세요',
      }
    }
    return { ok: false, reason: '되돌릴 수 있는 필드가 없습니다' }
  }
  const patch = Object.fromEntries(fields.map((k) => [k, c.before![k] ?? null]))
  return { ok: true, entity: c.entity, id: c.entity_id, patch, fields, skipped }
}

/** 지금 없는 대상 id: 이력에 삭제 기록이 있는 대상 + (코스 목록을 불러왔으면) 목록에 없는 코스 */
export function deletedEntityIds(changes: readonly Change[], existingGroupIds?: ReadonlySet<string>): Set<string> {
  const out = new Set<string>()
  for (const c of changes) {
    if (c.action === 'delete') out.add(c.entity_id)
    if (existingGroupIds) {
      if (c.entity === 'group' && !existingGroupIds.has(c.entity_id)) out.add(c.entity_id)
      if (c.group_id && !existingGroupIds.has(c.group_id)) out.add(c.group_id)
    }
  }
  return out
}
