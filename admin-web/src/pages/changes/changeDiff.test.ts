import { describe, expect, it } from 'vitest'
import type { Change } from '../../api/types'
import { changedFields, deletedEntityIds, describeAction, describeTarget, formatValue, planRevert } from './changeDiff'

const spotRow = {
  id: 's1', group_id: 'g1', sort_order: 3, code: '6-2', name: '홍주성', summary: '', body: '',
  lat: 36.6, lng: 126.66, enter_radius: null, exit_radius: null, cluster_key: null, status: 'active',
  created_at: '2026-12-01T00:00:00Z', updated_at: '2026-12-01T00:00:00Z',
}

function change(p: Partial<Change>): Change {
  return {
    id: '1', entity: 'spot', entity_id: 's1', group_id: 'g1', action: 'update',
    before: spotRow, after: spotRow, actor: 'a@example.com', at: '2026-12-13T01:00:00Z', ...p,
  }
}

describe('changedFields', () => {
  it('바뀐 필드만, updated_at은 뺀다', () => {
    const c = change({ after: { ...spotRow, name: '홍주성 2', updated_at: '2026-12-13T00:00:00Z' } })
    expect(changedFields(c)).toEqual(['name'])
  })
  it('추가 기록은 after의 모든 필드 (updated_at 제외)', () => {
    const c = change({ action: 'insert', before: null })
    expect(changedFields(c)).toContain('code')
    expect(changedFields(c)).not.toContain('updated_at')
  })
})

describe('planRevert', () => {
  it('지점 수정: 바뀐 필드 중 서버가 받는 것만 before 값으로', () => {
    const c = change({
      after: { ...spotRow, name: '새 이름', lat: 36.7, enter_radius: 90, sort_order: 5, updated_at: 'x' },
    })
    const plan = planRevert(c)
    expect(plan.ok).toBe(true)
    if (!plan.ok) return
    expect(plan.entity).toBe('spot')
    expect(plan.id).toBe('s1')
    expect(plan.patch).toEqual({ name: '홍주성', lat: 36.6, enter_radius: null })
    expect(plan.skipped).toEqual(['sort_order'])
  })
  it('코스 수정: title·status 되돌리기, cover_path는 빼고 알린다', () => {
    const g = { id: 'g1', title: '옛 제목', summary: '', body: '', cover_path: 'a.jpg', status: 'active', sort_order: 1, road_profile: 'city' }
    const c = change({ entity: 'group', entity_id: 'g1', before: g, after: { ...g, title: '새 제목', status: 'inactive', cover_path: 'b.jpg' } })
    const plan = planRevert(c)
    expect(plan.ok && plan.patch).toEqual({ title: '옛 제목', status: 'active' })
    expect(plan.ok && plan.skipped).toEqual(['cover_path'])
  })
  it('되돌릴 수 없는 경우는 이유를 준다', () => {
    expect(planRevert(change({ entity: 'image' }))).toMatchObject({ ok: false, reason: expect.stringContaining('사진') })
    expect(planRevert(change({ action: 'insert', before: null }))).toMatchObject({ ok: false })
    expect(planRevert(change({ action: 'delete', after: null }))).toMatchObject({ ok: false, reason: expect.stringContaining('삭제') })
    const c = change({ after: { ...spotRow, name: 'x' } })
    expect(planRevert(c, new Set(['s1']))).toMatchObject({ ok: false, reason: expect.stringContaining('삭제') })
    expect(planRevert(c, new Set(['g1']))).toMatchObject({ ok: false }) // 코스가 지워지면 지점도 없다
    expect(planRevert(change({ after: { ...spotRow, sort_order: 9 } }))).toMatchObject({ ok: false, reason: expect.stringContaining('순서') })
    const g = { id: 'g1', title: 't', cover_path: null }
    expect(planRevert(change({ entity: 'group', before: g, after: { ...g, cover_path: 'x.jpg' } })))
      .toMatchObject({ ok: false, reason: expect.stringContaining('대표 사진') })
  })
})

describe('표시', () => {
  it('대상·동작·값', () => {
    expect(describeTarget(change({}))).toBe('지점 6-2 홍주성')
    expect(describeTarget(change({ entity: 'group', before: { title: '홍성' }, after: null }))).toBe('코스 "홍성"')
    expect(describeAction(change({ after: { ...spotRow, status: 'inactive' } }))).toBe('상태 변경: 공개 → 해제')
    expect(describeAction(change({ after: { ...spotRow, name: 'a', code: 'b' } }))).toBe('수정: 번호, 이름')
    expect(formatValue('road_profile', 'highway')).toBe('고속도로 인근')
    expect(formatValue('enter_radius', 120)).toBe('120m')
    expect(formatValue('cluster_key', null)).toBe('(없음)')
  })
  it('지금 없는 대상', () => {
    const list = [
      change({ id: '3', action: 'delete', entity_id: 's9', after: null }),
      change({ id: '2', entity: 'group', entity_id: 'g2', group_id: 'g2' }),
      change({ id: '1' }),
    ]
    expect([...deletedEntityIds(list)]).toEqual(['s9'])
    expect([...deletedEntityIds(list, new Set(['g1']))].sort()).toEqual(['g2', 's9'])
  })
})
