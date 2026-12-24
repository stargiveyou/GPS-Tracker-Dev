// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react'
import { MemoryRouter, Route, Routes } from 'react-router-dom'
import { api } from '@/api'
import { ConfirmProvider, ToastProvider } from '@/components/ui'
import { compareDistance, formatDiff, pickInOrder } from './orderLogic'
import { OrderPage } from './OrderPage'
import { exampleGroup, exampleSpots, leg } from './testData'

vi.mock('@/api', async (importOriginal) => {
  const orig = await importOriginal<typeof import('@/api')>()
  return { ...orig, api: { getGroup: vi.fn(), setSpotOrder: vi.fn(), recomputeRoutes: vi.fn() } }
})
vi.mock('@/components/KakaoMap', async (importOriginal) => {
  const orig = await importOriginal<typeof import('@/components/KakaoMap')>()
  return { ...orig, KakaoMap: () => <div data-testid="kakao-map" />, useOverlays: () => {}, fitToPoints: vi.fn() }
})
vi.mock('./orderLogic', async (importOriginal) => {
  const orig = await importOriginal<typeof import('./orderLogic')>()
  return { ...orig, ROUTE_REFRESH: { delayMs: 5, maxTries: 3 } }
})

const getGroup = vi.mocked(api.getGroup)
const setSpotOrder = vi.mocked(api.setSpotOrder)
const recomputeRoutes = vi.mocked(api.recomputeRoutes)

function renderPage() {
  return render(
    <ToastProvider>
      <ConfirmProvider>
        <MemoryRouter initialEntries={['/groups/g1/order']}>
          <Routes>
            <Route path="/groups/:groupId/order" element={<OrderPage />} />
          </Routes>
        </MemoryRouter>
      </ConfirmProvider>
    </ToastProvider>,
  )
}

const codes = () => screen.getAllByTestId('order-item').map((li) => li.querySelector('.op-code')!.textContent)
const saveButton = () => screen.getByRole('button', { name: '순서 저장' }) as HTMLButtonElement

beforeEach(() => {
  getGroup.mockReset().mockResolvedValue(exampleGroup())
  setSpotOrder.mockReset().mockResolvedValue({ ok: true })
  recomputeRoutes.mockReset()
})
afterEach(cleanup)

describe('OrderPage', () => {
  it('저장된 순서대로 보이고, 바꾸기 전에는 저장 버튼이 꺼져 있다', async () => {
    renderPage()
    await screen.findByText('순서')
    expect(codes()).toEqual(['9', '8', '7', '6-1', '6-2', '5', '4'])
    expect(saveButton().disabled).toBe(true)
    expect(screen.getByTestId('distance-diff').textContent).toBe('±0m')
    // 구간 표: 묶음 안(6-2→5)은 구간이 아니라 5줄
    expect(screen.getAllByText('경로 정상')).toHaveLength(5)
  })

  it('묶음(6-2·5)이 끊긴 순서는 오류로 저장할 수 없다', async () => {
    renderPage()
    await screen.findByText('순서')
    fireEvent.click(screen.getByRole('button', { name: '6-2 위로' }))
    expect(codes()).toEqual(['9', '8', '7', '6-2', '6-1', '5', '4'])
    expect(screen.getByText(/오류 1건/)).toBeTruthy()
    expect(screen.getByText(/묶음 "A"의 지점이 순서상 떨어져 있습니다/)).toBeTruthy()
    expect(saveButton().disabled).toBe(true)
    fireEvent.click(saveButton())
    expect(setSpotOrder).not.toHaveBeenCalled()
    // 변경 취소하면 저장된 순서로
    fireEvent.click(screen.getByRole('button', { name: '변경 취소' }))
    expect(codes()).toEqual(['9', '8', '7', '6-1', '6-2', '5', '4'])
  })

  it('옮기면 총 직선 거리 차이가 바로 바뀐다', async () => {
    renderPage()
    await screen.findByText('순서')
    fireEvent.click(screen.getByRole('button', { name: '9 아래로' }))
    expect(codes().slice(0, 2)).toEqual(['8', '9'])
    const spots = exampleSpots()
    const ids = ['s8', 's9', 's7', 's61', 's62', 's5', 's4']
    const expected = formatDiff(compareDistance(pickInOrder(ids, spots), spots).diff)
    expect(expected.startsWith('−')).toBe(true)
    expect(screen.getByTestId('distance-diff').textContent).toBe(expected)
    expect(screen.getByText('저장 안 됨')).toBeTruthy()
  })

  it('"가는 길에 ○번 먼저" 경고가 있어도 저장할 수 있고, 저장하면 setSpotOrder 본문과 다시 불러온 경로(needs_check)를 보여 준다', async () => {
    renderPage()
    await screen.findByText('순서')
    // 4를 맨 앞으로: 4 → 9 직선이 7의 진입 반경을 지나간다
    for (let i = 0; i < 6; i++) fireEvent.click(screen.getByRole('button', { name: '4 위로' }))
    expect(codes()).toEqual(['4', '9', '8', '7', '6-1', '6-2', '5'])
    expect(screen.queryByText(/오류 \d+건/)).toBeNull()
    expect(screen.getByText(/경고 \d+건/)).toBeTruthy()
    expect(screen.getAllByText(/가는 길에 .+번 내용이 먼저 떠요/).length).toBeGreaterThan(0)
    expect(saveButton().disabled).toBe(false)

    const newIds = ['s4', 's9', 's8', 's7', 's61', 's62', 's5']
    const reordered = exampleGroup({
      spots: exampleGroup().spots.map((s) => ({ ...s, sort_order: newIds.indexOf(s.id) + 1 })),
      route_legs: [leg('s4', 's9', 'needs_check'), leg('s9', 's8'), leg('s8', 's7'), leg('s7', 's61'), leg('s61', 's62')],
    })
    getGroup.mockResolvedValue(reordered)
    fireEvent.click(saveButton())

    await waitFor(() => expect(setSpotOrder).toHaveBeenCalledWith('g1', newIds))
    expect(await screen.findByText(/순서를 저장했습니다/)).toBeTruthy()
    // 저장 직후 화면은 새 순서를 저장된 순서로 본다
    expect(codes()).toEqual(['4', '9', '8', '7', '6-1', '6-2', '5'])
    expect(screen.getByTestId('distance-diff').textContent).toBe('±0m')

    // 잠시 뒤 다시 불러온 route_legs: 첫 구간 4→9가 확인 필요
    const badge = await screen.findByText('확인 필요')
    const row = badge.closest('tr')!
    expect(row.className).toContain('op-needs-check')
    expect(within(row).getByText(/4 지점 4 → 9 지점 9/)).toBeTruthy()
    expect(getGroup.mock.calls.length).toBeGreaterThanOrEqual(2)

    // 저장 전 순서로 되돌리기 → 목록만 바뀌고 저장은 따로
    fireEvent.click(screen.getByRole('button', { name: '저장 전 순서로 되돌리기' }))
    expect(codes()).toEqual(['9', '8', '7', '6-1', '6-2', '5', '4'])
    expect(saveButton().disabled).toBe(false)
  })

  it('저장 실패는 오류로 보여 준다', async () => {
    setSpotOrder.mockRejectedValue(new Error('묶음 지점은 붙어 있어야 합니다'))
    renderPage()
    await screen.findByText('순서')
    fireEvent.click(screen.getByRole('button', { name: '9 아래로' }))
    fireEvent.click(saveButton())
    expect(await screen.findByText('저장하지 못했습니다')).toBeTruthy()
    expect(codes().slice(0, 2)).toEqual(['8', '9'])
  })

  it('경로 강제 재계산 결과를 보여 주고 다시 불러온다', async () => {
    recomputeRoutes.mockResolvedValue({ computed: 5, skipped: 0, needs_check: 1, removed: 2 })
    renderPage()
    await screen.findByText('순서')
    expect(getGroup).toHaveBeenCalledTimes(1)
    fireEvent.click(screen.getByRole('button', { name: '경로 강제 재계산' }))
    expect(await screen.findByText(/계산 5구간 · 건너뜀 0 · 확인 필요 1 · 삭제 2/)).toBeTruthy()
    expect(recomputeRoutes).toHaveBeenCalledWith('g1')
    await waitFor(() => expect(getGroup).toHaveBeenCalledTimes(2))
  })

  it('공개 지점이 2곳 미만이면 안내만 보인다', async () => {
    const g = exampleGroup()
    getGroup.mockResolvedValue({ ...g, spots: g.spots.map((s, i) => (i === 0 ? s : { ...s, status: 'draft' })), route_legs: [] })
    renderPage()
    expect(await screen.findByText('공개 지점이 2곳 이상이어야 순서를 정할 수 있습니다')).toBeTruthy()
    expect(screen.queryByRole('button', { name: '순서 저장' })).toBeNull()
  })
})
