// 지점 편집 지도: 클릭·마커 드래그로 좌표 찍기, 이 지점의 진입·이탈 원, 같은 코스 다른 지점(흐리게), 투어 구역 원.
import { useEffect, useState } from 'react'
import type { Spot } from '../../api'
import {
  DEFAULT_CENTER, DEFAULT_LEVEL, KakaoMap, STATUS_COLORS, fitToPoints, fromLatLng, toLatLng, useOverlays,
} from '../../components/KakaoMap'
import type { LatLng } from '../../lib/geo'
import { effectiveEnterRadius, type RoadProfile, type TourZone } from '../../lib/rules'

/** 지점 하나를 볼 때 확대 수준 (반경 수백 m가 화면에 들어오는 정도). 판정 상수가 아니라 화면 배율이다 */
const SPOT_LEVEL = 4
const EDIT_COLOR = '#2563eb'
const ZONE_COLOR = '#7c3aed'

export interface SpotMapProps {
  pos: LatLng | null
  enterRadius: number
  exitRadius: number
  others: readonly Spot[]
  profile: RoadProfile
  zone: TourZone | null
  /** 지도 클릭 또는 마커 드래그로 새 좌표 */
  onPick: (pos: LatLng) => void
  /** 값이 바뀌면 지도를 pos로 옮긴다 (좌표를 글로 넣었을 때) */
  focusKey: number
}

export function SpotMap({ pos, enterRadius, exitRadius, others, profile, zone, onPick, focusKey }: SpotMapProps) {
  const [map, setMap] = useState<kakao.maps.Map | null>(null)
  const [initial] = useState(() => ({ pos, others, zone }))

  // 처음: 지점이 있으면 그 위치, 없으면 코스 지점들이 보이게
  useEffect(() => {
    if (!map) return
    if (initial.pos) return
    const pts = initial.others.map((s) => ({ lat: s.lat, lng: s.lng }))
    if (pts.length) fitToPoints(map, pts)
  }, [map, initial])

  // 글로 좌표를 넣으면 지도를 옮긴다
  useEffect(() => {
    if (!map || !pos || focusKey === 0) return
    map.panTo(toLatLng(pos))
    // pos는 focusKey가 바뀔 때만 따라간다 (드래그할 때마다 지도가 움직이지 않게)
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [map, focusKey])

  // 다른 지점: 흐린 마커와 진입 원 (상태별 색)
  useOverlays(map, (m) => others.flatMap((s) => {
    const color = STATUS_COLORS[s.status]
    const center = toLatLng({ lat: s.lat, lng: s.lng })
    return [
      new kakao.maps.Circle({
        map: m, center, radius: effectiveEnterRadius(s, profile),
        strokeWeight: 1, strokeColor: color, strokeOpacity: 0.4, fillColor: color, fillOpacity: 0.08,
      }),
      new kakao.maps.Marker({ map: m, position: center, title: `${s.code} ${s.name}`, opacity: 0.5 }),
    ]
  }), [others, profile])

  // 투어 구역
  useOverlays(map, (m) => (zone ? [new kakao.maps.Circle({
    map: m, center: toLatLng(zone.center), radius: zone.radius,
    strokeWeight: 2, strokeColor: ZONE_COLOR, strokeOpacity: 0.6, strokeStyle: 'dash', fillOpacity: 0,
  })] : []), [zone?.center.lat, zone?.center.lng, zone?.radius])

  // 이 지점: 이탈 원(점선), 진입 원, 끌 수 있는 마커
  useOverlays(map, (m) => {
    if (!pos) return []
    const center = toLatLng(pos)
    const exit = new kakao.maps.Circle({
      map: m, center, radius: exitRadius,
      strokeWeight: 2, strokeColor: EDIT_COLOR, strokeOpacity: 0.7, strokeStyle: 'shortdash', fillOpacity: 0,
    })
    const enter = new kakao.maps.Circle({
      map: m, center, radius: enterRadius,
      strokeWeight: 2, strokeColor: EDIT_COLOR, strokeOpacity: 0.9, fillColor: EDIT_COLOR, fillOpacity: 0.15,
    })
    const marker = new kakao.maps.Marker({ map: m, position: center, draggable: true, zIndex: 10, title: '끌어서 옮기기' })
    kakao.maps.event.addListener(marker, 'dragend', () => onPick(fromLatLng(marker.getPosition())))
    return [exit, enter, marker]
  }, [pos?.lat, pos?.lng, enterRadius, exitRadius])

  return (
    <div className="spot-map">
      <KakaoMap
        center={initial.pos ?? initial.zone?.center ?? DEFAULT_CENTER}
        level={initial.pos || initial.zone ? SPOT_LEVEL : DEFAULT_LEVEL}
        onReady={(m) => setMap(m)}
        onClick={onPick}
      />
      <div className="map-legend small muted">
        <span><i className="legend-dot" style={{ background: EDIT_COLOR }} /> 이 지점 진입 원(채움)·이탈 원(점선)</span>
        <span><i className="legend-dot" style={{ background: STATUS_COLORS.active }} /> 다른 지점 진입 원</span>
        {zone && <span><i className="legend-dot" style={{ background: ZONE_COLOR }} /> 투어 구역</span>}
        <span>지도를 누르거나 마커를 끌어 좌표를 정합니다</span>
      </div>
    </div>
  )
}
