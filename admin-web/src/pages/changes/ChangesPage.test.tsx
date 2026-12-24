// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react'
import { MemoryRouter, Route, Routes, useLocation } from 'react-router-dom'
import { ConfirmProvider, ToastProvider } from '../../components/ui'
import { ApiError, type Change } from '../../api'
import { ChangesPage } from './ChangesPage'

const mocks = vi.hoisted(() => ({ listGroups: vi.fn(), listChanges: vi.fn(), updateGroup: vi.fn(), updateSpot: vi.fn(), getGroup: vi.fn() }))
vi.mock('../../api', async (orig) => ({ ...(await orig<typeof import('../../api')>()), api: mocks }))

const G1 = '11111111-1111-1111-1111-111111111111'
const G2 = '22222222-2222-2222-2222-222222222222'
const S1 = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'

const spotBefore = {
  id: S1, group_id: G1, sort_order: 2, code: '5', name: '옛 이름', summary: '', body: '', lat: 36.6, lng: 126.6,
  enter_radius: null, exit_radius: null, cluster_key: null, status: 'active', created_at: 'c', updated_at: 'u1',
}
const groupBefore = { id: G1, title: '홍성', summary: '', body: '', cover_path: null, status: 'active', sort_order: 1, road_profile: 'national', created_at: 'c', updated_at: 'u1' }

const changes: Change[] = [
  {
    id: '30', entity: 'spot', entity_id: S1, group_id: G1, action: 'update', actor: 'admin@example.com', at: '2026-12-13T02:00:00Z',
    before: spotBefore, after: { ...spotBefore, name: '새 이름', lat: 36.7, sort_order: 4, updated_at: 'u2' },
  },
  {
    id: '20', entity: 'group', entity_id: G1, group_id: G1, action: 'update', actor: 'admin@example.com', at: '2026-12-13T01:00:00Z',
    before: groupBefore, after: { ...groupBefore, title: '홍성 역사 코스', updated_at: 'u2' },
  },
  {
    id: '10', entity: 'image', entity_id: 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', group_id: G1, action: 'insert', actor: 'admin@example.com',
    at: '2026-12-12T01:00:00Z', before: null, after: { id: 'b', spot_id: S1, path: 'spots/a/1.jpg', caption: '정문' },
  },
]

function LocationProbe() {
  const loc = useLocation()
  return <output data-testid="loc">{loc.pathname + loc.search}</output>
}

function renderPage(url = '/changes') {
  return render(
    <MemoryRouter initialEntries={[url]}>
      <ToastProvider>
        <ConfirmProvider>
          <Routes><Route path="/changes" element={<><ChangesPage /><LocationProbe /></>} /></Routes>
        </ConfirmProvider>
      </ToastProvider>
    </MemoryRouter>,
  )
}

const rowOf = (text: string) => screen.getByText((_, el) => el?.tagName === 'TD' && !!el.textContent?.includes(text)).closest('tr')!

beforeEach(() => {
  mocks.listGroups.mockResolvedValue([{ id: G1, title: '홍성' }, { id: G2, title: '예산' }])
  mocks.listChanges.mockResolvedValue(changes)
})
afterEach(() => { cleanup(); vi.clearAllMocks() })

describe('ChangesPage', () => {
  it('최신순 표: 관리자, 대상, 동작', async () => {
    renderPage()
    await screen.findByText(/지점 5 새 이름/)
    expect(mocks.listChanges).toHaveBeenCalledWith({ group_id: undefined, limit: 50 })
    const r = rowOf('지점 5 새 이름')
    expect(r.textContent).toContain('admin@example.com')
    expect(r.textContent).toContain('수정: 순서, 이름, 위도')
    expect(rowOf('코스 "홍성 역사 코스"').textContent).toContain('수정: 제목')
  })

  it('펼치면 바뀐 필드만 비교한다', async () => {
    renderPage()
    await screen.findByText(/지점 5 새 이름/)
    fireEvent.click(rowOf('지점 5 새 이름'))
    const diff = screen.getByRole('columnheader', { name: '필드' }).closest('table')!
    const fields = within(diff).getAllByRole('rowheader').map((th) => th.textContent)
    expect(fields).toEqual(['순서', '이름', '위도'])
    expect(diff.textContent).toContain('옛 이름')
    expect(diff.textContent).not.toContain('고친 시각')
  })

  it('지점 되돌리기: 확인 창에 바뀔 값, updateSpot에는 편집 가능한 필드의 이전 값만', async () => {
    mocks.updateSpot.mockResolvedValue({})
    renderPage()
    await screen.findByText(/지점 5 새 이름/)
    fireEvent.click(rowOf('지점 5 새 이름'))
    expect(document.body.textContent).toContain('순서은(는) 되돌리지 않습니다')
    fireEvent.click(screen.getByRole('button', { name: '이전 값으로 되돌리기' }))
    const dialog = await screen.findByRole('dialog')
    expect(dialog.textContent).toContain('새 이름')
    expect(dialog.textContent).toContain('옛 이름')
    expect(dialog.textContent).toContain('36.6')
    expect(mocks.updateSpot).not.toHaveBeenCalled()
    fireEvent.click(within(dialog).getByRole('button', { name: '되돌리기' }))
    await waitFor(() => expect(mocks.updateSpot).toHaveBeenCalledWith(S1, { name: '옛 이름', lat: 36.6 }))
    expect(mocks.updateGroup).not.toHaveBeenCalled()
    await waitFor(() => expect(mocks.listChanges).toHaveBeenCalledTimes(2))
  })

  it('코스 되돌리기는 updateGroup', async () => {
    mocks.updateGroup.mockResolvedValue({})
    renderPage()
    await screen.findByText(/지점 5 새 이름/)
    fireEvent.click(rowOf('코스 "홍성 역사 코스"'))
    fireEvent.click(screen.getByRole('button', { name: '이전 값으로 되돌리기' }))
    fireEvent.click(within(await screen.findByRole('dialog')).getByRole('button', { name: '되돌리기' }))
    await waitFor(() => expect(mocks.updateGroup).toHaveBeenCalledWith(G1, { title: '홍성' }))
  })

  it('되돌리기 실패는 서버 메시지 그대로', async () => {
    mocks.updateSpot.mockRejectedValue(new ApiError(409, '같은 코스에 같은 번호의 지점이 있습니다'))
    renderPage()
    await screen.findByText(/지점 5 새 이름/)
    fireEvent.click(rowOf('지점 5 새 이름'))
    fireEvent.click(screen.getByRole('button', { name: '이전 값으로 되돌리기' }))
    fireEvent.click(within(await screen.findByRole('dialog')).getByRole('button', { name: '되돌리기' }))
    expect((await screen.findByRole('alert')).textContent).toContain('같은 코스에 같은 번호의 지점이 있습니다')
  })

  it('사진은 되돌릴 수 없다: 버튼 비활성과 이유', async () => {
    renderPage()
    await screen.findByText(/지점 5 새 이름/)
    fireEvent.click(rowOf('사진 (정문)'))
    expect((screen.getByRole('button', { name: '이전 값으로 되돌리기' }) as HTMLButtonElement).disabled).toBe(true)
    expect(document.body.textContent).toContain('사진 변경은 되돌릴 수 없습니다')
  })

  it('삭제된 대상은 비활성', async () => {
    mocks.listChanges.mockResolvedValue([
      { ...changes[0], id: '40', action: 'delete', before: spotBefore, after: null },
      changes[0],
    ])
    renderPage()
    await screen.findAllByText(/지점 5/)
    const rows = screen.getAllByRole('button', { name: '펼치기' })
    fireEvent.click(rows[1])
    expect((screen.getByRole('button', { name: '이전 값으로 되돌리기' }) as HTMLButtonElement).disabled).toBe(true)
    expect(document.body.textContent).toContain('대상이 삭제되어 되돌릴 수 없습니다')
  })

  it('코스 필터: 주소의 group_id로 부르고, 드롭다운으로 바꾼다', async () => {
    renderPage(`/changes?group_id=${G1}`)
    await screen.findByText(/지점 5 새 이름/)
    expect(mocks.listChanges).toHaveBeenCalledWith({ group_id: G1, limit: 50 })
    const select = screen.getByLabelText('코스 선택') as HTMLSelectElement
    await waitFor(() => expect(select.value).toBe(G1))
    fireEvent.change(select, { target: { value: G2 } })
    await waitFor(() => expect(mocks.listChanges).toHaveBeenLastCalledWith({ group_id: G2, limit: 50 }))
    expect(screen.getByTestId('loc').textContent).toBe(`/changes?group_id=${G2}`)
    fireEvent.change(select, { target: { value: '' } })
    await waitFor(() => expect(mocks.listChanges).toHaveBeenLastCalledWith({ group_id: undefined, limit: 50 }))
  })
})

describe('ChangesPage 상태 되돌리기', () => {
  const S2 = 'cccccccc-cccc-cccc-cccc-cccccccccccc'
  // S1에서 약 25m 떨어진 공개 지점 (진입 반경이 겹친다)
  const near = { ...spotBefore, id: S2, code: '6-2', name: '옆 지점', lat: 36.60009, lng: 126.6, status: 'active', images: [] }
  const statusChange = (from: string, to: string): Change => ({
    id: '50', entity: 'spot', entity_id: S1, group_id: G1, action: 'update', actor: 'admin@example.com', at: '2026-12-13T03:00:00Z',
    before: { ...spotBefore, status: from }, after: { ...spotBefore, status: to, updated_at: 'u3' },
  })
  const groupDetail = (spots: object[]) => ({ ...groupBefore, route_legs: [], spots })
  const openRevert = async () => {
    renderPage()
    await screen.findByText(/지점 5 옛 이름/)
    fireEvent.click(rowOf('지점 5 옛 이름'))
    fireEvent.click(screen.getByRole('button', { name: '이전 값으로 되돌리기' }))
  }

  it('active → 다른 상태: 확인 창에 앱에서 사라진다는 문구', async () => {
    mocks.listChanges.mockResolvedValue([statusChange('inactive', 'active')])
    mocks.getGroup.mockResolvedValue(groupDetail([{ ...spotBefore, status: 'active', images: [] }]))
    mocks.updateSpot.mockResolvedValue({})
    await openRevert()
    const dialog = await screen.findByRole('dialog')
    expect(mocks.getGroup).toHaveBeenCalledWith(G1)
    expect(dialog.textContent).toContain('앱에서 사라집니다')
    fireEvent.click(within(dialog).getByRole('button', { name: '되돌리기' }))
    await waitFor(() => expect(mocks.updateSpot).toHaveBeenCalledWith(S1, { status: 'inactive' }))
  })

  it('active로 돌아가는데 checkSpot 오류(같은 번호)면 막고 이유를 보여 준다', async () => {
    mocks.listChanges.mockResolvedValue([statusChange('active', 'inactive')])
    mocks.getGroup.mockResolvedValue(groupDetail([
      { ...spotBefore, status: 'inactive', images: [] },
      { ...near, code: '5', lat: 36.7 },
    ]))
    await openRevert()
    const alert = await screen.findByRole('alert')
    expect(alert.textContent).toContain('5번을 공개할 수 없습니다')
    expect(alert.textContent).toContain('번호 5 지점이 이미 있습니다')
    expect(screen.queryByRole('dialog')).toBeNull()
    expect(mocks.updateSpot).not.toHaveBeenCalled()
  })

  it('active로 돌아가는데 경고(반경 겹침)가 있으면 확인 창에 보여 준다', async () => {
    mocks.listChanges.mockResolvedValue([statusChange('active', 'inactive')])
    mocks.getGroup.mockResolvedValue(groupDetail([{ ...spotBefore, status: 'inactive', images: [] }, near]))
    mocks.updateSpot.mockResolvedValue({})
    await openRevert()
    const dialog = await screen.findByRole('dialog')
    expect(dialog.textContent).toContain('6-2번과')
    expect(dialog.textContent).toContain('코스 맨 끝 순서로 갑니다')
    fireEvent.click(within(dialog).getByRole('button', { name: '경고를 확인했고 되돌리기' }))
    await waitFor(() => expect(mocks.updateSpot).toHaveBeenCalledWith(S1, { status: 'active' }))
  })

  it('코스를 active로 되돌리기: 서버 공개 조건 메시지를 그대로', async () => {
    const msg = '공개 지점이 없는 코스는 공개할 수 없습니다'
    mocks.listChanges.mockResolvedValue([{
      id: '60', entity: 'group', entity_id: G1, group_id: G1, action: 'update', actor: 'admin@example.com', at: '2026-12-13T03:00:00Z',
      before: groupBefore, after: { ...groupBefore, status: 'inactive', updated_at: 'u3' },
    }])
    mocks.listGroups.mockResolvedValue([{ ...groupBefore, status: 'inactive' }])
    mocks.updateGroup.mockRejectedValue(new ApiError(400, msg))
    renderPage()
    await screen.findByText(/코스 "홍성"/)
    fireEvent.click(rowOf('코스 "홍성"'))
    fireEvent.click(screen.getByRole('button', { name: '이전 값으로 되돌리기' }))
    const dialog = await screen.findByRole('dialog')
    expect(dialog.textContent).toContain('공개 조건은 서버가 검사')
    expect(mocks.getGroup).not.toHaveBeenCalled()
    fireEvent.click(within(dialog).getByRole('button', { name: '되돌리기' }))
    await waitFor(() => expect(mocks.updateGroup).toHaveBeenCalledWith(G1, { status: 'active' }))
    expect((await screen.findByRole('alert')).textContent).toContain(msg)
  })
})
