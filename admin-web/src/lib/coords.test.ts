import { describe, expect, it, vi } from 'vitest'
import { encode } from './pluscode'
import { extractLatLngFromUrl, parseLatLngText, resolveCoordinates } from './coords'

describe('좌표 해석', () => {
  it('"위도, 경도"', async () => {
    expect(await resolveCoordinates('36.515313, 126.593953')).toMatchObject({ ok: true, lat: 36.515313, lng: 126.593953, source: 'latlng' })
    expect(await resolveCoordinates(' 36.5153134 126.5939536 ')).toMatchObject({ ok: true, lat: 36.515313, lng: 126.593954 })
    expect(parseLatLngText('126.59, 36.51')).toMatchObject({ ok: false })
    expect(parseLatLngText('abc')).toBeNull()
  })
  it('전체 Plus Code', async () => {
    const r = await resolveCoordinates('8Q88GH8V+4HG')
    expect(r.ok).toBe(true)
    if (r.ok) { expect(Math.floor(r.lat)).toBe(36); expect(r.source).toBe('pluscode') }
  })
  it('짧은 Plus Code는 기준점이 있어야 한다', async () => {
    const full = encode(36.515313, 126.593953, 11)
    const short = full.slice(4)
    expect(await resolveCoordinates(short)).toMatchObject({ ok: false })
    const r = await resolveCoordinates(`${short} 홍성군`, { reference: { lat: 36.52, lng: 126.6 } })
    expect(r).toMatchObject({ ok: true, plusCode: full })
    if (r.ok) expect(r.lat).toBeCloseTo(36.515313, 4)
  })
  it('좌표가 든 구글 링크는 서버 없이 푼다', async () => {
    const resolveLink = vi.fn()
    const r = await resolveCoordinates('https://www.google.com/maps/place/X/@36.51,126.59,17z/data=!3d36.515313!4d126.593953', { resolveLink })
    expect(r).toMatchObject({ ok: true, lat: 36.515313, lng: 126.593953, source: 'link' })
    expect(resolveLink).not.toHaveBeenCalled()
  })
  it('짧은 구글 링크는 서버로 따라간다', async () => {
    const resolveLink = vi.fn(async () => ({ final_url: 'https://www.google.com/maps?q=36.515313,126.593953', lat: 36.515313, lng: 126.593953 }))
    expect(await resolveCoordinates('https://maps.app.goo.gl/abc', { resolveLink })).toMatchObject({ ok: true, lat: 36.515313 })
    expect(resolveLink).toHaveBeenCalledWith('https://maps.app.goo.gl/abc')
  })
  it('서버가 Plus Code만 돌려주면 그 코드를 푼다', async () => {
    const full = encode(36.515313, 126.593953, 11)
    const resolveLink = async () => ({ final_url: `https://www.google.com/maps/place/${encodeURIComponent(full)}`, plus_code: full })
    const r = await resolveCoordinates('https://maps.app.goo.gl/pc', { resolveLink })
    expect(r).toMatchObject({ ok: true, source: 'link', plusCode: full })
  })
  it('실패하면 지도 클릭 안내', async () => {
    const fail = async () => { throw new Error('링크를 따라가지 못했습니다. 지도에서 직접 찍어 주세요') }
    const r = await resolveCoordinates('https://maps.app.goo.gl/x', { resolveLink: fail })
    expect(r.ok).toBe(false)
    if (!r.ok) expect(r.error).toContain('지도에서 직접 찍어 주세요')
    const empty = await resolveCoordinates('https://maps.app.goo.gl/y', { resolveLink: async () => ({ final_url: 'https://www.google.com/maps' }) })
    expect(empty.ok).toBe(false)
    const junk = await resolveCoordinates('서울 어딘가')
    if (!junk.ok) expect(junk.error).toContain('지도에서 직접 찍어 주세요')
  })
  it('주소에서 좌표 뽑기', () => {
    expect(extractLatLngFromUrl('https://www.google.com/maps/@36.5,126.6,15z')).toEqual({ lat: 36.5, lng: 126.6 })
    expect(extractLatLngFromUrl('https://www.google.com/maps')).toBeNull()
  })
})
