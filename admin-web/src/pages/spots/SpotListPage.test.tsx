// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react'
import { MemoryRouter, Route, Routes } from 'react-router-dom'
import { ConfirmProvider } from '../../components/ui/ConfirmDialog'
import { ToastProvider } from '../../components/ui/Toast'
import { rules } from '../../lib/rules'
import { SpotListPage } from './index'
import { makeGroup } from './testFixtures'

const mocks = vi.hoisted(() => ({
  api: { getGroup: vi.fn(), updateSpot: vi.fn(), deleteSpot: vi.fn() },
}))
vi.mock('../../api', async (importOriginal) => {
  const real = await importOriginal<typeof import('../../api')>()
  return { ...real, api: mocks.api }
})

function renderList(path = '/groups/g1/spots') {
  return render(
    <MemoryRouter initialEntries={[path]}>
      <ToastProvider>
        <ConfirmProvider>
          <Routes>
            <Route path="/groups/:groupId/spots" element={<SpotListPage />} />
          </Routes>
        </ConfirmProvider>
      </ToastProvider>
    </MemoryRouter>,
  )
}

const row = (code: string) => screen.getByTestId(`spot-row-${code}`)
const dialog = () => screen.getByRole('dialog')

let group = makeGroup()
beforeEach(() => {
  group = makeGroup()
  // 서버처럼 부를 때마다 새 객체를 돌려준다 (같은 객체를 고쳐 돌려주면 React가 바뀐 줄 모른다)
  mocks.api.getGroup.mockImplementation(async () => structuredClone(group))
  mocks.api.updateSpot.mockImplementation(async (id: string, patch: object) => {
    const s = group.spots.find((x) => x.id === id)!
    Object.assign(s, patch)
    return { ...s }
  })
  mocks.api.deleteSpot.mockImplementation(async (id: string) => {
    group.spots = group.spots.filter((s) => s.id !== id)
    return { ok: true }
  })
})
afterEach(() => { cleanup(); vi.clearAllMocks() })

describe('지점 목록', () => {
  it('표: 코스 순서, 실효 반경, 묶음, 사진 수', async () => {
    renderList()
    await screen.findByTestId('spot-row-4')
    const preset = rules.road_profiles.national.enter_radius_m
    const r4 = within(row('4'))
    expect(r4.getByText(`프리셋 ${preset}m`)).toBeTruthy()
    expect(r4.getByText(`자동 ${Math.round(preset * rules.exit_radius_ratio)}m`)).toBeTruthy()
    expect(within(row('7')).getByText('80m')).toBeTruthy()
    expect(within(row('5')).getByText('north')).toBeTruthy()
    expect(within(row('8')).getByText('200m')).toBeTruthy()
    // 공개 지점만 코스 순서가 있다
    expect(row('5').querySelector('td')!.textContent).toBe('3')
    expect(row('8').querySelector('td')!.textContent).toBe('-')
    expect(row('9').querySelectorAll('td')[7].textContent).toBe('1')
  })

  it('상태 필터', async () => {
    renderList()
    await screen.findByTestId('spot-row-4')
    fireEvent.click(screen.getByRole('button', { name: '해제 1' }))
    expect(screen.queryByTestId('spot-row-4')).toBeNull()
    expect(row('9')).toBeTruthy()
    fireEvent.click(screen.getByRole('button', { name: '공개 3' }))
    expect(screen.getAllByTestId(/spot-row-/)).toHaveLength(3)
    fireEvent.click(screen.getByRole('button', { name: '전체 5' }))
    expect(screen.getAllByTestId(/spot-row-/)).toHaveLength(5)
  })

  it('행에서 해제: 앱에서 사라진다고 확인한다', async () => {
    renderList()
    await screen.findByTestId('spot-row-4')
    fireEvent.click(within(row('4')).getByRole('button', { name: '해제' }))
    expect(within(dialog()).getByText(/앱에서 사라집니다/)).toBeTruthy()
    fireEvent.click(within(dialog()).getByRole('button', { name: '해제' }))
    await waitFor(() => expect(mocks.api.updateSpot).toHaveBeenCalledWith('s4', { status: 'inactive' }))
    await waitFor(() => expect(within(row('4')).getByRole('button', { name: '다시 공개' })).toBeTruthy())
    expect(within(row('4')).getByText('해제')).toBeTruthy()
  })

  it('행에서 공개: 진입 반경이 겹치면 경고를 보여 주고 확인 후 공개', async () => {
    // 8번을 4번 바로 옆으로 옮겨 겹치게 한다
    Object.assign(group.spots[3], { lat: 36.5180, lng: 126.5971 })
    renderList()
    await screen.findByTestId('spot-row-8')
    fireEvent.click(within(row('8')).getByRole('button', { name: '공개' }))
    expect(within(dialog()).getByText(/4번과 \d+m 떨어져 진입 반경이 겹칩니다/)).toBeTruthy()
    fireEvent.click(within(dialog()).getByRole('button', { name: '경고를 확인했고 공개' }))
    await waitFor(() => expect(mocks.api.updateSpot).toHaveBeenCalledWith('s8', { status: 'active' }))
  })

  it('완전 삭제는 지점 번호를 다시 입력해야 한다', async () => {
    renderList()
    await screen.findByTestId('spot-row-9')
    fireEvent.click(within(row('9')).getByRole('button', { name: '완전 삭제' }))
    const ok = within(dialog()).getByRole('button', { name: '완전 삭제' }) as HTMLButtonElement
    expect(ok.disabled).toBe(true)
    fireEvent.change(within(dialog()).getByRole('textbox'), { target: { value: '9' } })
    fireEvent.click(ok)
    await waitFor(() => expect(screen.queryByTestId('spot-row-9')).toBeNull())
    expect(mocks.api.deleteSpot).toHaveBeenCalledWith('s9', '9')
  })

  it('새 지점 버튼', async () => {
    renderList()
    await screen.findByTestId('spot-row-4')
    expect(screen.getByRole('link', { name: '새 지점' }).getAttribute('href')).toBe('/groups/g1/spots/new')
  })
})

