// 지점 목록 /groups/:groupId/spots — 상태 필터, 행에서 공개·해제·완전 삭제
import { Link, useParams, useSearchParams } from 'react-router-dom'
import { api, type GroupDetail, type SpotWithImages, type Status } from '../../api'
import { Alert, Button, EmptyState, Loading, PageHeader, StatusBadge } from '../../components/ui'
import { useApi } from '../../hooks/useApi'
import { effectiveEnterRadius, effectiveExitRadius, presetEnterRadius, roadProfileLabel, rules } from '../../lib/rules'
import { formatDateTime, STATUS_LABEL } from '../../lib/format'
import { paths } from '../../routes'
import { enterRadiusLabel } from './spotForm'
import { useSpotStatusActions } from './useSpotStatusActions'
import './spots.css'

type Filter = 'all' | Status
const FILTERS: Filter[] = ['all', 'draft', 'active', 'inactive']
const isFilter = (v: string | null): v is Filter => !!v && (FILTERS as string[]).includes(v)

export function SpotListPage() {
  const { groupId = '' } = useParams()
  const { data: group, error, loading, reload, setData } = useApi(() => api.getGroup(groupId), [groupId])
  const [search, setSearch] = useSearchParams()
  const statusParam = search.get('status')
  const filter: Filter = isFilter(statusParam) ? statusParam : 'all'
  const actions = useSpotStatusActions()

  if (loading && !group) return <Loading />
  if (error && !group) {
    return (
      <Alert kind="error" title="지점 목록을 불러오지 못했습니다">
        {error} <Button size="sm" onClick={() => void reload()}>다시 시도</Button>
      </Alert>
    )
  }
  if (!group) return null

  const profile = group.road_profile
  const counts = { all: group.spots.length, draft: 0, active: 0, inactive: 0 }
  for (const s of group.spots) counts[s.status]++
  const shown = filter === 'all' ? group.spots : group.spots.filter((s) => s.status === filter)
  // 코스 순서 = 공개 지점 사이의 순서 (sort_order 순으로 이미 정렬돼 온다)
  const courseOrder = new Map(group.spots.filter((s) => s.status === 'active').map((s, i) => [s.id, i + 1]))

  const setFilter = (f: Filter) => {
    const next = new URLSearchParams(search)
    if (f === 'all') next.delete('status')
    else next.set('status', f)
    setSearch(next, { replace: true })
  }

  /** 상태가 바뀌면 순서도 바뀌므로 코스를 다시 받는다. 받기 전에도 화면은 바로 바꿔 둔다 */
  const applyUpdate = (id: string, patch: Partial<SpotWithImages> | null) => {
    setData((g: GroupDetail | undefined) => g && ({
      ...g,
      spots: patch ? g.spots.map((s) => (s.id === id ? { ...s, ...patch } : s)) : g.spots.filter((s) => s.id !== id),
    }))
    void reload()
  }

  return (
    <>
      <PageHeader
        title={`지점 목록 · ${group.title}`}
        subtitle={`도로 유형 ${roadProfileLabel(profile)}: 진입 반경을 비운 지점은 프리셋 ${presetEnterRadius(profile)}m, 이탈 반경을 비우면 진입 × ${rules.exit_radius_ratio}`}
        actions={<Link className="btn btn-primary" to={paths.spotNew(groupId)}>새 지점</Link>}
      />

      <div className="row spot-filters" role="group" aria-label="상태 필터">
        {FILTERS.map((f) => (
          <Button
            key={f}
            size="sm"
            variant={filter === f ? 'primary' : 'secondary'}
            aria-pressed={filter === f}
            onClick={() => setFilter(f)}
          >
            {f === 'all' ? '전체' : STATUS_LABEL[f]} {counts[f]}
          </Button>
        ))}
      </div>

      {group.spots.length === 0 ? (
        <EmptyState>
          아직 지점이 없습니다. <Link to={paths.spotNew(groupId)}>새 지점</Link>을 만들어 지도에서 위치를 찍어 주세요.
        </EmptyState>
      ) : shown.length === 0 ? (
        <EmptyState>{STATUS_LABEL[filter as Status]} 상태인 지점이 없습니다.</EmptyState>
      ) : (
        <div className="table-wrap">
          <table className="table spot-table">
            <thead>
              <tr>
                <th className="num" title="공개 지점의 코스 순서 (길 안내 순서)">순서</th>
                <th>번호</th>
                <th>이름</th>
                <th>상태</th>
                <th className="num">진입 반경</th>
                <th className="num">이탈 반경</th>
                <th>묶음</th>
                <th className="num">사진</th>
                <th>수정일</th>
                <th aria-label="동작" />
              </tr>
            </thead>
            <tbody>
              {shown.map((s) => (
                <tr key={s.id} data-testid={`spot-row-${s.code}`}>
                  <td className="num">{courseOrder.get(s.id) ?? <span className="muted" title="공개 지점만 코스 순서가 있습니다">-</span>}</td>
                  <td><Link to={paths.spot(s.id)}>{s.code}</Link></td>
                  <td><Link to={paths.spot(s.id)}>{s.name}</Link></td>
                  <td><StatusBadge status={s.status} /></td>
                  <td className="num">
                    <span className={s.enter_radius == null ? 'muted' : undefined}>{enterRadiusLabel(s, profile)}</span>
                  </td>
                  <td className="num">
                    {s.exit_radius == null
                      ? <span className="muted" title={`진입 ${effectiveEnterRadius(s, profile)}m × ${rules.exit_radius_ratio}`}>자동 {effectiveExitRadius(s, profile)}m</span>
                      : `${s.exit_radius}m`}
                  </td>
                  <td>{s.cluster_key ?? <span className="muted">-</span>}</td>
                  <td className="num">{s.images.length}</td>
                  <td className="small">{formatDateTime(s.updated_at)}</td>
                  <td>
                    <div className="row spot-row-actions">
                      {s.status === 'draft' && (
                        <Button size="sm" busy={actions.isBusy(s.id, 'publish')} disabled={!!actions.busy}
                          onClick={async () => { const u = await actions.publish(s, group.spots, profile); if (u) applyUpdate(s.id, u) }}>
                          공개
                        </Button>
                      )}
                      {s.status === 'active' && (
                        <Button size="sm" busy={actions.isBusy(s.id, 'unpublish')} disabled={!!actions.busy}
                          onClick={async () => { const u = await actions.unpublish(s); if (u) applyUpdate(s.id, u) }}>
                          해제
                        </Button>
                      )}
                      {s.status === 'inactive' && (
                        <>
                          <Button size="sm" busy={actions.isBusy(s.id, 'publish')} disabled={!!actions.busy}
                            onClick={async () => { const u = await actions.publish(s, group.spots, profile); if (u) applyUpdate(s.id, u) }}>
                            다시 공개
                          </Button>
                          <Button size="sm" variant="danger" busy={actions.isBusy(s.id, 'delete')} disabled={!!actions.busy}
                            onClick={async () => { if (await actions.remove(s)) applyUpdate(s.id, null) }}>
                            완전 삭제
                          </Button>
                        </>
                      )}
                    </div>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </>
  )
}
