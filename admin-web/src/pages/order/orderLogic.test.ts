import { describe, expect, it } from 'vitest'
import { haversine, pathLength } from '@/lib'
import { exampleSpots } from './testData'
import { activeInOrder, applyOrder, compareDistance, formatDiff, moveBy, moveId, pickInOrder, sameOrder } from './orderLogic'

describe('moveId / moveBy (끌어서 놓기 결과)', () => {
  const ids = ['a', 'b', 'c', 'd']
  it('아래로 끌기', () => expect(moveId(ids, 'a', 'c')).toEqual(['b', 'c', 'a', 'd']))
  it('위로 끌기', () => expect(moveId(ids, 'd', 'b')).toEqual(['a', 'd', 'b', 'c']))
  it('같은 자리·목록 밖·없는 id는 그대로 (새 배열)', () => {
    expect(moveId(ids, 'b', 'b')).toEqual(ids)
    expect(moveId(ids, 'b', null)).toEqual(ids)
    expect(moveId(ids, 'x', 'a')).toEqual(ids)
    expect(moveId(ids, 'a', 'b')).not.toBe(ids)
  })
  it('위·아래 버튼', () => {
    expect(moveBy(ids, 'c', -1)).toEqual(['a', 'c', 'b', 'd'])
    expect(moveBy(ids, 'c', 1)).toEqual(['a', 'b', 'd', 'c'])
    expect(moveBy(ids, 'a', -1)).toEqual(ids)
    expect(moveBy(ids, 'd', 1)).toEqual(ids)
  })
  it('sameOrder', () => {
    expect(sameOrder(['a', 'b'], ['a', 'b'])).toBe(true)
    expect(sameOrder(['a', 'b'], ['b', 'a'])).toBe(false)
    expect(sameOrder(['a'], ['a', 'b'])).toBe(false)
  })
})

describe('총 직선 거리 비교', () => {
  const spots = exampleSpots()
  it('예제 코스 번호 순서는 약 3.6km (docs/plan.md)', () => {
    const d = compareDistance(spots, spots)
    expect(d.current / 1000).toBeCloseTo(3.6, 1)
    expect(d.diff).toBe(0)
  })
  it('9와 8을 바꾸면 차이 = 새 합 - 저장된 합', () => {
    const swapped = pickInOrder(moveBy(spots.map((s) => s.id), 's9', 1), spots)
    expect(swapped.map((s) => s.code).slice(0, 3)).toEqual(['8', '9', '7'])
    const d = compareDistance(swapped, spots)
    const [s9, s8, s7] = spots
    // 바뀐 부분만: 9-8-7 → 8-9-7
    const expected = haversine(s8, s9) + haversine(s9, s7) - (haversine(s9, s8) + haversine(s8, s7))
    expect(d.diff).toBeCloseTo(expected, 6)
    expect(d.current).toBeCloseTo(pathLength(swapped), 6)
    expect(d.diff).toBeLessThan(0) // 8에서 출발하면 짧아진다
  })
  it('formatDiff', () => {
    expect(formatDiff(0.3)).toBe('±0m')
    expect(formatDiff(120.4)).toBe('+120m')
    expect(formatDiff(-80)).toBe('−80m')
    expect(formatDiff(1234)).toBe('+1.2km')
  })
})

describe('applyOrder / activeInOrder', () => {
  it('저장한 순서로 sort_order를 1부터 매기고 공개 지점만 순서대로', () => {
    const spots = exampleSpots()
    spots.push({ ...spots[0], id: 'off', code: 'X', status: 'inactive', sort_order: 1 })
    const ids = ['s4', 's9', 's8', 's7', 's61', 's62', 's5']
    const next = applyOrder(spots, ids)
    expect(activeInOrder(next).map((s) => s.id)).toEqual(ids)
    expect(next.find((s) => s.id === 'off')!.sort_order).toBe(1)
  })
})
