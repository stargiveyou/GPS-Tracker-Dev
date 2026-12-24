import { describe, expect, it } from 'vitest'
import type { GroupListItem } from '../../api/types'
import { rules } from '../../lib/rules'
import {
  applyOrder, countSpots, exitRadiusConflictMessage, exitRadiusConflicts, formFromGroup, groupPatch, roadProfileHint,
  statusActions,
} from './groupForm'

const base = { title: '홍성 코스', summary: '한 줄', body: '본문', road_profile: 'national' as const }

describe('groupPatch', () => {
  it('바뀌지 않았으면 빈 객체', () => {
    expect(groupPatch(base, formFromGroup(base))).toEqual({})
  })
  it('바뀐 필드만 담는다', () => {
    expect(groupPatch(base, { ...formFromGroup(base), summary: '새 설명', road_profile: 'city' }))
      .toEqual({ summary: '새 설명', road_profile: 'city' })
  })
  it('제목은 앞뒤 공백을 빼고 비교한다', () => {
    expect(groupPatch(base, { ...formFromGroup(base), title: '  홍성 코스 ' })).toEqual({})
    expect(groupPatch(base, { ...formFromGroup(base), title: ' 새 제목 ' })).toEqual({ title: '새 제목' })
  })
})

describe('도움 함수', () => {
  it('지점 수 세기', () => {
    expect(countSpots([
      { status: 'active', enter_radius: null }, { status: 'active', enter_radius: 90 },
      { status: 'draft', enter_radius: null }, { status: 'inactive', enter_radius: 100 },
    ])).toEqual({ total: 4, active: 2, draft: 1, inactive: 1, presetRadius: 2 })
  })
  it('상태 버튼', () => {
    expect(statusActions('draft').map((a) => a.to)).toEqual(['active'])
    expect(statusActions('active').map((a) => a.to)).toEqual(['inactive'])
    expect(statusActions('inactive').map((a) => a.label)).toEqual(['다시 공개'])
  })
  it('도로 유형 설명은 rules.json 숫자', () => {
    const p = rules.road_profiles.highway
    expect(roadProfileHint('highway')).toContain(`${p.enter_radius_m}m`)
    expect(roadProfileHint('highway')).toContain(`${Math.round(p.enter_radius_m * rules.exit_radius_ratio)}m`)
  })
  it('저장 안 한 순서를 지금 목록에 맞춘다', () => {
    const g = (id: string) => ({ id }) as GroupListItem
    const items = [g('a'), g('b'), g('c')]
    expect(applyOrder(items, null).map((x) => x.id)).toEqual(['a', 'b', 'c'])
    expect(applyOrder(items, ['c', 'x', 'a']).map((x) => x.id)).toEqual(['c', 'a', 'b'])
  })
})

describe('exitRadiusConflicts (도로 유형 변경 시 이탈 반경 검사)', () => {
  const national = rules.road_profiles.national.enter_radius_m
  const highway = rules.road_profiles.highway.enter_radius_m
  // 국도 진입 반경보다 크고 고속도로 진입 반경보다 작은 이탈 반경 (예: 150m)
  const exit = national + Math.floor((highway - national) / 4)
  const sp = (code: string, enter_radius: number | null, exit_radius: number | null) =>
    ({ id: `id-${code}`, code, name: `지점 ${code}`, enter_radius, exit_radius })

  it('national → highway: 진입 비움·이탈 지정 지점이 새 진입 반경 이상이면 걸린다', () => {
    expect(exit).toBeGreaterThan(national)
    expect(exit).toBeLessThan(highway)
    const spots = [sp('1', null, exit), sp('2', null, null), sp('3', 90, exit), sp('4', null, highway + 1)]
    expect(exitRadiusConflicts(spots, 'national')).toEqual([])
    expect(exitRadiusConflicts(spots, 'highway')).toEqual([{ id: 'id-1', code: '1', name: '지점 1', exit, enter: highway }])
  })
  it('이탈 반경이 새 진입 반경과 같아도 걸린다 (이탈 > 진입이어야 함)', () => {
    expect(exitRadiusConflicts([sp('1', null, highway)], 'highway')).toHaveLength(1)
  })
  it('문구에 지점 번호와 값이 들어간다', () => {
    const msg = exitRadiusConflictMessage('highway', exitRadiusConflicts([sp('6-1', null, exit)], 'highway'))
    expect(msg).toContain(rules.road_profiles.highway.label)
    expect(msg).toContain(`6-1번 (이탈 ${exit}m ≤ 진입 ${highway}m)`)
  })
})
