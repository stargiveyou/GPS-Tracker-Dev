import { describe, expect, it } from 'vitest'
import { exampleGroup, exampleSpots, leg } from '../order/testData'
import { legLines, legPairs, legRows, legTotals } from './routeLines'

describe('legPairs (server buildLegs와 같은 구간 규칙)', () => {
  it('묶음 6-2·5는 한 구간: 6-1→6-2(첫 지점), 5(마지막 지점)→4', () => {
    const keys = legPairs(exampleSpots()).map((p) => p.key)
    expect(keys).toEqual(['s9>s8', 's8>s7', 's7>s61', 's61>s62', 's5>s4'])
  })
  it('지점이 하나면 구간 없음', () => {
    expect(legPairs(exampleSpots().slice(0, 1))).toEqual([])
  })
})

describe('legRows / legLines', () => {
  it('예전 순서의 구간은 버리고, 없는 구간은 leg 없음', () => {
    const g = exampleGroup({ route_legs: [leg('s9', 's8'), leg('s8', 's9')] })
    const rows = legRows(g.spots, g.route_legs)
    expect(rows.map((r) => !!r.leg)).toEqual([true, false, false, false, false])
    expect(legLines(rows)).toHaveLength(1)
  })
  it('ok는 길찾기 경로(실선), needs_check는 두 지점 직선(점선)', () => {
    const g = exampleGroup({ route_legs: [leg('s9', 's8'), leg('s8', 's7', 'needs_check')] })
    const lines = legLines(legRows(g.spots, g.route_legs))
    expect(lines[0]).toMatchObject({ status: 'ok', straight: false, points: [{ lat: 36.51, lng: 126.59 }, { lat: 36.52, lng: 126.6 }] })
    expect(lines[1]).toMatchObject({
      status: 'needs_check', straight: true,
      points: [{ lat: 36.515538, lng: 126.603516 }, { lat: 36.516687, lng: 126.598641 }],
    })
  })
  it('ok인데 경로가 비어 있으면 직선으로', () => {
    const g = exampleGroup({ route_legs: [leg('s9', 's8', 'ok', { path: [] })] })
    expect(legLines(legRows(g.spots, g.route_legs))[0].straight).toBe(true)
  })
  it('legTotals: 빠진 구간이 있으면 complete=false', () => {
    const g = exampleGroup()
    expect(legTotals(legRows(g.spots, g.route_legs))).toEqual({ distance_m: 5000, duration_s: 600, complete: true })
    const g2 = exampleGroup({ route_legs: [leg('s9', 's8'), leg('s8', 's7', 'needs_check')] })
    expect(legTotals(legRows(g2.spots, g2.route_legs))).toEqual({ distance_m: 1000, duration_s: 120, complete: false })
  })
})
