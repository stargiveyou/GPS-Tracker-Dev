import { afterEach, describe, expect, it, vi } from 'vitest'
import { ApiError, buildUrl, request, setUnauthorizedHandler } from './client'
import { api } from './index'

const calls: { url: string; init: RequestInit }[] = []
function mockFetch(status: number, body: unknown) {
  calls.length = 0
  vi.stubGlobal('fetch', vi.fn(async (url: string, init: RequestInit) => {
    calls.push({ url, init })
    return new Response(body === undefined ? null : JSON.stringify(body), { status })
  }))
}

afterEach(() => { vi.unstubAllGlobals(); setUnauthorizedHandler(null) })

describe('API 클라이언트', () => {
  it('GET: ngrok 헤더와 쿠키, X-GPS-Admin 없음', async () => {
    mockFetch(200, [])
    await api.listGroups()
    const h = calls[0].init.headers as Record<string, string>
    expect(calls[0].url).toBe('/api/admin/groups')
    expect(h['ngrok-skip-browser-warning']).toBe('1')
    expect(h['X-GPS-Admin']).toBeUndefined()
    expect(calls[0].init.credentials).toBe('include')
  })
  it('쓰기: X-GPS-Admin, JSON 본문', async () => {
    mockFetch(200, { id: 'x' })
    await api.updateSpot('abc', { name: '새 이름' })
    const h = calls[0].init.headers as Record<string, string>
    expect(calls[0].init.method).toBe('PATCH')
    expect(h['X-GPS-Admin']).toBe('1')
    expect(h['Content-Type']).toBe('application/json')
    expect(calls[0].init.body).toBe(JSON.stringify({ name: '새 이름' }))
  })
  it('사진 업로드: 본문 = 파일, Content-Type = image/*, caption은 쿼리', async () => {
    mockFetch(201, { id: 'i' })
    const file = new Blob(['x'], { type: 'image/jpeg' })
    await api.uploadSpotImage('s1', file, '정문')
    expect(calls[0].url).toBe('/api/admin/spots/s1/images?caption=%EC%A0%95%EB%AC%B8')
    expect((calls[0].init.headers as Record<string, string>)['Content-Type']).toBe('image/jpeg')
    expect(calls[0].init.body).toBe(file)
  })
  it('오류 응답은 ApiError(field, constraint)', async () => {
    mockFetch(409, { error: '이 코스에 같은 번호의 지점이 이미 있습니다', constraint: 'spots_code_uniq' })
    const e = await api.createSpot('g', { code: '1', name: 'a', lat: 1, lng: 1 }).catch((x) => x)
    expect(e).toBeInstanceOf(ApiError)
    expect(e.status).toBe(409)
    expect(e.constraint).toBe('spots_code_uniq')
  })
  it('401이면 로그인 처리 함수를 부른다 (me, login은 제외)', async () => {
    const handler = vi.fn()
    setUnauthorizedHandler(handler)
    mockFetch(401, { error: '로그인이 필요합니다' })
    await expect(request('GET', '/api/admin/groups')).rejects.toThrow('로그인이 필요합니다')
    expect(handler).toHaveBeenCalledTimes(1)
    await expect(api.me()).rejects.toBeInstanceOf(ApiError)
    expect(handler).toHaveBeenCalledTimes(1)
  })
  it('연결 실패는 status 0', async () => {
    vi.stubGlobal('fetch', vi.fn(async () => { throw new TypeError('Failed to fetch') }))
    const e = await api.health().catch((x) => x)
    expect(e.status).toBe(0)
  })
  it('buildUrl은 빈 값을 뺀다', () => {
    expect(buildUrl('/api/admin/changes', { group_id: undefined, limit: 50 })).toBe('/api/admin/changes?limit=50')
    expect(buildUrl('/x', {})).toBe('/x')
  })
})
