// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { cleanup, fireEvent, render, screen } from '@testing-library/react'
import { MemoryRouter, Route, Routes } from 'react-router-dom'
import { api } from '@/api'
import { exampleGroup, exampleSpot, leg } from '../order/testData'
import { MapPage } from './MapPage'

vi.mock('@/api', async (importOriginal) => {
  const orig = await importOriginal<typeof import('@/api')>()
  return { ...orig, api: { getGroup: vi.fn() } }
})
vi.mock('@/components/KakaoMap', async (importOriginal) => {
  const orig = await importOriginal<typeof import('@/components/KakaoMap')>()
  return { ...orig, KakaoMap: () => <div data-testid="kakao-map" />, useOverlays: () => {}, fitToPoints: vi.fn() }
})

const getGroup = vi.mocked(api.getGroup)

function renderPage() {
  return render(
    <MemoryRouter initialEntries={['/groups/g1/map']}>
      <Routes>
        <Route path="/groups/:groupId/map" element={<MapPage />} />
        <Route path="/spots/:spotId" element={<div>편집 화면</div>} />
      </Routes>
    </MemoryRouter>,
  )
}

const listCodes = () => [...document.querySelectorAll('.mp-list-item strong')].map((e) => e.textContent)

beforeEach(() => getGroup.mockReset())
afterEach(cleanup)

describe('MapPage', () => {
  it('모든 상태의 지점 목록·범례, 상태 필터로 숨기기', async () => {
    const g = exampleGroup()
    g.spots.push(exampleSpot('d1', '10', 36.52, 126.6, 8, { status: 'draft' }))
    g.spots.push(exampleSpot('x1', '11', 36.52, 126.6, 9, { status: 'inactive' }))
    getGroup.mockResolvedValue(g)
    renderPage()
    expect(await screen.findByText('지점 9곳')).toBeTruthy()
    expect(screen.getByRole('heading', { name: '범례' })).toBeTruthy()
    expect(listCodes()).toContain('10')
    fireEvent.click(screen.getByRole('checkbox', { name: /작성 중/ }))
    expect(screen.getByText('지점 8곳')).toBeTruthy()
    expect(listCodes()).not.toContain('10')
    expect(listCodes()).toContain('11')
    expect(screen.queryByText('투어 구역이 너무 넓습니다')).toBeNull()
  })

  it('경로 구간 목록에 needs_check는 "확인 필요"로 보인다', async () => {
    getGroup.mockResolvedValue(exampleGroup({ route_legs: [leg('s9', 's8'), leg('s8', 's7', 'needs_check')] }))
    renderPage()
    expect(await screen.findByText('경로 구간')).toBeTruthy()
    expect(screen.getAllByText('확인 필요')).toHaveLength(1)
    expect(screen.getAllByText('경로 정상')).toHaveLength(1)
    expect(screen.getAllByText('계산 전')).toHaveLength(3)
  })

  it('공개 지점이 멀리 퍼져 투어 구역이 기준을 넘으면 경고', async () => {
    const g = exampleGroup()
    g.spots.push(exampleSpot('far', 'F', 37.5, 127.0, 8))
    getGroup.mockResolvedValue(g)
    renderPage()
    expect(await screen.findByText('투어 구역이 너무 넓습니다')).toBeTruthy()
  })

  it('지점이 없으면 안내', async () => {
    getGroup.mockResolvedValue(exampleGroup({ spots: [], route_legs: [] }))
    renderPage()
    expect(await screen.findByText(/이 코스에는 지점이 없습니다/)).toBeTruthy()
  })

  it('목록의 편집 링크는 지점 편집 화면으로', async () => {
    getGroup.mockResolvedValue(exampleGroup())
    renderPage()
    await screen.findByText('지점 7곳')
    fireEvent.click(screen.getAllByRole('link', { name: '편집' })[0])
    expect(await screen.findByText('편집 화면')).toBeTruthy()
  })
})
