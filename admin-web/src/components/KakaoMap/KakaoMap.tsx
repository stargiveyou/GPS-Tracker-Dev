// 카카오맵 하나를 띄우고 map 객체를 onReady로 넘긴다. 마커·원·폴리라인은 각 화면이 그린다 (helpers.useOverlays).
import { useEffect, useLayoutEffect, useRef, useState, type CSSProperties } from 'react'
import type { LatLng } from '../../lib/geo'
import { fromLatLng, toLatLng } from './helpers'
import { KakaoKeyMissingError, loadKakaoMaps, type KakaoMaps } from './loader'

/** 처음 보여 줄 곳 (지점이 없을 때). 남한 가운데쯤, 넓게 */
export const DEFAULT_CENTER: LatLng = { lat: 36.5, lng: 127.8 }
export const DEFAULT_LEVEL = 12

export interface KakaoMapProps {
  /** 처음 중심. 나중에 바꿔도 지도는 움직이지 않는다 (onReady로 받은 map.setCenter 사용) */
  center?: LatLng
  /** 처음 확대 수준 (1 가까움 ~ 14 멂) */
  level?: number
  /** 지도가 준비되면 한 번. 화면은 이 map을 state에 넣고 그린다 */
  onReady?: (map: kakao.maps.Map, maps: KakaoMaps) => void
  /** 지도 빈 곳을 누르면 그 좌표 */
  onClick?: (pos: LatLng) => void
  className?: string
  style?: CSSProperties
}

export function KakaoMap({ center, level = DEFAULT_LEVEL, onReady, onClick, className, style }: KakaoMapProps) {
  const box = useRef<HTMLDivElement>(null)
  const [error, setError] = useState<{ missingKey: boolean; message: string } | null>(null)
  const onReadyRef = useRef(onReady)
  const onClickRef = useRef(onClick)
  useLayoutEffect(() => {
    onReadyRef.current = onReady
    onClickRef.current = onClick
  })

  useEffect(() => {
    let cancelled = false
    let observer: ResizeObserver | undefined
    loadKakaoMaps().then((maps) => {
      if (cancelled || !box.current) return
      const map = new maps.Map(box.current, { center: toLatLng(center ?? DEFAULT_CENTER), level })
      maps.event.addListener(map, 'click', (e: kakao.maps.event.MouseEvent) => onClickRef.current?.(fromLatLng(e.latLng)))
      observer = new ResizeObserver(() => map.relayout())
      observer.observe(box.current)
      onReadyRef.current?.(map, maps)
    }).catch((e: unknown) => {
      if (cancelled) return
      setError({ missingKey: e instanceof KakaoKeyMissingError, message: e instanceof Error ? e.message : String(e) })
    })
    return () => { cancelled = true; observer?.disconnect() }
    // 처음 한 번만 만든다
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  if (error) {
    return (
      <div className={`kakao-map kakao-map-error ${className ?? ''}`} style={style}>
        <div>
          <strong>{error.missingKey ? '카카오 JS 키가 없습니다' : '지도를 불러오지 못했습니다'}</strong>
          <p>{error.message}</p>
        </div>
      </div>
    )
  }
  return <div ref={box} className={`kakao-map ${className ?? ''}`} style={style} />
}
