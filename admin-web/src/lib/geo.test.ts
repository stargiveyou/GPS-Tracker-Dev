import { describe, expect, it } from 'vitest'
import { distanceToSegment, formatDistance, haversine, pathLength, round6 } from './geo'

describe('geo', () => {
  it('하버사인: 예제 6-2와 5는 약 25m', () => {
    const d = haversine({ lat: 36.525462, lng: 126.594953 }, { lat: 36.525562, lng: 126.595203 })
    expect(d).toBeGreaterThan(20)
    expect(d).toBeLessThan(30)
  })
  it('하버사인: 위도 1도는 약 111km', () => {
    expect(haversine({ lat: 36, lng: 126 }, { lat: 37, lng: 126 })).toBeCloseTo(111195, -2)
  })
  it('경로 길이는 구간 합', () => {
    const a = { lat: 36.5, lng: 126.5 }, b = { lat: 36.51, lng: 126.5 }, c = { lat: 36.51, lng: 126.51 }
    expect(pathLength([a, b, c])).toBeCloseTo(haversine(a, b) + haversine(b, c), 6)
    expect(pathLength([a])).toBe(0)
  })
  it('선분까지 거리: 가운데 옆 점과 끝 너머 점', () => {
    const a = { lat: 36.5, lng: 126.5 }, b = { lat: 36.5, lng: 126.52 }
    const mid = { lat: 36.5009, lng: 126.51 } // 북쪽 약 100m
    expect(distanceToSegment(mid, a, b)).toBeCloseTo(100, -1)
    const beyond = { lat: 36.5, lng: 126.53 }
    expect(distanceToSegment(beyond, a, b)).toBeCloseTo(haversine(beyond, b), -1)
  })
  it('round6, formatDistance', () => {
    expect(round6(36.5153134999)).toBe(36.515313)
    expect(formatDistance(842.4)).toBe('842m')
    expect(formatDistance(12345)).toBe('12.3km')
    expect(formatDistance(null)).toBe('-')
  })
})
