// @vitest-environment jsdom
// 카카오 SDK 대신 가짜 kakao.maps를 두고, 경로선·마커가 어떤 옵션으로 만들어지는지 본다
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { exampleGroup, leg } from '../order/testData'
import { legOverlays, LEG_COLORS, spotMarker } from './draw'
import { legLines, legRows } from './routeLines'

interface Made { kind: string; opts: Record<string, unknown> }
let made: Made[] = []

function fakeClass(kind: string) {
  return class {
    opts: Record<string, unknown>
    constructor(opts: Record<string, unknown>) { this.opts = opts; made.push({ kind, opts }) }
    setMap() {}
  }
}

beforeEach(() => {
  made = []
  vi.stubGlobal('kakao', {
    maps: {
      LatLng: class { lat: number; lng: number; constructor(lat: number, lng: number) { this.lat = lat; this.lng = lng } },
      Polyline: fakeClass('Polyline'),
      Circle: fakeClass('Circle'),
      CustomOverlay: fakeClass('CustomOverlay'),
    },
  })
})
afterEach(() => vi.unstubAllGlobals())

const map = {} as kakao.maps.Map

describe('legOverlays', () => {
  it('정상 구간은 실선 길찾기 경로, needs_check는 점선 직선 + "경로 확인 필요" 표시', () => {
    const g = exampleGroup({ route_legs: [leg('s9', 's8'), leg('s8', 's7', 'needs_check')] })
    legOverlays(map, legLines(legRows(g.spots, g.route_legs)))
    const lines = made.filter((m) => m.kind === 'Polyline')
    expect(lines).toHaveLength(2)
    expect(lines[0].opts).toMatchObject({ strokeStyle: 'solid', strokeColor: LEG_COLORS.ok })
    expect(lines[1].opts).toMatchObject({ strokeStyle: 'shortdash', strokeColor: LEG_COLORS.needs_check })
    expect((lines[1].opts.path as unknown[]).length).toBe(2)
    const labels = made.filter((m) => m.kind === 'CustomOverlay').map((m) => (m.opts.content as HTMLElement).textContent)
    expect(labels).toEqual(['경로 확인 필요'])
  })
})

describe('spotMarker', () => {
  it('글자는 textContent로 넣고(HTML 해석 안 함), 누르면 onClick', () => {
    const onClick = vi.fn()
    spotMarker(map, { position: { lat: 36.5, lng: 126.6 }, label: '<b>9</b>', color: '#000', title: '9 지점', onClick })
    const el = made[0].opts.content as HTMLButtonElement
    expect(el.textContent).toBe('<b>9</b>')
    expect(el.querySelector('b')).toBeNull()
    el.click()
    expect(onClick).toHaveBeenCalledOnce()
    expect(made[0].opts.clickable).toBe(true)
  })
})
