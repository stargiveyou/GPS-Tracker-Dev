// 지도 그리기 도우미. 판정 반경은 lib/rules 의 effectiveEnterRadius 등으로 계산해서 넘긴다.
import { useEffect, type DependencyList } from 'react'
import type { LatLng } from '../../lib/geo'

export function toLatLng(p: LatLng): kakao.maps.LatLng {
  return new kakao.maps.LatLng(p.lat, p.lng)
}

export function fromLatLng(ll: kakao.maps.LatLng): LatLng {
  return { lat: ll.getLat(), lng: ll.getLng() }
}

/** route_legs.path ([[lng, lat], ...]) → kakao LatLng 배열 */
export function pathToLatLngs(path: readonly (readonly [number, number])[]): kakao.maps.LatLng[] {
  return path.map(([lng, lat]) => new kakao.maps.LatLng(lat, lng))
}

/** 점들이 모두 보이게 지도 범위를 맞춘다. 점이 하나면 그 점으로 옮긴다 */
export function fitToPoints(map: kakao.maps.Map, points: readonly LatLng[], padding = 40): void {
  if (points.length === 0) return
  if (points.length === 1) { map.setCenter(toLatLng(points[0])); return }
  const bounds = new kakao.maps.LatLngBounds()
  for (const p of points) bounds.extend(toLatLng(p))
  map.setBounds(bounds, padding, padding, padding, padding)
}

/** 상태별 색 (지도 마커·원). draft 회색, active 초록, inactive 빨강 */
export const STATUS_COLORS = { draft: '#8a8f98', active: '#1f9d55', inactive: '#d64545' } as const

type Overlay = { setMap(map: kakao.maps.Map | null): void }

/**
 * map 위에 그린 것들을 deps가 바뀌거나 화면을 떠날 때 자동으로 지운다.
 *   useOverlays(map, (m) => spots.map((s) => new kakao.maps.Marker({ map: m, position: toLatLng(s) })), [spots])
 * build는 map이 준비된 뒤에만 불린다. 이벤트 리스너는 오버레이를 지우면 같이 끊긴다.
 */
export function useOverlays(
  map: kakao.maps.Map | null,
  build: (map: kakao.maps.Map) => Overlay[],
  deps: DependencyList,
): void {
  useEffect(() => {
    if (!map) return
    const items = build(map)
    return () => { for (const o of items) o.setMap(null) }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [map, ...deps])
}
