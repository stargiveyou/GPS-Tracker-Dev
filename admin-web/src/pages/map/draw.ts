// 카카오맵 위에 마커·원·경로선을 만드는 도우미 (지도·코스 순서 화면 공용). useOverlays의 build 안에서 부른다.
// 반경 숫자는 화면이 lib(rules.json)으로 계산해서 넘긴다. 여기 숫자는 선 굵기·투명도 같은 그림 값뿐이다.
import { toLatLng } from '@/components/KakaoMap'
import type { LatLng } from '@/lib'
import type { LegLine } from './routeLines'

export type Overlay = { setMap(map: kakao.maps.Map | null): void }

/** 경로선 색: 정상은 파랑, 확인 필요는 주황 */
export const LEG_COLORS = { ok: '#2563eb', needs_check: '#d97706' } as const
/** 코스 순서 화면의 직선 미리보기 색 */
export const PREVIEW_COLOR = '#7c3aed'

/** 번호(또는 글자)가 든 동그란 마커. 누르면 onClick */
export function spotMarker(map: kakao.maps.Map, opts: {
  position: LatLng
  label: string
  color: string
  title: string
  selected?: boolean
  zIndex?: number
  onClick?: () => void
}): Overlay {
  const el = document.createElement('button')
  el.type = 'button'
  el.className = `mp-marker${opts.selected ? ' selected' : ''}`
  el.style.background = opts.color
  el.textContent = opts.label
  el.title = opts.title
  el.setAttribute('aria-label', opts.title)
  if (opts.onClick) el.addEventListener('click', (e) => { e.stopPropagation(); opts.onClick!() })
  return new kakao.maps.CustomOverlay({
    map, position: toLatLng(opts.position), content: el, clickable: true, xAnchor: 0.5, yAnchor: 0.5,
    zIndex: opts.zIndex ?? 3,
  })
}

/** 반경 원. dashed면 테두리 점선, fill이 false면 채우지 않음 */
export function radiusCircle(map: kakao.maps.Map, opts: {
  center: LatLng
  radius: number
  color: string
  dashed?: boolean
  fill?: boolean
  weight?: number
}): Overlay {
  return new kakao.maps.Circle({
    map,
    center: toLatLng(opts.center),
    radius: opts.radius,
    strokeWeight: opts.weight ?? 2,
    strokeColor: opts.color,
    strokeOpacity: 0.8,
    strokeStyle: opts.dashed ? 'shortdash' : 'solid',
    fillColor: opts.color,
    fillOpacity: opts.fill === false ? 0 : 0.12,
  })
}

/** 지도 위 글자 상자 (투어 구역 반경, '확인 필요' 같은 표시) */
export function mapLabel(map: kakao.maps.Map, position: LatLng, text: string, className = ''): Overlay {
  const el = document.createElement('div')
  el.className = `mp-label ${className}`.trim()
  el.textContent = text
  return new kakao.maps.CustomOverlay({ map, position: toLatLng(position), content: el, xAnchor: 0.5, yAnchor: 1.4, zIndex: 2 })
}

export function straightLine(map: kakao.maps.Map, points: readonly LatLng[], color: string, dashed = true): Overlay {
  return new kakao.maps.Polyline({
    map,
    path: points.map(toLatLng),
    strokeWeight: 3,
    strokeColor: color,
    strokeOpacity: 0.85,
    strokeStyle: dashed ? 'shortdash' : 'solid',
  })
}

/** route_legs 경로선: 정상은 실선, needs_check(또는 경로 없음)는 점선 직선 + '확인 필요' 표시 */
export function legOverlays(map: kakao.maps.Map, lines: readonly LegLine[]): Overlay[] {
  const out: Overlay[] = []
  for (const l of lines) {
    const color = l.status === 'ok' ? LEG_COLORS.ok : LEG_COLORS.needs_check
    out.push(new kakao.maps.Polyline({
      map,
      path: l.points.map(toLatLng),
      strokeWeight: l.straight ? 3 : 5,
      strokeColor: color,
      strokeOpacity: 0.85,
      strokeStyle: l.straight ? 'shortdash' : 'solid',
      endArrow: !l.straight,
    }))
    if (l.status === 'needs_check') out.push(mapLabel(map, l.mid, '경로 확인 필요', 'mp-label-warn'))
    else if (l.straight) out.push(mapLabel(map, l.mid, '경로 없음 (직선)', 'mp-label-warn'))
  }
  return out
}
