import { describe, expect, it } from 'vitest'
import rulesJson from '@contracts/rules.json'
import { brokenCluster, checkOrder, checkSpot, passByWarnings, type SpotLike } from './checks'

// 예제 코스 (홍성 7곳). 6-2와 5는 25m 떨어진 묶음
const EX: (SpotLike & { id: string })[] = ([
  ['9', 36.515313, 126.593953], ['8', 36.515538, 126.603516], ['7', 36.516687, 126.598641],
  ['6-1', 36.515262, 126.600047], ['6-2', 36.525462, 126.594953], ['5', 36.525562, 126.595203],
  ['4', 36.517937, 126.597047],
] as const).map(([code, lat, lng]) => ({
  id: code, code, name: `지점 ${code}`, lat, lng, status: 'active' as const,
  cluster_key: code === '6-2' || code === '5' ? 'A' : null,
}))

const blank: SpotLike = { code: '', name: '', lat: null, lng: null }

describe('지점 검사', () => {
  it('필수 값', () => {
    const r = checkSpot(blank, [], 'national')
    expect(r.errors.map((e) => e.field).sort()).toEqual(['code', 'lat', 'name'])
  })
  it('번호 중복과 반경 범위', () => {
    const { min } = rulesJson.enter_radius_range_m
    const r = checkSpot({ code: '9', name: 'x', lat: 36.6, lng: 126.7, enter_radius: min - 1 }, EX, 'national')
    expect(r.errors.map((e) => e.field)).toEqual(['code', 'enter_radius'])
    const exit = checkSpot({ code: 'n', name: 'x', lat: 36.6, lng: 126.7, enter_radius: 100, exit_radius: 100 }, EX, 'national')
    expect(exit.errors.map((e) => e.field)).toEqual(['exit_radius'])
  })
  it('반경 겹침 경고, 같은 묶음이면 경고 없음', () => {
    const near = { code: 'n', name: 'x', lat: 36.5254, lng: 126.5950 }
    expect(checkSpot(near, EX, 'national').warnings.length).toBeGreaterThan(0)
    expect(checkSpot({ ...near, cluster_key: 'A' }, EX, 'national').warnings).toEqual([])
  })
  it('요약 길이와 투어 구역 경고', () => {
    const long = 'a'.repeat(rulesJson.admin_warnings.summary_max_chars + 1)
    const far = checkSpot({ code: 'n', name: 'x', summary: long, lat: 37.2, lng: 127.2 }, EX, 'national')
    expect(far.errors).toEqual([])
    expect(far.warnings.map((w) => w.field)).toEqual(['summary', 'lat'])
  })
})

describe('순서 검사', () => {
  it('묶음 연속', () => {
    expect(brokenCluster(EX)).toBeNull()
    const broken = [EX[4], EX[0], EX[5]]
    expect(brokenCluster(broken)).toBe('A')
  })
  it('빠진 지점과 떨어진 묶음은 오류', () => {
    const r = checkOrder([EX[4], EX[0], EX[5], ...EX.slice(1, 4)], EX, 'national')
    expect(r.errors.length).toBe(2)
    expect(checkOrder(EX, EX, 'national').errors).toEqual([])
  })
  it('가는 길에 다른 지점 반경을 지나면 경고', () => {
    const a = { code: 'a', name: '', lat: 36.5, lng: 126.5 }
    const b = { code: 'b', name: '', lat: 36.5, lng: 126.52 }
    const c = { code: 'c', name: '', lat: 36.5003, lng: 126.51 }
    expect(passByWarnings([a, b, c], 'national').map((w) => w.message)).toEqual(['a → b 가는 길에 c번 내용이 먼저 떠요'])
    expect(passByWarnings([a, c, b], 'national')).toEqual([])
  })
})
