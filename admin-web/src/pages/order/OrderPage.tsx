// 코스 순서 화면 (W4): 왼쪽은 공개 지점을 끌어서 놓는 목록, 오른쪽은 카카오맵.
// 옮기면 즉시 번호 마커·직선 미리보기·총 직선 거리(저장된 순서 대비)와 순서 검사(lib checkOrder)가 바뀐다.
// 저장하면 서버가 경로를 다시 계산하므로 잠시 뒤 다시 불러와 route_legs 경로선과 구간 표를 보여 준다.
import { useEffect, useMemo, useRef, useState } from 'react'
import { Link, useParams } from 'react-router-dom'
import {
  closestCenter, DndContext, KeyboardSensor, PointerSensor, useSensor, useSensors,
  type Announcements, type DragEndEvent, type UniqueIdentifier,
} from '@dnd-kit/core'
import { SortableContext, sortableKeyboardCoordinates, useSortable, verticalListSortingStrategy } from '@dnd-kit/sortable'
import { CSS } from '@dnd-kit/utilities'
import { api, type RecomputeResult, type SpotWithImages } from '@/api'
import { fitToPoints, KakaoMap, STATUS_COLORS, useOverlays } from '@/components/KakaoMap'
import { Alert, Button, IssueList, LegBadge, Loading, PageHeader, useToast } from '@/components/ui'
import { useAction, useApi } from '@/hooks/useApi'
import {
  checkOrder, effectiveEnterRadius, formatDistance, formatDuration, haversine, roadProfileLabel, rules,
} from '@/lib'
import { paths } from '@/routes'
import { legOverlays, PREVIEW_COLOR, radiusCircle, spotMarker, straightLine, type Overlay } from '../map/draw'
import { legLines, legRows, legTotals, type LegRow } from '../map/routeLines'
import {
  activeInOrder, applyOrder, compareDistance, formatDiff, moveBy, moveId, pickInOrder, ROUTE_REFRESH, sameOrder,
} from './orderLogic'
import '../map/map.css'
import './order.css'

type RouteState = 'idle' | 'waiting' | 'done' | 'timeout'

export function OrderPage() {
  const { groupId = '' } = useParams()
  const toast = useToast()
  const { data, error, loading, reload, setData } = useApi(() => api.getGroup(groupId), [groupId])
  const [map, setMap] = useState<kakao.maps.Map | null>(null)
  const [draft, setDraft] = useState<{ base: string; ids: string[] } | null>(null)
  const [beforeSave, setBeforeSave] = useState<string[] | null>(null)
  const [routeState, setRouteState] = useState<RouteState>('idle')
  const [recomputed, setRecomputed] = useState<RecomputeResult | null>(null)
  const [show, setShow] = useState({ preview: true, routes: true, radius: true })
  const fitted = useRef(false)
  const pollTimer = useRef<ReturnType<typeof setTimeout> | undefined>(undefined)
  useEffect(() => () => clearTimeout(pollTimer.current), [])

  const profile = data?.road_profile ?? rules.default_road_profile
  const active = useMemo(() => activeInOrder(data?.spots ?? []), [data])
  const savedIds = useMemo(() => active.map((s) => s.id), [active])
  const savedKey = savedIds.join(',')
  // 저장된 순서가 바뀌면(저장·다른 사람 수정) 편집 중이던 순서는 버린다
  const orderIds = draft && draft.base === savedKey ? draft.ids : savedIds
  const ordered = useMemo(() => pickInOrder(orderIds, active), [orderIds, active])
  const dirty = !sameOrder(orderIds, savedIds)
  const check = useMemo(() => checkOrder(ordered, active, profile), [ordered, active, profile])
  const dist = useMemo(() => compareDistance(ordered, active), [ordered, active])
  const rows = useMemo(() => legRows(active, data?.route_legs ?? []), [active, data])
  const lines = useMemo(() => legLines(rows), [rows])
  const totals = legTotals(rows)
  const diffM = Math.round(dist.diff)
  const canRestore = !!beforeSave && !sameOrder(beforeSave, orderIds)
    && beforeSave.length === savedIds.length && beforeSave.every((id) => savedIds.includes(id))

  const setOrder = (ids: string[]) => setDraft({ base: savedKey, ids })

  const save = useAction(async (ids: string[]) => {
    await api.setSpotOrder(groupId, ids)
    return true
  })
  const recompute = useAction(() => api.recomputeRoutes(groupId))

  useEffect(() => {
    if (!map || fitted.current || active.length === 0) return
    fitted.current = true
    fitToPoints(map, active.map((s) => ({ lat: s.lat, lng: s.lng })))
  }, [map, active])

  // 진입 반경 (가는 길에 스치는 지점을 보기 위해)
  useOverlays(map, (m) => (show.radius
    ? active.map((s) => radiusCircle(m, { center: s, radius: effectiveEnterRadius(s, profile), color: STATUS_COLORS.active }))
    : []), [active, profile, show.radius])
  // 저장된 순서의 route_legs 경로선
  useOverlays(map, (m) => (show.routes ? legOverlays(m, lines) : []), [lines, show.routes])
  // 지금 순서의 직선 미리보기
  useOverlays(map, (m) => (show.preview && ordered.length >= 2
    ? [straightLine(m, ordered.map((s) => ({ lat: s.lat, lng: s.lng })), PREVIEW_COLOR, false)]
    : []), [ordered, show.preview])
  // 순서 번호 마커
  useOverlays(map, (m) => ordered.map((s, i): Overlay => spotMarker(m, {
    position: s, label: `${i + 1}·${s.code}`, color: STATUS_COLORS.active, title: `${i + 1}번째: ${s.code} ${s.name}`,
  })), [ordered])

  /** 저장 뒤 서버가 경로를 다시 계산할 시간을 주고 몇 번 다시 불러온다 */
  function pollRoutes() {
    clearTimeout(pollTimer.current)
    setRouteState('waiting')
    let tries = 0
    const tick = async () => {
      tries++
      let ready = false
      try {
        const g = await api.getGroup(groupId)
        setData(g)
        ready = legRows(activeInOrder(g.spots), g.route_legs).every((r) => !!r.leg)
      } catch {
        // 다음 번에 다시 본다
      }
      if (ready) { setRouteState('done'); return }
      if (tries >= ROUTE_REFRESH.maxTries) { setRouteState('timeout'); return }
      pollTimer.current = setTimeout(() => void tick(), ROUTE_REFRESH.delayMs)
    }
    pollTimer.current = setTimeout(() => void tick(), ROUTE_REFRESH.delayMs)
  }

  async function onSave() {
    if (check.errors.length || !dirty) return
    const ids = [...orderIds]
    const prev = [...savedIds]
    const ok = await save.run(ids)
    if (!ok) return
    setBeforeSave(prev)
    setRecomputed(null)
    setData((d) => (d ? { ...d, spots: applyOrder(d.spots, ids) } : d))
    setDraft(null)
    toast.success('순서를 저장했습니다. 경로를 다시 계산하는 중입니다')
    pollRoutes()
  }

  async function onRecompute() {
    const r = await recompute.run()
    if (!r) return
    setRecomputed(r)
    toast.success('경로를 다시 계산했습니다')
    clearTimeout(pollTimer.current)
    setRouteState('idle')
    await reload()
  }

  const header = (
    <PageHeader
      title="코스 순서"
      subtitle={data ? `${data.title} · 공개 지점 ${active.length}곳 · 도로 유형 ${roadProfileLabel(profile)}` : undefined}
    />
  )

  if (loading && !data) return <>{header}<Loading /></>
  if (error && !data) {
    return (
      <>
        {header}
        <Alert kind="error" title="코스를 불러오지 못했습니다">{error} <Button size="sm" onClick={() => void reload()}>다시 시도</Button></Alert>
      </>
    )
  }
  if (active.length < 2) {
    return (
      <>
        {header}
        <Alert kind="info" title="공개 지점이 2곳 이상이어야 순서를 정할 수 있습니다">
          지금 공개 지점은 {active.length}곳입니다. <Link to={paths.spots(groupId)}>지점 목록</Link>에서 지점을 공개하면 코스 맨 끝 순서로 붙습니다.
        </Alert>
      </>
    )
  }

  return (
    <>
      {header}
      <div className="op-layout">
        <section className="op-left">
          <div className="card op-list-card">
            <div className="row">
              <h2>순서</h2>
              <span className="spacer" />
              {dirty && <span className="badge badge-warning">저장 안 됨</span>}
            </div>
            <p className="muted small">끌어서 옮기거나, 손잡이에서 스페이스로 집고 ↑↓로 옮깁니다. 번호(code)는 이름표이고 실제 순서는 이 목록입니다.</p>
            <SortableSpotList ids={orderIds} spots={ordered} onChange={setOrder} />
          </div>

          <div className="card op-summary" aria-live="polite">
            <div className="op-dist">
              <div>
                <div className="muted small">총 직선 거리</div>
                <strong className="op-dist-value">{formatDistance(dist.current)}</strong>
              </div>
              <div>
                <div className="muted small">저장된 순서 대비</div>
                <strong
                  className={`op-dist-value ${diffM > 0 ? 'op-longer' : diffM < 0 ? 'op-shorter' : ''}`}
                  data-testid="distance-diff"
                >
                  {formatDiff(dist.diff)}
                </strong>
              </div>
              <div>
                <div className="muted small">저장된 순서</div>
                <span>{formatDistance(dist.saved)}</span>
              </div>
            </div>
            <IssueList errors={check.errors} warnings={check.warnings} />
            {save.error && <Alert kind="error" title="저장하지 못했습니다" onClose={() => save.setError(null)}>{save.error}</Alert>}
            <div className="row">
              <Button variant="primary" onClick={() => void onSave()} disabled={!dirty || check.errors.length > 0} busy={save.busy}>
                순서 저장
              </Button>
              <Button onClick={() => setDraft(null)} disabled={!dirty || save.busy}>변경 취소</Button>
              {canRestore && (
                <Button onClick={() => setOrder(beforeSave!)} disabled={save.busy} title="방금 저장하기 전 순서를 목록에 불러옵니다. 저장해야 반영됩니다">
                  저장 전 순서로 되돌리기
                </Button>
              )}
            </div>
            {check.errors.length > 0 && <p className="field-msg error">오류를 고쳐야 저장할 수 있습니다.</p>}
          </div>
        </section>

        <section className="op-right">
          <div className="mp-toolbar">
            <fieldset className="mp-checks">
              <legend>표시</legend>
              <label><input type="checkbox" checked={show.preview} onChange={(e) => setShow((s) => ({ ...s, preview: e.target.checked }))} />
                <span className="mp-line" style={{ background: PREVIEW_COLOR }} aria-hidden /> 직선 미리보기 (지금 순서)</label>
              <label><input type="checkbox" checked={show.routes} onChange={(e) => setShow((s) => ({ ...s, routes: e.target.checked }))} />
                경로선 (저장된 순서)</label>
              <label><input type="checkbox" checked={show.radius} onChange={(e) => setShow((s) => ({ ...s, radius: e.target.checked }))} />
                진입 반경</label>
            </fieldset>
          </div>
          <KakaoMap className="op-map" onReady={(m) => setMap(m)} />
        </section>
      </div>

      <section className="card op-legs">
        <div className="row">
          <h2>경로 구간 (저장된 순서)</h2>
          <span className="spacer" />
          {routeState === 'waiting' && <span className="muted small" role="status">경로를 다시 계산하는 중…</span>}
          {routeState === 'timeout' && <span className="muted small">아직 계산되지 않은 구간이 있습니다. 잠시 뒤 다시 불러오세요.</span>}
          <Button size="sm" onClick={() => void reload()} disabled={loading}>다시 불러오기</Button>
          <Button size="sm" onClick={() => void onRecompute()} busy={recompute.busy}>경로 강제 재계산</Button>
        </div>
        {recompute.error && <Alert kind="error" title="재계산하지 못했습니다" onClose={() => recompute.setError(null)}>{recompute.error}</Alert>}
        {recomputed && (
          <Alert kind={recomputed.needs_check > 0 ? 'warning' : 'success'} title="경로 재계산 결과" onClose={() => setRecomputed(null)}>
            계산 {recomputed.computed}구간 · 건너뜀 {recomputed.skipped} · 확인 필요 {recomputed.needs_check} · 삭제 {recomputed.removed}
          </Alert>
        )}
        {dirty && <p className="muted small">목록을 옮긴 순서는 아직 저장되지 않았습니다. 아래 표와 지도의 경로선은 저장된 순서 기준입니다.</p>}
        <LegTable rows={rows} />
        <p className="muted small">
          도로 거리 합 {formatDistance(totals.distance_m)} · 시간 합 {formatDuration(totals.duration_s)}
          {!totals.complete && ' (빠진 구간 제외)'}.
          '확인 필요' 구간은 카카오 길찾기가 실패했거나 직선보다 지나치게 돌아가는 경우로, 직선 점선으로만 표시합니다. 지점 좌표를 차가 설 수 있는 도로 가로 옮겨 보세요.
        </p>
      </section>
    </>
  )
}

function LegTable({ rows }: { rows: LegRow<SpotWithImages>[] }) {
  if (rows.length === 0) return <p className="muted small">구간이 없습니다 (모든 지점이 한 묶음).</p>
  return (
    <table className="table">
      <thead>
        <tr>
          <th>#</th><th>구간</th><th>상태</th><th className="num">도로 거리</th><th className="num">시간</th><th className="num">직선</th>
        </tr>
      </thead>
      <tbody>
        {rows.map((r, i) => (
          <tr key={r.key} className={r.leg?.status === 'needs_check' ? 'op-needs-check' : undefined}>
            <td>{i + 1}</td>
            <td>{r.from.code} {r.from.name} → {r.to.code} {r.to.name}</td>
            <td>{r.leg ? <LegBadge status={r.leg.status} /> : <span className="badge badge-draft">계산 전</span>}</td>
            <td className="num">{formatDistance(r.leg?.distance_m)}</td>
            <td className="num">{formatDuration(r.leg?.duration_s)}</td>
            <td className="num">{formatDistance(haversine(r.from, r.to))}</td>
          </tr>
        ))}
      </tbody>
    </table>
  )
}

function SortableSpotList({ ids, spots, onChange }: {
  ids: string[]
  spots: SpotWithImages[]
  onChange: (ids: string[]) => void
}) {
  const sensors = useSensors(
    useSensor(PointerSensor, { activationConstraint: { distance: 4 } }),
    useSensor(KeyboardSensor, { coordinateGetter: sortableKeyboardCoordinates }),
  )
  const label = (id: UniqueIdentifier) => {
    const s = spots.find((x) => x.id === id)
    return s ? `${s.code} ${s.name}` : String(id)
  }
  const pos = (id: UniqueIdentifier) => ids.indexOf(String(id)) + 1
  const announcements: Announcements = {
    onDragStart: ({ active }) => `${label(active.id)}을(를) 집었습니다. 지금 ${pos(active.id)}번째입니다.`,
    onDragOver: ({ active, over }) => (over ? `${label(active.id)}: ${pos(over.id)}번째 자리 위` : `${label(active.id)}: 목록 밖`),
    onDragEnd: ({ active, over }) => (over ? `${label(active.id)}을(를) ${pos(over.id)}번째에 놓았습니다.` : `${label(active.id)}을(를) 놓았습니다.`),
    onDragCancel: ({ active }) => `옮기기를 취소했습니다. ${label(active.id)}은(는) 제자리입니다.`,
  }
  const onDragEnd = (e: DragEndEvent) => {
    const next = moveId(ids, String(e.active.id), e.over ? String(e.over.id) : null)
    if (!sameOrder(next, ids)) onChange(next)
  }
  return (
    <DndContext
      sensors={sensors}
      collisionDetection={closestCenter}
      onDragEnd={onDragEnd}
      accessibility={{
        announcements,
        screenReaderInstructions: {
          draggable: '순서를 옮기려면 스페이스나 엔터로 집고, 위·아래 화살표로 옮긴 뒤 다시 스페이스나 엔터로 놓습니다. Esc를 누르면 취소합니다.',
        },
      }}
    >
      <SortableContext items={ids} strategy={verticalListSortingStrategy}>
        <ol className="op-list" aria-label="코스 순서 목록">
          {spots.map((s, i) => (
            <SortableRow
              key={s.id}
              spot={s}
              index={i}
              last={i === spots.length - 1}
              onMove={(delta) => onChange(moveBy(ids, s.id, delta))}
            />
          ))}
        </ol>
      </SortableContext>
    </DndContext>
  )
}

function SortableRow({ spot, index, last, onMove }: {
  spot: SpotWithImages
  index: number
  last: boolean
  onMove: (delta: number) => void
}) {
  const { attributes, listeners, setNodeRef, setActivatorNodeRef, transform, transition, isDragging } = useSortable({ id: spot.id })
  return (
    <li
      ref={setNodeRef}
      className={`op-item${isDragging ? ' dragging' : ''}`}
      style={{ transform: CSS.Transform.toString(transform), transition }}
      data-testid="order-item"
    >
      <button
        type="button"
        ref={setActivatorNodeRef}
        className="op-handle"
        aria-label={`${spot.code} ${spot.name} 순서 옮기기`}
        {...attributes}
        {...listeners}
      >
        ⠿
      </button>
      <span className="op-index">{index + 1}</span>
      <span className="op-code">{spot.code}</span>
      <span className="op-name">{spot.name}</span>
      {spot.cluster_key && <span className="badge badge-draft" title="같은 묶음은 붙어 있어야 합니다">묶음 {spot.cluster_key}</span>}
      <span className="spacer" />
      <Button size="sm" variant="ghost" aria-label={`${spot.code} 위로`} disabled={index === 0} onClick={() => onMove(-1)}>↑</Button>
      <Button size="sm" variant="ghost" aria-label={`${spot.code} 아래로`} disabled={last} onClick={() => onMove(1)}>↓</Button>
    </li>
  )
}
