// @vitest-environment jsdom
// 바탕 동작 확인: 로그인 안 하면 로그인 화면, 로그인하면 코스 목록 자리 화면과 메뉴
import { afterEach, describe, expect, it, vi } from 'vitest'
import { cleanup, render, screen } from '@testing-library/react'
import App from './App'

function stubApi(loggedIn: boolean) {
  vi.stubGlobal('fetch', vi.fn(async (url: string) => {
    if (url === '/api/admin/me') {
      return loggedIn
        ? new Response(JSON.stringify({ email: 'husky@example.com' }), { status: 200 })
        : new Response(JSON.stringify({ error: '로그인이 필요합니다' }), { status: 401 })
    }
    return new Response(JSON.stringify([]), { status: 200 })
  }))
}

afterEach(() => { cleanup(); vi.unstubAllGlobals(); window.history.replaceState(null, '', '/') })

describe('App', () => {
  it('로그인 안 했으면 어느 주소든 로그인 화면', async () => {
    stubApi(false)
    window.history.replaceState(null, '', '/groups/abc/map')
    render(<App />)
    expect(await screen.findByRole('button', { name: '로그인' })).toBeTruthy()
    expect(window.location.pathname).toBe('/login')
  })
  it('로그인했으면 메뉴와 코스 탭이 보인다', async () => {
    stubApi(true)
    window.history.replaceState(null, '', '/groups/abc/map')
    render(<App />)
    expect(await screen.findByText('husky@example.com')).toBeTruthy()
    expect(screen.getByRole('link', { name: '코스 순서' })).toBeTruthy()
    expect(await screen.findByRole('heading', { name: '지도' })).toBeTruthy()
  })
})
