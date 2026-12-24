import { describe, expect, it } from 'vitest'
import type { Change, Spot } from '../../api/types'
import { rules } from '../../lib/rules'
import { planRevert } from './changeDiff'
import { REVERT_TEXT, needsGroupData, reviewRevert, statusTransition } from './revertReview'

const T = '2026-12-13T00:00:00Z'
const spot = (p: Partial<Spot> & Pick<Spot, 'id' | 'code' | 'lat' | 'lng'>): Spot => ({
  group_id: 'g1', sort_order: 1, name: `${p.code}번`, summary: '', body: '', enter_radius: null, exit_radius: null,
  cluster_key: null, status: 'active', created_at: T, updated_at: T, ...p,
})
const change = (p: Partial<Change>): Change => ({
  id: '1', entity: 'spot', entity_id: 's1', group_id: 'g1', action: 'update', actor: 'a', at: T, before: null, after: null, ...p,
})
const okPlan = (c: Change) => {
  const p = planRevert(c)
  if (!p.ok) throw new Error(p.reason)
  return p
}

const s1 = spot({ id: 's1', code: '5', lat: 36.525562, lng: 126.595203 })
// s1에서 약 25m 떨어진 공개 지점 (국도 진입 반경 합보다 가깝다)
const near = spot({ id: 's2', code: '6-2', lat: 36.525462, lng: 126.594953 })
const far = spot({ id: 's3', code: '9', lat: 36.515313, lng: 126.593953 })

describe('reviewRevert', () => {
  it('지점 active → inactive 되돌리기: 앱에서 사라진다는 안내와 위험 표시', () => {
    const c = change({ before: { ...s1, status: 'inactive' }, after: { ...s1, status: 'active' } })
    const r = reviewRevert(c, okPlan(c), { currentStatus: 'active' })
    expect(r.errors).toEqual([])
    expect(r.danger).toBe(true)
    expect(r.notices).toEqual([REVERT_TEXT.spotLeaveActive])
    expect(REVERT_TEXT.spotLeaveActive).toContain('앱에서 사라집니다')
  })

  it('지금 상태가 이미 active가 아니면 안내하지 않는다', () => {
    const c = change({ before: { ...s1, status: 'draft' }, after: { ...s1, status: 'active' } })
    expect(reviewRevert(c, okPlan(c), { currentStatus: 'inactive' }).danger).toBe(false)
  })

  it('지점 inactive → active 되돌리기: 같은 코스 다른 지점 기준 checkSpot, 경고는 확인 창으로', () => {
    const c = change({ before: { ...s1, status: 'active' }, after: { ...s1, status: 'inactive' } })
    expect(needsGroupData(okPlan(c))).toBe(true)
    const r = reviewRevert(c, okPlan(c), { currentStatus: 'inactive', spots: [{ ...s1, status: 'inactive' }, near, far], profile: 'national' })
    expect(r.errors).toEqual([])
    expect(r.danger).toBe(false)
    expect(r.notices).toEqual([REVERT_TEXT.spotToActive])
    expect(r.warnings.map((w) => w.message).join(' ')).toContain('6-2번과')
  })

  it('지점 inactive → active 되돌리기: checkSpot 오류(번호 중복)면 막는다', () => {
    const c = change({ before: { ...s1, status: 'active' }, after: { ...s1, status: 'inactive' } })
    const dup = { ...far, code: '5' }
    const r = reviewRevert(c, okPlan(c), { currentStatus: 'inactive', spots: [{ ...s1, status: 'inactive' }, dup], profile: 'national' })
    expect(r.errors).toHaveLength(1)
    expect(r.errors[0]).toContain('5번을 공개할 수 없습니다')
    expect(r.errors[0]).toContain('번호 5 지점이 이미 있습니다')
  })

  it('같은 patch의 다른 필드(반경)도 검사에 반영한다', () => {
    const big = rules.enter_radius_range_m.max + 1
    const c = change({
      before: { ...s1, status: 'active', enter_radius: big },
      after: { ...s1, status: 'inactive', enter_radius: 100 },
    })
    const r = reviewRevert(c, okPlan(c), { currentStatus: 'inactive', spots: [far], profile: 'national' })
    expect(r.errors[0]).toContain('진입 반경은')
  })

  it('코스 status: active로 돌아가면 서버 검사에 맡기고 안내만, active에서 나가면 사라진다는 안내', () => {
    const g = { id: 'g1', title: 't', status: 'active', road_profile: 'national' }
    const toActive = change({ entity: 'group', entity_id: 'g1', before: g, after: { ...g, status: 'inactive' } })
    const r1 = reviewRevert(toActive, okPlan(toActive), { currentStatus: 'inactive' })
    expect(r1).toEqual({ errors: [], warnings: [], notices: [REVERT_TEXT.groupToActive], danger: false })
    expect(needsGroupData(okPlan(toActive))).toBe(false)
    const leave = change({ entity: 'group', entity_id: 'g1', before: { ...g, status: 'draft' }, after: g })
    const r2 = reviewRevert(leave, okPlan(leave), {})
    expect(r2.notices).toEqual([REVERT_TEXT.groupLeaveActive])
    expect(r2.danger).toBe(true)
  })

  it('코스 도로 유형 되돌리기: 이탈 반경이 새 진입 반경 이하가 되는 지점이 있으면 막는다', () => {
    const g = { id: 'g1', title: 't', status: 'active', road_profile: 'highway' }
    const c = change({ entity: 'group', entity_id: 'g1', before: g, after: { ...g, road_profile: 'national' } })
    expect(needsGroupData(okPlan(c))).toBe(true)
    const exit = rules.road_profiles.national.enter_radius_m + 30
    const r = reviewRevert(c, okPlan(c), { spots: [{ ...far, exit_radius: exit }], profile: 'national' })
    expect(r.errors[0]).toContain(`9번 (이탈 ${exit}m ≤ 진입 ${rules.road_profiles.highway.enter_radius_m}m)`)
  })

  it('status가 없는 patch는 검사 없음', () => {
    const c = change({ before: { ...s1, name: '옛' }, after: { ...s1, name: '새' } })
    expect(statusTransition(c, okPlan(c))).toBeNull()
    expect(needsGroupData(okPlan(c))).toBe(false)
    expect(reviewRevert(c, okPlan(c))).toEqual({ errors: [], warnings: [], notices: [], danger: false })
  })
})
