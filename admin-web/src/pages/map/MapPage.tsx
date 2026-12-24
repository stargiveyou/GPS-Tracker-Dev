// 지도 화면 (W4): 코스의 모든 지점을 상태별 색으로, 진입·이탈 반경 원과 투어 구역 원, 공개 지점 사이 경로선.
// 마커를 누르면 정보 창이 열리고, 거기서 지점 편집으로 간다.
import { useEffect, useMemo, useRef, useState } from 'react'
import { Link, useNavigate, useParams } from 'react-router-dom'
import { api, type SpotWithImages, type Status } from '@/api'
import { fitToPoints, KakaoMap, STATUS_COLORS, toLatLng, useOverlays } from '@/components/KakaoMap'
import { Alert, Button, EmptyState, LegBadge, Loading, PageHeader, StatusBadge } from '@/components/ui'
import { useApi } from '@/hooks/useApi'
import { formatDistance, formatDuration, haversine, roadProfileLabel, rules, STATUS_LABEL } from '@/lib'
import { paths } from '@/routes'
import { legOverlays, LEG_COLORS, mapLabel, radiusCircle, spotMarker, type Overlay } from './draw'
import { ALL_STATUSES, courseTourZone, filterByStatus, spotRadii, STATUSES, type StatusFilter } from './mapLogic'
import { infoWindowContent } from './infoWindow'
import { legLines, legRows } from './routeLines'
import './map.css'

const TOUR_ZONE_COLOR = '#2563eb'
/** 위도 1도의 길이(m). 투어 구역 반경 글자를 원 위쪽 끝에 놓을 때만 쓴다 */
const METERS_PER_LAT_DEGREE = haversine({ lat: 0, lng: 0 }, { lat: 1, lng: 0 })

interface Layers {
  enter: boolean
  exit: boolean
  zone: boolean
  routes: boolean
}

const LAYER_LABELS: Record<keyof Layers, string> = {
  enter: '진입 반경',
  exit: '이탈 반경',
  zone: '투어 구역',
  routes: '경로선',
}

export function MapPage() {
  const { groupId = '' } = useParams()
  const navigate = useNavigate()
  const { data, error, loading, reload } = useApi(() => api.getGroup(groupId), [groupId])
  const [map, setMap] = useState<kakao.maps.Map | null>(null)
  const [filter, setFilter] = useState<StatusFilter>(ALL_STATUSES)
  const [layers, setLayers] = useState<Layers>({ enter: true, exit: true, zone: true, routes: true })
  const [selectedId, setSelectedId] = useState<string | null>(null)
  const fitted = useRef(false)

  const profile = data?.road_profile ?? rules.default_road_profile
  const spots: SpotWithImages[] = useMemo(() => data?.spots ?? [], [data])
  const visible = useMemo(() => filterByStatus(spots, filter), [spots, filter])
  const active = useMemo(() => spots.filter((s) => s.status === 'active'), [spots])
  const zone = useMemo(() => courseTourZone(spots), [spots])
  const rows = useMemo(() => legRows(active, data?.route_legs ?? []), [active, data])
  const lines = useMemo(() => legLines(rows), [rows])
  const selected = visible.find((s) => s.id === selectedId) ?? null
  const counts = useMemo(() => {
    const c: Record<Status, number> = { draft: 0, active: 0, inactive: 0 }
    for (const s of spots) c[s.status]++
    return c
  }, [spots])

  // 처음 한 번 모든 지점이 보이게
  useEffect(() => {
    if (!map || fitted.current || spots.length === 0) return
    fitted.current = true
    fitToPoints(map, spots.map((s) => ({ lat: s.lat, lng: s.lng })))
  }, [map, spots])

  // 투어 구역
  useOverlays(map, (m) => {
    if (!layers.zone || !zone.zone) return []
    const z = zone.zone
    const color = zone.tooLarge ? STATUS_COLORS.inactive : TOUR_ZONE_COLOR
    const top = { lat: z.center.lat + z.radius / METERS_PER_LAT_DEGREE, lng: z.center.lng } // 원 위쪽 끝
    return [
      radiusCircle(m, { center: z.center, radius: z.radius, color, dashed: true, fill: false, weight: 2 }),
      mapLabel(m, top, `투어 구역 반경 ${formatDistance(z.radius)}`, zone.tooLarge ? 'mp-label-warn' : ''),
    ]
  }, [layers.zone, zone])

  // 진입·이탈 반경
  useOverlays(map, (m) => {
    const out: Overlay[] = []
    for (const s of visible) {
      const r = spotRadii(s, profile)
      const color = STATUS_COLORS[s.status]
      if (layers.exit) out.push(radiusCircle(m, { center: s, radius: r.exit, color, dashed: true, fill: false, weight: 1 }))
      if (layers.enter) out.push(radiusCircle(m, { center: s, radius: r.enter, color }))
    }
    return out
  }, [visible, profile, layers.enter, layers.exit])

  // 경로선 (공개 지점 사이)
  useOverlays(map, (m) => (layers.routes && filter.active ? legOverlays(m, lines) : []), [lines, layers.routes, filter.active])

  // 마커
  useOverlays(map, (m) => visible.map((s) => spotMarker(m, {
    position: s,
    label: s.code,
    color: STATUS_COLORS[s.status],
    title: `${s.code} ${s.name} (${STATUS_LABEL[s.status]})`,
    selected: s.id === selectedId,
    zIndex: s.id === selectedId ? 5 : 3,
    onClick: () => setSelectedId(s.id),
  })), [visible, selectedId])

  // 정보 창
  useOverlays(map, (m) => {
    if (!selected) return []
    const r = spotRadii(selected, profile)
    const el = infoWindowContent(selected, r, {
      onEdit: () => navigate(paths.spot(selected.id)),
      onClose: () => setSelectedId(null),
    })
    return [new kakao.maps.CustomOverlay({
      map: m, position: toLatLng(selected), content: el, clickable: true, xAnchor: 0.5, yAnchor: 1.18, zIndex: 10,
    })]
  }, [selected, profile])

  function selectFromList(s: SpotWithImages) {
    setSelectedId(s.id)
    map?.panTo(toLatLng(s))
  }

  const header = <PageHeader title="지도" subtitle={data ? `${data.title} · 도로 유형 ${roadProfileLabel(profile)}` : undefined} />

  if (loading && !data) return <>{header}<Loading /></>
  if (error) {
    return (
      <>
        {header}
        <Alert kind="error" title="코스를 불러오지 못했습니다">{error} <Button size="sm" onClick={() => void reload()}>다시 시도</Button></Alert>
      </>
    )
  }

  return (
    <>
      {header}
      {spots.length === 0 && (
        <EmptyState>
          이 코스에는 지점이 없습니다. <Link to={paths.spotNew(groupId)}>지점 추가</Link>
        </EmptyState>
      )}
      {zone.tooLarge && zone.zone && (
        <Alert kind="warning" title="투어 구역이 너무 넓습니다">
          공개 지점 기준 투어 구역 반경이 {formatDistance(zone.zone.radius)}로 {formatDistance(zone.limit)}를 넘습니다.
          구역이 넓을수록 정밀 추적 시간이 늘어 배터리가 더 듭니다. 멀리 떨어진 지점을 다른 코스로 나누는 것을 고려하세요.
        </Alert>
      )}
      <div className="mp-layout">
        <div className="mp-main">
          <div className="mp-toolbar">
            <fieldset className="mp-checks">
              <legend>상태</legend>
              {STATUSES.map((st) => (
                <label key={st}>
                  <input
                    type="checkbox"
                    checked={filter[st]}
                    onChange={(e) => setFilter((f) => ({ ...f, [st]: e.target.checked }))}
                  />
                  <span className="mp-dot" style={{ background: STATUS_COLORS[st] }} aria-hidden />
                  {STATUS_LABEL[st]} {counts[st]}
                </label>
              ))}
            </fieldset>
            <fieldset className="mp-checks">
              <legend>표시</legend>
              {(Object.keys(LAYER_LABELS) as (keyof Layers)[]).map((k) => (
                <label key={k}>
                  <input
                    type="checkbox"
                    checked={layers[k]}
                    onChange={(e) => setLayers((l) => ({ ...l, [k]: e.target.checked }))}
                  />
                  {LAYER_LABELS[k]}
                </label>
              ))}
            </fieldset>
          </div>
          <KakaoMap className="mp-map" onReady={(m) => setMap(m)} />
        </div>

        <aside className="mp-side">
          <section className="card mp-legend">
            <h2>범례</h2>
            <ul>
              {STATUSES.map((st) => (
                <li key={st}><span className="mp-dot" style={{ background: STATUS_COLORS[st] }} aria-hidden /> {STATUS_LABEL[st]} 지점</li>
              ))}
              <li><span className="mp-ring" aria-hidden /> 진입 반경 (채운 원)</li>
              <li><span className="mp-ring dashed" aria-hidden /> 이탈 반경 (점선 원)</li>
              <li><span className="mp-ring dashed zone" aria-hidden /> 투어 구역 (공개 지점 기준)</li>
              <li><span className="mp-line" style={{ background: LEG_COLORS.ok }} aria-hidden /> 경로선 (정상)</li>
              <li><span className="mp-line dashed" style={{ borderColor: LEG_COLORS.needs_check }} aria-hidden /> 확인 필요 (직선)</li>
            </ul>
            <p className="muted small">
              반경은 앱이 멈춰 있을 때 기준입니다. 비어 있으면 도로 유형 프리셋({roadProfileLabel(profile)})을 씁니다.
              {zone.zone && <> 투어 구역 반경 {formatDistance(zone.zone.radius)} (기준 {formatDistance(zone.limit)}).</>}
            </p>
          </section>

          <section className="card mp-list">
            <h2>지점 {visible.length}곳</h2>
            {visible.length === 0 ? <p className="muted small">표시할 지점이 없습니다.</p> : (
              <ol>
                {visible.map((s) => {
                  const r = spotRadii(s, profile)
                  return (
                    <li key={s.id} className={s.id === selectedId ? 'selected' : undefined}>
                      <button type="button" className="mp-list-item" onClick={() => selectFromList(s)}>
                        <span className="mp-dot" style={{ background: STATUS_COLORS[s.status] }} aria-hidden />
                        <strong>{s.code}</strong> <span className="mp-name">{s.name}</span>
                        <span className="spacer" />
                        <StatusBadge status={s.status} />
                      </button>
                      <div className="muted small mp-list-sub">
                        진입 {formatDistance(r.enter)}{r.enterIsPreset ? '(프리셋)' : ''} · 이탈 {formatDistance(r.exit)}
                        {s.cluster_key && <> · 묶음 {s.cluster_key}</>}
                        {' · '}<Link to={paths.spot(s.id)}>편집</Link>
                      </div>
                    </li>
                  )
                })}
              </ol>
            )}
          </section>

          {rows.length > 0 && (
            <section className="card mp-list">
              <h2>경로 구간</h2>
              <ul className="mp-legs">
                {rows.map((r) => (
                  <li key={r.key}>
                    <span>{r.from.code} → {r.to.code}</span>
                    <span className="spacer" />
                    {r.leg ? (
                      <>
                        <span className="small muted">{formatDistance(r.leg.distance_m)} · {formatDuration(r.leg.duration_s)}</span>
                        <LegBadge status={r.leg.status} />
                      </>
                    ) : <span className="small muted">계산 전</span>}
                  </li>
                ))}
              </ul>
              <p className="muted small">순서와 경로 재계산은 <Link to={paths.order(groupId)}>코스 순서 화면</Link>에서 합니다.</p>
            </section>
          )}
        </aside>
      </div>
    </>
  )
}
