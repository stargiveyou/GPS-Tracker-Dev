import { describe, expect, it } from 'vitest'
import { haversine } from './geo'
import { decode, encode, findPlusCode, isFull, isShort, isValid, recoverNearest } from './pluscode'

describe('pluscode', () => {
  it('형식 판별', () => {
    expect(isFull('8Q88GH8V+4HG')).toBe(true)
    expect(isShort('GH8V+4HG')).toBe(true)
    expect(isFull('GH8V+4HG')).toBe(false)
    expect(isValid('8Q880000+')).toBe(true)
    expect(isValid('8Q88GH8V+4')).toBe(false) // 구분자 뒤 1자리
    expect(isValid('8Q88GH8V4HG')).toBe(false) // 구분자 없음
    expect(isValid('8Q88GH8V+4HA')).toBe(false) // 없는 글자
    expect(isValid('8Q8800GH+')).toBe(false) // 패딩 뒤 글자
  })
  it('규격 예시: 8FVC9G8F+6X 는 취리히', () => {
    const a = decode('8FVC9G8F+6X')
    expect(a.lat).toBeCloseTo(47.365562, 4)
    expect(a.lng).toBeCloseTo(8.524937, 3)
    expect(encode(47.365562, 8.524937)).toBe('8FVC9G8F+6X')
  })
  it('기획서 예시 8Q88GH8V+4HG 는 한국(위도 36, 경도 126 칸)', () => {
    const a = decode('8Q88GH8V+4HG')
    expect(Math.floor(a.lat)).toBe(36)
    expect(Math.floor(a.lng)).toBe(126)
    expect(a.codeLength).toBe(11)
  })
  it('인코드 → 디코드 왕복은 칸 안', () => {
    for (const [lat, lng] of [[36.515313, 126.593953], [-33.8688, 151.2093], [0.1, -0.1], [89.9999, 179.9999]]) {
      const code = encode(lat, lng, 11)
      const a = decode(code)
      expect(lat).toBeGreaterThanOrEqual(a.latLo - 1e-9)
      expect(lat).toBeLessThanOrEqual(a.latHi + 1e-9)
      expect(lng).toBeGreaterThanOrEqual(a.lngLo - 1e-9)
      expect(lng).toBeLessThanOrEqual(a.lngHi + 1e-9)
    }
  })
  it('짧은 코드는 기준점 근처 전체 코드로 복원', () => {
    const p = { lat: 36.525462, lng: 126.594953 }
    const full = encode(p.lat, p.lng, 11)
    const short = full.slice(4)
    expect(isShort(short)).toBe(true)
    const ref = { lat: 36.52, lng: 126.6 } // 수 km 떨어진 투어 구역 중심
    expect(recoverNearest(short, ref.lat, ref.lng)).toBe(full)
    expect(haversine(decode(recoverNearest(short, ref.lat, ref.lng)), p)).toBeLessThan(5)
    expect(recoverNearest(full, 0, 0)).toBe(full)
  })
  it('짧은 코드 복원은 칸 경계 너머 기준점도 가장 가까운 쪽을 고른다', () => {
    // 위도 36.99 근처 코드를 37.01 기준점으로 복원해도 36.99 쪽이어야 한다
    const full = encode(36.99, 126.5, 10)
    const r = recoverNearest(full.slice(4), 37.01, 126.5)
    expect(decode(r).lat).toBeCloseTo(36.99, 3)
  })
  it('글 속 코드 찾기', () => {
    expect(findPlusCode('GH8V+4HG 충청남도 홍성군')).toBe('GH8V+4HG')
    expect(findPlusCode('주소: 8q88gh8v+4hg')).toBe('8Q88GH8V+4HG')
    expect(findPlusCode('36.5, 126.5')).toBeNull()
  })
})
