// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { cleanup, fireEvent, render, screen, waitFor, within } from '@testing-library/react'
import { MemoryRouter, Route, Routes, useLocation } from 'react-router-dom'
import { ApiError } from '../../api/client'
import { rules } from '../../lib/rules'
import { ConfirmProvider } from '../../components/ui/ConfirmDialog'
import { ToastProvider } from '../../components/ui/Toast'
import { SpotEditPage } from './index'
import { makeGroup, spot } from './testFixtures'

const mocks = vi.hoisted(() => ({
  api: {
    getSpot: vi.fn(), getGroup: vi.fn(), createSpot: vi.fn(), updateSpot: vi.fn(), deleteSpot: vi.fn(),
    uploadSpotImage: vi.fn(), updateImage: vi.fn(), deleteImage: vi.fn(), resolveLink: vi.fn(),
  },
  shrinkImage: vi.fn(),
}))

vi.mock('../../api', async (importOriginal) => {
  const real = await importOriginal<typeof import('../../api')>()
  return { ...real, api: mocks.api }
})

vi.mock('../../lib/image', async (importOriginal) => {
  const real = await importOriginal<typeof import('../../lib/image')>()
  return { ...real, shrinkImage: mocks.shrinkImage }
})

vi.mock('../../components/KakaoMap', () => ({
  KakaoMap: ({ onClick }: { onClick?: (p: { lat: number; lng: number }) => void }) => (
    <button type="button" onClick={() => onClick?.({ lat: 36.6, lng: 126.7 })}>지도 클릭</button>
  ),
  useOverlays: () => {},
  toLatLng: (p: unknown) => p,
  fromLatLng: (p: unknown) => p,
  fitToPoints: () => {},
  STATUS_COLORS: { draft: '#888', active: '#0a0', inactive: '#a00' },
  DEFAULT_CENTER: { lat: 36.5, lng: 127.8 },
  DEFAULT_LEVEL: 12,
}))

function Where() {
  const loc = useLocation()
  return <div data-testid="where">{loc.pathname}</div>
}

function renderAt(path: string) {
  return render(
    <MemoryRouter initialEntries={[path]}>
      <ToastProvider>
        <ConfirmProvider>
          <Routes>
            <Route path="/groups/:groupId/spots/new" element={<SpotEditPage />} />
            <Route path="/spots/:spotId" element={<SpotEditPage />} />
            <Route path="/groups/:groupId/spots" element={<div>목록 화면</div>} />
          </Routes>
          <Where />
        </ConfirmProvider>
      </ToastProvider>
    </MemoryRouter>,
  )
}

const input = (label: RegExp) => screen.getByLabelText(label) as HTMLInputElement
const type = (label: RegExp, value: string) => fireEvent.change(input(label), { target: { value } })
const dialog = () => screen.getByRole('dialog')
/** 저장 버튼은 위(제목 줄)와 아래 두 곳에 있다 */
const save = (name: string) => screen.getAllByRole('button', { name })[0]

let group = makeGroup()
beforeEach(() => {
  group = makeGroup()
  mocks.api.getGroup.mockImplementation(async () => structuredClone(group))
  mocks.api.getSpot.mockImplementation(async (id: string) => structuredClone(group.spots.find((s) => s.id === id)))
  mocks.api.updateSpot.mockImplementation(async (id: string, patch: object) => ({ ...group.spots.find((s) => s.id === id), ...patch, images: undefined }))
  mocks.api.createSpot.mockImplementation(async (_g: string, body: object) => ({ ...spot({ id: 'new1', code: '', lat: 0, lng: 0 }), ...body, status: 'draft' }))
  mocks.api.deleteSpot.mockResolvedValue({ ok: true })
})
afterEach(() => { cleanup(); vi.clearAllMocks() })

describe('새 지점', () => {
  it('오류가 있으면 저장하지 않고 입력 칸 옆에 보여 준다', async () => {
    renderAt('/groups/g1/spots/new')
    fireEvent.click((await screen.findAllByRole('button', { name: '새 지점 저장' }))[0])
    expect(await screen.findByText(/오류 3건 \(저장할 수 없습니다\)/)).toBeTruthy()
    expect(screen.getAllByText('번호가 필요합니다').length).toBeGreaterThanOrEqual(2) // 목록 + 입력 칸 옆
    expect(mocks.api.createSpot).not.toHaveBeenCalled()
  })

  it('번호 중복은 오류', async () => {
    renderAt('/groups/g1/spots/new')
    await screen.findAllByRole('button', { name: '새 지점 저장' })
    type(/^번호/, '7')
    type(/^이름/, '새 곳')
    type(/^위도/, '36.6')
    type(/^경도/, '126.7')
    fireEvent.click(save('새 지점 저장'))
    expect((await screen.findAllByText('이 코스에 번호 7 지점이 이미 있습니다')).length).toBeGreaterThan(0)
    expect(mocks.api.createSpot).not.toHaveBeenCalled()
  })

  it('붙여 넣은 좌표로 저장: 빈 반경은 null로 보내고 편집 주소로 이동', async () => {
    renderAt('/groups/g1/spots/new')
    await screen.findAllByRole('button', { name: '새 지점 저장' })
    expect(screen.getByText('새 지점은 먼저 저장한 뒤에 사진을 올릴 수 있습니다.')).toBeTruthy()
    type(/^번호/, '10')
    type(/^이름/, '새 전망대')
    fireEvent.change(screen.getByLabelText('좌표 붙여 넣기'), { target: { value: '36.6, 126.7' } })
    fireEvent.click(screen.getByRole('button', { name: '좌표로 바꾸기' }))
    await waitFor(() => expect(input(/^위도/).value).toBe('36.600000'))
    expect(input(/^경도/).value).toBe('126.700000')
    fireEvent.click(save('새 지점 저장'))
    await waitFor(() => expect(mocks.api.createSpot).toHaveBeenCalledTimes(1))
    expect(mocks.api.createSpot).toHaveBeenCalledWith('g1', {
      code: '10', name: '새 전망대', lat: 36.6, lng: 126.7, summary: '', body: '',
      enter_radius: null, exit_radius: null, cluster_key: null,
    })
    await waitFor(() => expect(screen.getByTestId('where').textContent).toBe('/spots/new1'))
  })

  it('경고는 확인 창에서 확인해야 저장된다', async () => {
    renderAt('/groups/g1/spots/new')
    await screen.findAllByRole('button', { name: '새 지점 저장' })
    type(/^번호/, '4-1')
    type(/^이름/, '사거리 옆')
    type(/^위도/, '36.5180')
    type(/^경도/, '126.5971')
    fireEvent.click(save('새 지점 저장'))
    expect(within(dialog()).getByText(/4번과 \d+m 떨어져 진입 반경이 겹칩니다/)).toBeTruthy()
    fireEvent.click(within(dialog()).getByRole('button', { name: '취소' }))
    await waitFor(() => expect(screen.queryByRole('dialog')).toBeNull())
    expect(mocks.api.createSpot).not.toHaveBeenCalled()

    fireEvent.click(save('새 지점 저장'))
    fireEvent.click(within(dialog()).getByRole('button', { name: '경고를 확인했고 저장' }))
    await waitFor(() => expect(mocks.api.createSpot).toHaveBeenCalledTimes(1))
  })

  it('짧은 Plus Code는 코스 투어 구역 중심을 기준으로 풀고, 실패하면 지도에서 찍으라고 안내', async () => {
    renderAt('/groups/g1/spots/new')
    await screen.findAllByRole('button', { name: '새 지점 저장' })
    const paste = screen.getByLabelText('좌표 붙여 넣기')
    fireEvent.change(paste, { target: { value: 'GH8V+4HG' } })
    fireEvent.keyDown(paste, { key: 'Enter' })
    await waitFor(() => expect(Number(input(/^위도/).value)).toBeCloseTo(36.515313, 5))
    expect(Number(input(/^경도/).value)).toBeCloseTo(126.593953, 5)
    expect(screen.getByText(/Plus Code 8Q88GH8V\+4HG/)).toBeTruthy()

    fireEvent.change(paste, { target: { value: '아무 글자' } })
    fireEvent.click(screen.getByRole('button', { name: '좌표로 바꾸기' }))
    expect((await screen.findByRole('alert')).textContent).toContain('지도에서 직접 찍어 주세요')
  })

  it('구글 링크는 서버 resolveLink로 따라간다', async () => {
    mocks.api.resolveLink.mockResolvedValue({ final_url: 'https://www.google.com/maps/place/x/@36.516687,126.598641,17z' })
    renderAt('/groups/g1/spots/new')
    await screen.findAllByRole('button', { name: '새 지점 저장' })
    fireEvent.change(screen.getByLabelText('좌표 붙여 넣기'), { target: { value: 'https://maps.app.goo.gl/abc' } })
    fireEvent.click(screen.getByRole('button', { name: '좌표로 바꾸기' }))
    await waitFor(() => expect(input(/^위도/).value).toBe('36.516687'))
    expect(mocks.api.resolveLink).toHaveBeenCalledWith('https://maps.app.goo.gl/abc')
  })

  it('지도를 누르면 좌표가 들어간다', async () => {
    renderAt('/groups/g1/spots/new')
    fireEvent.click(await screen.findByRole('button', { name: '지도 클릭' }))
    expect(input(/^위도/).value).toBe('36.600000')
    expect(input(/^경도/).value).toBe('126.700000')
  })
})

describe('지점 편집', () => {
  it('바뀐 필드만 PATCH 한다', async () => {
    renderAt('/spots/s5')
    await screen.findAllByRole('button', { name: '저장' })
    expect((save('저장') as HTMLButtonElement).disabled).toBe(true)
    type(/^이름/, '북쪽 쉼터 2')
    fireEvent.click(save('저장'))
    await waitFor(() => expect(mocks.api.updateSpot).toHaveBeenCalledTimes(1))
    expect(mocks.api.updateSpot).toHaveBeenCalledWith('s5', { name: '북쪽 쉼터 2' })
  })

  it('진입 반경을 비우면 null(프리셋)로 보낸다', async () => {
    renderAt('/spots/s8')
    await screen.findAllByRole('button', { name: '저장' })
    expect(input(/^진입 반경 \(m\)/).value).toBe('100')
    fireEvent.click(screen.getByRole('button', { name: '프리셋 사용' }))
    type(/^이탈 반경 \(m\)/, '')
    fireEvent.click(save('저장'))
    await waitFor(() => expect(mocks.api.updateSpot).toHaveBeenCalledTimes(1))
    expect(mocks.api.updateSpot).toHaveBeenCalledWith('s8', { enter_radius: null, exit_radius: null })
  })

  it('반경 범위·이탈 반경 오류는 저장을 막는다', async () => {
    renderAt('/spots/s8')
    await screen.findAllByRole('button', { name: '저장' })
    type(/^진입 반경 \(m\)/, '10')
    fireEvent.click(save('저장'))
    const { min, max } = rules.enter_radius_range_m
    expect((await screen.findAllByText(`진입 반경은 ${min}~${max}m여야 합니다`)).length).toBeGreaterThan(0)
    type(/^진입 반경 \(m\)/, '250')
    fireEvent.click(save('저장'))
    expect((await screen.findAllByText(/이탈 반경은 진입 반경\(250m\)보다 커야 합니다/)).length).toBeGreaterThan(0)
    expect(mocks.api.updateSpot).not.toHaveBeenCalled()
  })

  it('서버 오류(constraint)는 해당 입력 옆에 보여 준다', async () => {
    mocks.api.updateSpot.mockRejectedValueOnce(new ApiError(409, '이 코스에 같은 번호의 지점이 이미 있습니다', undefined, 'spots_code_uniq'))
    renderAt('/spots/s8')
    await screen.findAllByRole('button', { name: '저장' })
    type(/^번호/, '8-1')
    fireEvent.click(save('저장'))
    await waitFor(() => expect(mocks.api.updateSpot).toHaveBeenCalled())
    const codeField = input(/^번호/).closest('label')!
    expect(await within(codeField).findByText('이 코스에 같은 번호의 지점이 이미 있습니다')).toBeTruthy()
    // 번호를 고치면 그 칸의 서버 오류가 사라진다
    type(/^번호/, '8-2')
    expect(within(codeField).queryByText('이 코스에 같은 번호의 지점이 이미 있습니다')).toBeNull()
  })

  it('상태를 공개에서 해제로 바꿔 저장하면 앱에서 사라진다고 확인한다', async () => {
    renderAt('/spots/s5')
    await screen.findAllByRole('button', { name: '저장' })
    fireEvent.change(screen.getByLabelText(/^상태/), { target: { value: 'inactive' } })
    fireEvent.click(save('저장'))
    expect(within(dialog()).getByText(/앱에서 사라집니다/)).toBeTruthy()
    fireEvent.click(within(dialog()).getByRole('button', { name: '해제하고 저장' }))
    await waitFor(() => expect(mocks.api.updateSpot).toHaveBeenCalledWith('s5', { status: 'inactive' }))
  })

  it('공개하면 코스 데이터를 다시 받아 코스 순서 N번째가 바로 나온다', async () => {
    mocks.api.updateSpot.mockImplementation(async (id: string, patch: object) => {
      // 서버처럼: 공개하면 그 지점이 코스 맨 끝 순서로 간다
      group.spots = group.spots.map((s) => (s.id === id ? { ...s, ...patch } : s))
      return { ...group.spots.find((s) => s.id === id), images: undefined }
    })
    renderAt('/spots/s8')
    await screen.findAllByRole('button', { name: '저장' })
    expect(document.body.textContent).not.toContain('코스 순서 4번째')
    expect(mocks.api.getGroup).toHaveBeenCalledTimes(1)
    fireEvent.click(screen.getByRole('button', { name: '공개' }))
    fireEvent.click(within(await screen.findByRole('dialog')).getByRole('button', { name: /공개$/ }))
    await waitFor(() => expect(mocks.api.updateSpot).toHaveBeenCalledWith('s8', { status: 'active' }))
    await waitFor(() => expect(mocks.api.getGroup).toHaveBeenCalledTimes(2))
    await waitFor(() => expect(document.body.textContent).toContain('코스 순서 4번째'))
  })

  it('완전 삭제는 지점 번호를 똑같이 입력해야 한다', async () => {
    renderAt('/spots/s9')
    await screen.findAllByRole('button', { name: '저장' })
    fireEvent.click(screen.getByRole('button', { name: '완전 삭제' }))
    const d = dialog()
    const ok = within(d).getByRole('button', { name: '완전 삭제' }) as HTMLButtonElement
    expect(ok.disabled).toBe(true)
    fireEvent.change(within(d).getByRole('textbox'), { target: { value: '8' } })
    expect(ok.disabled).toBe(true)
    fireEvent.change(within(d).getByRole('textbox'), { target: { value: '9' } })
    expect(ok.disabled).toBe(false)
    fireEvent.click(ok)
    await waitFor(() => expect(mocks.api.deleteSpot).toHaveBeenCalledWith('s9', '9'))
    await waitFor(() => expect(screen.getByTestId('where').textContent).toBe('/groups/g1/spots'))
  })

  it('사진을 줄여서 올리고 원본·줄인 크기를 보여 준다', async () => {
    mocks.shrinkImage.mockResolvedValue({ blob: new Blob([new Uint8Array(250 * 1024)], { type: 'image/jpeg' }), width: 1600, height: 1200, original: false })
    mocks.api.uploadSpotImage.mockResolvedValue({ id: 'i2', spot_id: 's9', path: 'spots/s9/b.jpg', caption: '', sort_order: 2, width: 1600, height: 1200, bytes: 250000, created_at: '' })
    renderAt('/spots/s9')
    await screen.findAllByRole('button', { name: '저장' })
    const file = new File([new Uint8Array(3 * 1024 * 1024)], 'big.png', { type: 'image/png' })
    fireEvent.change(screen.getByLabelText('사진 파일 고르기'), { target: { files: [file] } })
    await waitFor(() => expect(mocks.api.uploadSpotImage).toHaveBeenCalledTimes(1))
    expect(mocks.shrinkImage.mock.calls[0][1]).toEqual({ targetBytes: rules.admin_warnings.upload_target_kb * 1024 })
    expect(await screen.findByText(/원본 3\.0MB/)).toBeTruthy()
    expect(screen.getByText(/줄인 크기 250KB \(1600×1200\)/)).toBeTruthy()
    await waitFor(() => expect(screen.getAllByTestId('spot-image')).toHaveLength(2))
    expect(screen.queryByText(/목표 크기보다 큰 사진/)).toBeNull()
  })

  it('서버가 목표 크기 안으로 못 맞추면(size_warning) 저장 크기·목표 크기와 데이터 경고를 보여 준다', async () => {
    mocks.shrinkImage.mockResolvedValue({ blob: new Blob([new Uint8Array(290 * 1024)], { type: 'image/jpeg' }), width: 1600, height: 1200, original: false })
    mocks.api.uploadSpotImage.mockResolvedValue({
      id: 'i2', spot_id: 's9', path: 'spots/s9/b.jpg', caption: '', sort_order: 2, width: 800, height: 600, bytes: 420 * 1024, created_at: '',
      size_warning: { bytes: 420 * 1024, target_bytes: 300 * 1024 },
    })
    renderAt('/spots/s9')
    await screen.findAllByRole('button', { name: '저장' })
    const file = new File([new Uint8Array(3 * 1024 * 1024)], 'noisy.jpg', { type: 'image/jpeg' })
    fireEvent.change(screen.getByLabelText('사진 파일 고르기'), { target: { files: [file] } })
    const title = await screen.findByText('목표 크기보다 큰 사진 1장')
    const box = title.closest('.alert') as HTMLElement
    expect(box.className).toContain('alert-warning')
    expect(box.textContent).toContain('noisy.jpg')
    expect(box.textContent).toContain('서버에 420KB로 저장했습니다')
    expect(box.textContent).toContain('목표 300KB')
    expect(box.textContent).toContain('앱이 받는 데이터가 늘어납니다')
    expect(screen.getByText(/목표 크기 초과 \(저장 420KB\)/)).toBeTruthy()
    // 사진 목록에는 행만 들어가고 업로드 자체는 성공으로 본다
    await waitFor(() => expect(screen.getAllByTestId('spot-image')).toHaveLength(2))
    expect(screen.getByText(/· 완료/)).toBeTruthy()
    fireEvent.click(within(box).getByRole('button', { name: '닫기' }))
    expect(screen.queryByText('목표 크기보다 큰 사진 1장')).toBeNull()
  })

  it('여러 장 중 일부만 size_warning이면 그 사진들만 경고하고, 업로드 기록 20줄을 넘어도 경고는 잘리지 않는다', async () => {
    mocks.shrinkImage.mockResolvedValue({ blob: new Blob([new Uint8Array(290 * 1024)], { type: 'image/jpeg' }), width: 1600, height: 1200, original: false })
    const warnAt = new Set([2, 21, 23]) // 1부터 센 순서. 21·23번째는 예전 기록 20줄 한도 밖
    let n = 0
    mocks.api.uploadSpotImage.mockImplementation(async () => {
      n += 1
      const row = { id: `n${n}`, spot_id: 's9', path: `spots/s9/n${n}.jpg`, caption: '', sort_order: n + 1, width: 1600, height: 1200, bytes: 280 * 1024, created_at: '' }
      return warnAt.has(n) ? { ...row, bytes: (400 + n) * 1024, size_warning: { bytes: (400 + n) * 1024, target_bytes: 300 * 1024 } } : row
    })
    renderAt('/spots/s9')
    await screen.findAllByRole('button', { name: '저장' })
    const files = Array.from({ length: 23 }, (_, i) => new File([new Uint8Array(10)], `p${i + 1}.jpg`, { type: 'image/jpeg' }))
    fireEvent.change(screen.getByLabelText('사진 파일 고르기'), { target: { files } })
    await waitFor(() => expect(screen.getAllByTestId('spot-image')).toHaveLength(24))
    const title = await screen.findByText('목표 크기보다 큰 사진 3장')
    const items = within(title.closest('.alert') as HTMLElement).getAllByRole('listitem').map((li) => li.textContent ?? '')
    expect(items).toHaveLength(3)
    expect(items[0]).toMatch(/^p2\.jpg: 서버에 402KB로 저장했습니다/)
    expect(items[1]).toMatch(/^p21\.jpg: 서버에 421KB/)
    expect(items[2]).toMatch(/^p23\.jpg: 서버에 423KB/)
    // 한 번에 고른 23장은 업로드 기록에도 모두 남는다
    expect(within(screen.getByRole('list', { name: '업로드 기록' })).getAllByRole('listitem')).toHaveLength(23)
    expect(screen.getAllByText(/목표 크기 초과/)).toHaveLength(3)
  })

  it('사진 순서를 바꾸면 sort_order를 다시 매긴다', async () => {
    group.spots[4].images.push({ id: 'i2', spot_id: 's9', path: 'spots/s9/b.jpg', caption: '둘째', sort_order: 2, width: null, height: null, bytes: null, created_at: '' })
    mocks.api.updateImage.mockResolvedValue({})
    renderAt('/spots/s9')
    await screen.findAllByRole('button', { name: '저장' })
    fireEvent.click(screen.getByRole('button', { name: '사진 2 앞으로' }))
    await waitFor(() => expect(mocks.api.updateImage).toHaveBeenCalledTimes(2))
    expect(mocks.api.updateImage).toHaveBeenNthCalledWith(1, 'i2', { sort_order: 1 })
    expect(mocks.api.updateImage).toHaveBeenNthCalledWith(2, 'i1', { sort_order: 2 })
  })

  it('앱 미리보기: 토스트·설명 카드, 주행 중에는 헤드업만', async () => {
    renderAt('/spots/s7')
    await screen.findAllByRole('button', { name: '저장' })
    type(/^한 줄 요약/, '여름에 그늘이 좋은 정자')
    type(/^본문 \(마크다운\)/, '# 정자\n오래된 **느티나무**')
    expect(within(screen.getByTestId('preview-toast')).getByText('7 정자')).toBeTruthy()
    expect(within(screen.getByTestId('preview-toast')).getByText('여름에 그늘이 좋은 정자')).toBeTruthy()
    expect(screen.getByTestId('preview-stopped').querySelector('strong')?.textContent).toBe('느티나무')
    fireEvent.click(screen.getByRole('button', { name: `주행 중 (${rules.driving_speed_kmh}km/h 이상)` }))
    expect(screen.queryByTestId('preview-stopped')).toBeNull()
    expect(within(screen.getByTestId('preview-headsup')).getByText('7 정자')).toBeTruthy()
  })

  it('/spots/:id 에서는 코스 탭을 직접 그린다', async () => {
    renderAt('/spots/s7')
    await screen.findAllByRole('button', { name: '저장' })
    expect(screen.getByRole('link', { name: '코스 순서' }).getAttribute('href')).toBe('/groups/g1/order')
  })
})
