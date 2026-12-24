// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react'
import { MemoryRouter, Route, Routes } from 'react-router-dom'
import { ConfirmProvider, ToastProvider } from '../../components/ui'
import { ApiError, type GroupListItem } from '../../api'
import { GroupListPage } from './GroupListPage'

const mocks = vi.hoisted(() => ({
  listGroups: vi.fn(), createGroup: vi.fn(), setGroupOrder: vi.fn(), updateGroup: vi.fn(),
  deleteGroup: vi.fn(), duplicateGroup: vi.fn(),
}))
vi.mock('../../api', async (orig) => ({ ...(await orig<typeof import('../../api')>()), api: mocks }))

const ID1 = '11111111-1111-1111-1111-111111111111'
const ID2 = '22222222-2222-2222-2222-222222222222'
const ID3 = '33333333-3333-3333-3333-333333333333'

function group(id: string, title: string, status: GroupListItem['status'], extra: Partial<GroupListItem> = {}): GroupListItem {
  return {
    id, title, status, summary: '', body: '', cover_path: null, sort_order: 1, road_profile: 'national',
    created_at: '2026-12-01T00:00:00Z', updated_at: '2026-12-10T03:04:00Z', active_spots: 2, total_spots: 5, ...extra,
  }
}

function renderPage() {
  return render(
    <MemoryRouter initialEntries={['/groups']}>
      <ToastProvider>
        <ConfirmProvider>
          <Routes>
            <Route path="/groups" element={<GroupListPage />} />
            <Route path="/groups/:groupId" element={<p>편집 화면</p>} />
          </Routes>
        </ConfirmProvider>
      </ToastProvider>
    </MemoryRouter>,
  )
}

beforeEach(() => {
  mocks.listGroups.mockResolvedValue([
    group(ID1, '홍성 코스', 'active', { road_profile: 'city' }),
    group(ID2, '예산 코스', 'draft', { active_spots: 0, total_spots: 1 }),
    group(ID3, '옛 코스', 'inactive'),
  ])
})
afterEach(() => { cleanup(); vi.clearAllMocks() })

describe('GroupListPage', () => {
  it('코스 표: 제목, 상태, 도로 유형, 공개/전체 지점', async () => {
    renderPage()
    const row = (await screen.findByRole('link', { name: '홍성 코스' })).closest('tr')!
    expect(within(row).getByText('공개')).toBeTruthy()
    expect(within(row).getByText('시내')).toBeTruthy()
    expect(within(row).getByText('2 / 5')).toBeTruthy()
    // 완전 삭제는 해제된 코스에만
    expect(within(row).queryByRole('button', { name: '완전 삭제' })).toBeNull()
    const old = screen.getByRole('link', { name: '옛 코스' }).closest('tr')!
    expect(within(old).getByRole('button', { name: '완전 삭제' })).toBeTruthy()
  })

  it('완전 삭제: 코스 제목을 똑같이 입력해야 버튼이 켜지고 deleteGroup(id, 제목)', async () => {
    mocks.deleteGroup.mockResolvedValue({ ok: true })
    renderPage()
    const old = (await screen.findByRole('link', { name: '옛 코스' })).closest('tr')!
    fireEvent.click(within(old).getByRole('button', { name: '완전 삭제' }))
    const dialog = await screen.findByRole('dialog')
    const confirmBtn = within(dialog).getByRole('button', { name: '완전 삭제' }) as HTMLButtonElement
    const input = within(dialog).getByRole('textbox')
    expect(confirmBtn.disabled).toBe(true)
    fireEvent.change(input, { target: { value: '옛 코스 ' } })
    expect(confirmBtn.disabled).toBe(true)
    fireEvent.change(input, { target: { value: '옛 코스' } })
    expect(confirmBtn.disabled).toBe(false)
    fireEvent.click(confirmBtn)
    await waitFor(() => expect(mocks.deleteGroup).toHaveBeenCalledWith(ID3, '옛 코스'))
    expect(mocks.listGroups).toHaveBeenCalledTimes(2)
  })

  it('삭제 취소하면 부르지 않는다', async () => {
    renderPage()
    const old = (await screen.findByRole('link', { name: '옛 코스' })).closest('tr')!
    fireEvent.click(within(old).getByRole('button', { name: '완전 삭제' }))
    fireEvent.click(within(await screen.findByRole('dialog')).getByRole('button', { name: '취소' }))
    await waitFor(() => expect(screen.queryByRole('dialog')).toBeNull())
    expect(mocks.deleteGroup).not.toHaveBeenCalled()
  })

  it('공개 조건 실패: 서버 오류 메시지를 그대로 보여 준다', async () => {
    const msg = '코스를 공개하려면 공개된 지점이 2곳 이상 있어야 합니다 (지금 0곳)'
    mocks.updateGroup.mockRejectedValue(new ApiError(400, msg))
    renderPage()
    const row = (await screen.findByRole('link', { name: '예산 코스' })).closest('tr')!
    fireEvent.click(within(row).getByRole('button', { name: '공개' }))
    expect((await screen.findByRole('alert')).textContent).toContain(msg)
    expect(mocks.updateGroup).toHaveBeenCalledWith(ID2, { status: 'active' })
  })

  it('해제는 확인 뒤 status=inactive', async () => {
    mocks.updateGroup.mockResolvedValue(group(ID1, '홍성 코스', 'inactive'))
    renderPage()
    const row = (await screen.findByRole('link', { name: '홍성 코스' })).closest('tr')!
    fireEvent.click(within(row).getByRole('button', { name: '해제' }))
    const dialog = await screen.findByRole('dialog')
    expect(dialog.textContent).toContain('앱에서 사라집니다')
    fireEvent.click(within(dialog).getByRole('button', { name: '해제' }))
    await waitFor(() => expect(mocks.updateGroup).toHaveBeenCalledWith(ID1, { status: 'inactive' }))
  })

  it('다시 공개', async () => {
    mocks.updateGroup.mockResolvedValue(group(ID3, '옛 코스', 'active'))
    renderPage()
    const row = (await screen.findByRole('link', { name: '옛 코스' })).closest('tr')!
    fireEvent.click(within(row).getByRole('button', { name: '다시 공개' }))
    await waitFor(() => expect(mocks.updateGroup).toHaveBeenCalledWith(ID3, { status: 'active' }))
  })

  it('앱 홈 순서: 아래로 옮기고 저장하면 모든 코스 id를 새 순서로', async () => {
    mocks.setGroupOrder.mockResolvedValue({ ok: true })
    renderPage()
    await screen.findByRole('link', { name: '홍성 코스' })
    expect(screen.queryByRole('button', { name: '순서 저장' })).toBeNull()
    fireEvent.click(screen.getByRole('button', { name: '홍성 코스 아래로' }))
    const links = screen.getAllByRole('link').map((a) => a.textContent)
    expect(links).toEqual(['예산 코스', '홍성 코스', '옛 코스'])
    fireEvent.click(screen.getByRole('button', { name: '순서 저장' }))
    await waitFor(() => expect(mocks.setGroupOrder).toHaveBeenCalledWith([ID2, ID1, ID3]))
  })

  it('순서 바꾸기 전으로', async () => {
    renderPage()
    await screen.findByRole('link', { name: '홍성 코스' })
    fireEvent.click(screen.getByRole('button', { name: '옛 코스 위로' }))
    fireEvent.click(screen.getByRole('button', { name: '바꾸기 전으로' }))
    expect(screen.getAllByRole('link').map((a) => a.textContent)).toEqual(['홍성 코스', '예산 코스', '옛 코스'])
    expect(screen.queryByRole('button', { name: '순서 저장' })).toBeNull()
  })

  it('복제하면 새 코스 편집 화면으로', async () => {
    mocks.duplicateGroup.mockResolvedValue({ id: '44444444-4444-4444-4444-444444444444' })
    renderPage()
    const row = (await screen.findByRole('link', { name: '홍성 코스' })).closest('tr')!
    fireEvent.click(within(row).getByRole('button', { name: '복제' }))
    expect(await screen.findByText('편집 화면')).toBeTruthy()
    expect(mocks.duplicateGroup).toHaveBeenCalledWith(ID1)
  })

  it('새 코스 추가: 제목과 도로 유형', async () => {
    mocks.createGroup.mockResolvedValue(group(ID2, '새 코스', 'draft'))
    renderPage()
    fireEvent.click(await screen.findByRole('button', { name: '새 코스 추가' }))
    const dialog = await screen.findByRole('dialog')
    fireEvent.change(within(dialog).getByLabelText('제목'), { target: { value: ' 새 코스 ' } })
    fireEvent.change(within(dialog).getByRole('combobox'), { target: { value: 'highway' } })
    expect(dialog.textContent).toContain('기본 진입 반경')
    fireEvent.click(within(dialog).getByRole('button', { name: '추가' }))
    await waitFor(() => expect(mocks.createGroup).toHaveBeenCalledWith({ title: '새 코스', road_profile: 'highway' }))
    expect(await screen.findByText('편집 화면')).toBeTruthy()
  })
})
