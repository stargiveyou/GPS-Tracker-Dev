// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react'
import { MemoryRouter, Route, Routes } from 'react-router-dom'
import { ConfirmProvider, ToastProvider } from '../../components/ui'
import { ApiError, type GroupDetail } from '../../api'
import { rules } from '../../lib/rules'
import { GroupEditPage } from './GroupEditPage'

const mocks = vi.hoisted(() => ({ getGroup: vi.fn(), updateGroup: vi.fn(), uploadGroupCover: vi.fn() }))
vi.mock('../../api', async (orig) => ({ ...(await orig<typeof import('../../api')>()), api: mocks }))
const imageMocks = vi.hoisted(() => ({ shrinkImage: vi.fn() }))
vi.mock('../../lib/image', async (orig) => ({ ...(await orig<typeof import('../../lib/image')>()), shrinkImage: imageMocks.shrinkImage }))

const GID = '11111111-1111-1111-1111-111111111111'

function spot(status: 'draft' | 'active' | 'inactive', enter_radius: number | null = null) {
  return {
    id: crypto.randomUUID(), group_id: GID, sort_order: 1, code: 'x', name: 'x', summary: '', body: '',
    lat: 36.6, lng: 126.6, enter_radius, exit_radius: null, cluster_key: null, status,
    created_at: '', updated_at: '', images: [],
  }
}

const detail: GroupDetail = {
  id: GID, title: '홍성 코스', summary: '역사 산책', body: '# 소개', cover_path: 'groups/g/cover.jpg',
  status: 'draft', sort_order: 1, road_profile: 'national',
  created_at: '2026-12-01T00:00:00Z', updated_at: '2026-12-10T00:00:00Z',
  spots: [spot('active'), spot('active', 90), spot('draft'), spot('inactive', 100)],
  route_legs: [],
}

function renderPage() {
  return render(
    <MemoryRouter initialEntries={[`/groups/${GID}`]}>
      <ToastProvider>
        <ConfirmProvider>
          <Routes><Route path="/groups/:groupId" element={<GroupEditPage />} /></Routes>
        </ConfirmProvider>
      </ToastProvider>
    </MemoryRouter>,
  )
}

beforeEach(() => { mocks.getGroup.mockResolvedValue(structuredClone(detail)) })
afterEach(() => { cleanup(); vi.clearAllMocks() })

describe('GroupEditPage', () => {
  it('불러온 값, 지점 요약, 링크', async () => {
    renderPage()
    expect(((await screen.findByLabelText('제목')) as HTMLInputElement).value).toBe('홍성 코스')
    expect(mocks.getGroup).toHaveBeenCalledWith(GID)
    expect(document.body.textContent).toContain('전체 4곳 · 공개 2 · 작성 중 1 · 해제 1')
    expect(screen.getByRole('link', { name: '지점 목록' }).getAttribute('href')).toBe(`/groups/${GID}/spots`)
    expect(screen.getByRole('link', { name: '지도' }).getAttribute('href')).toBe(`/groups/${GID}/map`)
    expect(screen.getByRole('link', { name: '코스 순서' }).getAttribute('href')).toBe(`/groups/${GID}/order`)
    expect(screen.getByRole('img').getAttribute('src')).toBe('/media/groups/g/cover.jpg')
    // 도로 유형 프리셋 라벨과 기본 반경
    expect(document.body.textContent).toContain(`기본 진입 반경 ${rules.road_profiles.national.enter_radius_m}m`)
    expect(document.body.textContent).toContain('반경을 비워 둔 지점 2곳')
  })

  it('바뀐 필드만 PATCH 한다', async () => {
    mocks.updateGroup.mockImplementation(async (_id: string, patch: object) => ({ ...detail, ...patch, updated_at: '2026-12-13T00:00:00Z' }))
    renderPage()
    const save = await screen.findByRole('button', { name: '바뀐 내용 없음' }) as HTMLButtonElement
    expect(save.disabled).toBe(true)
    fireEvent.change(screen.getByLabelText(/^한 줄 설명/), { target: { value: '새 설명' } })
    fireEvent.change(screen.getByRole('combobox'), { target: { value: 'city' } })
    fireEvent.click(screen.getByRole('button', { name: '저장' }))
    await waitFor(() => expect(mocks.updateGroup).toHaveBeenCalledTimes(1))
    expect(mocks.updateGroup).toHaveBeenCalledWith(GID, { summary: '새 설명', road_profile: 'city' })
    expect(await screen.findByRole('button', { name: '바뀐 내용 없음' })).toBeTruthy()
  })

  it('도로 유형 national → highway: 진입 비움·이탈 150m 지점이 있으면 저장을 막고 지점을 보여 준다', async () => {
    const highway = rules.road_profiles.highway.enter_radius_m
    const exit = 150
    expect(exit).toBeGreaterThan(rules.road_profiles.national.enter_radius_m)
    expect(exit).toBeLessThan(highway)
    const bad = { ...spot('active'), code: '6-1', name: '홍주성', exit_radius: exit }
    mocks.getGroup.mockResolvedValue({ ...structuredClone(detail), spots: [...structuredClone(detail.spots), bad] })
    renderPage()
    const select = await screen.findByRole('combobox')
    fireEvent.change(select, { target: { value: 'city' } })
    expect(document.body.textContent).not.toContain('도로 유형을 바꿀 수 없습니다')
    fireEvent.change(select, { target: { value: 'highway' } })
    expect(document.body.textContent).toContain('도로 유형을 바꿀 수 없습니다')
    expect(document.body.textContent).toContain(`이탈 반경 ${exit}m ≤ 새 진입 반경 ${highway}m`)
    expect(screen.getByRole('link', { name: '6-1번 홍주성' }).getAttribute('href')).toBe(`/spots/${bad.id}`)
    const save = screen.getByRole('button', { name: '저장' }) as HTMLButtonElement
    expect(save.disabled).toBe(true)
    fireEvent.click(save)
    expect(mocks.updateGroup).not.toHaveBeenCalled()
    // 원래 도로 유형으로 돌리면 오류가 사라진다
    fireEvent.change(select, { target: { value: 'national' } })
    expect(document.body.textContent).not.toContain('도로 유형을 바꿀 수 없습니다')
  })

  it('제목을 비우면 저장할 수 없다', async () => {
    renderPage()
    fireEvent.change(await screen.findByLabelText(/^제목/), { target: { value: '  ' } })
    expect((screen.getByRole('button', { name: '저장' }) as HTMLButtonElement).disabled).toBe(true)
    expect(document.body.textContent).toContain('제목을 입력하세요')
  })

  it('한 줄 설명이 길면 경고 (rules.json 기준)', async () => {
    renderPage()
    const n = rules.admin_warnings.summary_max_chars
    const input = await screen.findByLabelText(/^한 줄 설명/)
    fireEvent.change(input, { target: { value: '가'.repeat(n) } })
    expect(document.body.textContent).not.toContain('잘릴 수 있습니다')
    fireEvent.change(input, { target: { value: '가'.repeat(n + 1) } })
    expect(document.body.textContent).toContain(`${n}자를 넘으면 앱에서 잘릴 수 있습니다`)
  })

  it('본문 마크다운 미리보기', async () => {
    renderPage()
    fireEvent.change(await screen.findByLabelText('본문 설명'), { target: { value: '**굵게** 글자' } })
    fireEvent.click(screen.getByRole('tab', { name: '미리보기' }))
    const preview = screen.getByTestId('body-preview')
    expect(preview.querySelector('strong')?.textContent).toBe('굵게')
  })

  it('대표 사진: 줄인 뒤 올리고 미리보기를 바꾼다', async () => {
    const small = new Blob(['x'], { type: 'image/jpeg' })
    imageMocks.shrinkImage.mockResolvedValue({ blob: small, width: 1600, height: 900, original: false })
    mocks.uploadGroupCover.mockResolvedValue({ ...detail, cover_path: 'groups/g/new.jpg' })
    renderPage()
    const file = new File([new Uint8Array(2_000_000)], 'big.png', { type: 'image/png' })
    fireEvent.change(await screen.findByLabelText('대표 사진 파일'), { target: { files: [file] } })
    await waitFor(() => expect(mocks.uploadGroupCover).toHaveBeenCalledWith(GID, small))
    expect(imageMocks.shrinkImage).toHaveBeenCalledWith(file)
    await waitFor(() => expect(screen.getByRole('img').getAttribute('src')).toBe('/media/groups/g/new.jpg'))
    expect(screen.queryByText('대표 사진이 목표 크기보다 큽니다')).toBeNull()
  })

  it('대표 사진: 서버가 목표 크기 안으로 못 맞추면(size_warning) 경고를 보여 준다', async () => {
    const small = new Blob(['x'], { type: 'image/jpeg' })
    imageMocks.shrinkImage.mockResolvedValue({ blob: small, width: 1600, height: 900, original: false })
    mocks.uploadGroupCover.mockResolvedValue({
      ...detail, cover_path: 'groups/g/new.jpg', size_warning: { bytes: 512 * 1024, target_bytes: 300 * 1024 },
    })
    renderPage()
    const file = new File([new Uint8Array(2_000_000)], 'big.jpg', { type: 'image/jpeg' })
    fireEvent.change(await screen.findByLabelText('대표 사진 파일'), { target: { files: [file] } })
    const title = await screen.findByText('대표 사진이 목표 크기보다 큽니다')
    const box = title.closest('.alert') as HTMLElement
    expect(box.className).toContain('alert-warning')
    expect(box.textContent).toContain('서버에 512KB로 저장했습니다')
    expect(box.textContent).toContain('목표 300KB')
    expect(box.textContent).toContain('앱이 받는 데이터가 늘어납니다')
    expect(screen.getByRole('img').getAttribute('src')).toBe('/media/groups/g/new.jpg')
    fireEvent.click(within(box).getByRole('button', { name: '닫기' }))
    expect(screen.queryByText('대표 사진이 목표 크기보다 큽니다')).toBeNull()
  })

  it('공개 실패: 서버 메시지를 그대로', async () => {
    const msg = '묶음 "A"의 지점이 순서상 떨어져 있습니다'
    mocks.updateGroup.mockRejectedValue(new ApiError(400, msg))
    renderPage()
    fireEvent.click(await screen.findByRole('button', { name: '공개' }))
    expect((await screen.findByRole('alert')).textContent).toContain(msg)
    expect(mocks.updateGroup).toHaveBeenCalledWith(GID, { status: 'active' })
  })

  it('해제는 확인 창을 거친다', async () => {
    mocks.getGroup.mockResolvedValue({ ...structuredClone(detail), status: 'active' })
    mocks.updateGroup.mockResolvedValue({ ...detail, status: 'inactive' })
    renderPage()
    fireEvent.click(await screen.findByRole('button', { name: '해제' }))
    const dialog = await screen.findByRole('dialog')
    fireEvent.click(within(dialog).getByRole('button', { name: '해제' }))
    await waitFor(() => expect(mocks.updateGroup).toHaveBeenCalledWith(GID, { status: 'inactive' }))
    expect(await screen.findByRole('button', { name: '다시 공개' })).toBeTruthy()
  })

  it('불러오기 실패', async () => {
    mocks.getGroup.mockRejectedValue(new ApiError(404, '코스를 찾을 수 없습니다'))
    renderPage()
    expect((await screen.findByRole('alert')).textContent).toContain('코스를 찾을 수 없습니다')
  })
})
