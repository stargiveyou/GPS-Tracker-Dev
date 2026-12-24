// 변경 이력: 최신순 표, 코스 필터(?group_id=), 행을 펼치면 바뀐 필드 비교, '이전 값으로 되돌리기'(PATCH)
import { Fragment, useMemo, useState } from 'react'
import { Link, useSearchParams } from 'react-router-dom'
import { api, errorMessage, type Change } from '../../api'
import {
  Alert, Button, EmptyState, GroupTabs, IssueList, Loading, PageHeader, useConfirm, useToast,
} from '../../components/ui'
import { useApi } from '../../hooks/useApi'
import { formatDateTime } from '../../lib/format'
import { paths } from '../../routes'
import {
  ENTITY_LABEL, changedFields, deletedEntityIds, describeAction, describeTarget, fieldLabel, formatValue, planRevert,
  type RevertPlan,
} from './changeDiff'
import { needsGroupData, reviewRevert, type RevertContext, type RevertReview } from './revertReview'
import './changes.css'

/** 처음 불러오는 개수와 서버 최대값 (server/src/app.mjs: 기본 50, 최대 200) */
const PAGE_SIZE = 50
const MAX_LIMIT = 200

export function ChangesPage() {
  const [search, setSearch] = useSearchParams()
  const groupId = search.get('group_id') || undefined
  const [limit, setLimit] = useState(PAGE_SIZE)
  const [open, setOpen] = useState<Set<string>>(() => new Set())
  const [reverting, setReverting] = useState<string | null>(null)
  const [revertError, setRevertError] = useState<string | null>(null)
  const confirm = useConfirm()
  const toast = useToast()

  const groups = useApi(() => api.listGroups(), [])
  const changes = useApi(() => api.listChanges({ group_id: groupId, limit }), [groupId, limit])

  const groupTitle = useMemo(() => new Map((groups.data ?? []).map((g) => [g.id, g.title])), [groups.data])
  const deleted = useMemo(
    () => deletedEntityIds(changes.data ?? [], groups.data ? new Set(groups.data.map((g) => g.id)) : undefined),
    [changes.data, groups.data],
  )
  const selectedExists = !groupId || groupTitle.has(groupId)

  const selectGroup = (id: string) => {
    setOpen(new Set())
    setLimit(PAGE_SIZE)
    setRevertError(null)
    setSearch(id ? { group_id: id } : {})
  }

  const toggle = (id: string) => setOpen((s) => {
    const next = new Set(s)
    if (next.has(id)) next.delete(id)
    else next.add(id)
    return next
  })

  /** 되돌리기 전 검사에 필요한 지금 값: 코스 상태(목록), 지점 상태·같은 코스 지점(getGroup) */
  const loadRevertContext = async (c: Change, plan: Extract<RevertPlan, { ok: true }>): Promise<RevertContext> => {
    const ctx: RevertContext = {}
    if (plan.entity === 'group') ctx.currentStatus = groups.data?.find((g) => g.id === plan.id)?.status
    const gid = plan.entity === 'group' ? plan.id : c.group_id
    if (!needsGroupData(plan) || !gid) return ctx
    const g = await api.getGroup(gid)
    ctx.spots = g.spots
    ctx.profile = g.road_profile
    ctx.currentStatus = plan.entity === 'group' ? g.status : g.spots.find((s) => s.id === plan.id)?.status
    return ctx
  }

  const revert = async (c: Change, plan: Extract<RevertPlan, { ok: true }>) => {
    setRevertError(null)
    let review: RevertReview
    setReverting(c.id)
    try {
      review = reviewRevert(c, plan, await loadRevertContext(c, plan))
    } catch (e) {
      setRevertError(errorMessage(e))
      return
    } finally {
      setReverting(null)
    }
    if (review.errors.length) {
      setRevertError(review.errors.join(' '))
      return
    }
    const ok = await confirm({
      title: '이전 값으로 되돌릴까요?',
      confirmLabel: review.warnings.length ? '경고를 확인했고 되돌리기' : '되돌리기',
      danger: review.danger,
      message: <RevertPreview change={c} plan={plan} review={review} />,
    })
    if (!ok) return
    setReverting(c.id)
    try {
      if (plan.entity === 'group') await api.updateGroup(plan.id, plan.patch)
      else await api.updateSpot(plan.id, plan.patch)
      toast.success(`${describeTarget(c)}을(를) 이전 값으로 되돌렸습니다`)
      await Promise.all([changes.reload(), plan.entity === 'group' ? groups.reload() : Promise.resolve()])
    } catch (e) {
      setRevertError(errorMessage(e))
    } finally {
      setReverting(null)
    }
  }

  const list = changes.data ?? []
  return (
    <>
      {groupId && selectedExists && <div className="changes-tabs"><GroupTabs groupId={groupId} /></div>}
      <PageHeader
        title="변경 이력"
        subtitle="누가 언제 무엇을 바꿨는지 최신순으로 보여 줍니다. 행을 누르면 바뀐 값을 비교하고 이전 값으로 되돌릴 수 있습니다."
        actions={(
          <label className="row changes-filter">
            <span className="small muted">코스</span>
            <select aria-label="코스 선택" value={groupId ?? ''} onChange={(e) => selectGroup(e.target.value)}>
              <option value="">전체 코스</option>
              {(groups.data ?? []).map((g) => <option key={g.id} value={g.id}>{g.title}</option>)}
              {groupId && groups.data && !selectedExists && <option value={groupId}>(삭제된 코스)</option>}
            </select>
          </label>
        )}
      />
      {groups.error && <Alert kind="warning">코스 목록을 불러오지 못했습니다: {groups.error}</Alert>}
      {changes.error && <Alert kind="error">{changes.error}</Alert>}
      {revertError && <Alert kind="error" title="되돌리지 못했습니다" onClose={() => setRevertError(null)}>{revertError}</Alert>}

      {changes.loading && !changes.data ? <Loading /> : list.length === 0 && !changes.error ? (
        <EmptyState>변경 이력이 없습니다.</EmptyState>
      ) : (
        <table className="table changes-table">
          <thead>
            <tr>
              <th className="changes-col-toggle" aria-label="펼치기" />
              <th>시각</th>
              <th>관리자</th>
              <th>대상</th>
              <th>동작</th>
            </tr>
          </thead>
          <tbody>
            {list.map((c) => {
              const isOpen = open.has(c.id)
              const showGroup = !groupId && c.entity !== 'group' && c.group_id
              return (
                <Fragment key={c.id}>
                  <tr className={`changes-row${isOpen ? ' open' : ''}`} onClick={() => toggle(c.id)}>
                    <td className="changes-col-toggle">
                      <button
                        type="button"
                        className="changes-toggle"
                        aria-expanded={isOpen}
                        aria-label={isOpen ? '접기' : '펼치기'}
                        onClick={(e) => { e.stopPropagation(); toggle(c.id) }}
                      >{isOpen ? '▾' : '▸'}</button>
                    </td>
                    <td className="nowrap">{formatDateTime(c.at)}</td>
                    <td>{c.actor ?? <span className="muted">(시스템)</span>}</td>
                    <td>
                      <span className="changes-entity">{ENTITY_LABEL[c.entity]}</span> {describeTarget(c)}
                      {showGroup && (
                        <div className="small muted">{groupTitle.get(c.group_id!) ?? '(삭제된 코스)'}</div>
                      )}
                    </td>
                    <td>{describeAction(c)}</td>
                  </tr>
                  {isOpen && (
                    <tr className="changes-detail">
                      <td colSpan={5}>
                        <ChangeDetail
                          change={c}
                          plan={planRevert(c, deleted)}
                          exists={!deleted.has(c.entity_id) && !(c.group_id && deleted.has(c.group_id))}
                          busy={reverting === c.id}
                          disabled={reverting !== null}
                          onRevert={revert}
                        />
                      </td>
                    </tr>
                  )}
                </Fragment>
              )
            })}
          </tbody>
        </table>
      )}
      {list.length >= limit && limit < MAX_LIMIT && (
        <div className="row changes-more">
          <Button onClick={() => setLimit(MAX_LIMIT)} busy={changes.loading}>최근 {MAX_LIMIT}건까지 보기</Button>
        </div>
      )}
    </>
  )
}

function ChangeDetail({ change, plan, exists, busy, disabled, onRevert }: {
  change: Change
  plan: RevertPlan
  exists: boolean
  busy: boolean
  disabled: boolean
  onRevert: (c: Change, plan: Extract<RevertPlan, { ok: true }>) => void
}) {
  const fields = changedFields(change)
  const target = !exists ? null
    : change.entity === 'group' ? paths.group(change.entity_id)
      : change.entity === 'spot' ? paths.spot(change.entity_id) : null
  return (
    <div className="stack">
      {fields.length === 0 ? <p className="muted">바뀐 필드가 없습니다.</p> : (
        <table className="changes-diff">
          <thead>
            <tr><th>필드</th><th>이전</th><th>이후</th></tr>
          </thead>
          <tbody>
            {fields.map((k) => (
              <tr key={k}>
                <th scope="row">{fieldLabel(k)}</th>
                <td className="changes-before">{change.before ? <ValueText k={k} v={change.before[k]} /> : <span className="muted">-</span>}</td>
                <td className="changes-after">{change.after ? <ValueText k={k} v={change.after[k]} /> : <span className="muted">-</span>}</td>
              </tr>
            ))}
          </tbody>
        </table>
      )}
      <div className="row">
        <Button
          variant="primary"
          size="sm"
          disabled={!plan.ok || disabled}
          busy={busy}
          onClick={() => { if (plan.ok) onRevert(change, plan) }}
        >이전 값으로 되돌리기</Button>
        {!plan.ok && <span className="small muted">{plan.reason}</span>}
        {plan.ok && plan.skipped.length > 0 && (
          <span className="small muted">{plan.skipped.map(fieldLabel).join(', ')}은(는) 되돌리지 않습니다</span>
        )}
        <span className="spacer" />
        {target && <Link className="small" to={target}>편집 화면 열기</Link>}
      </div>
    </div>
  )
}

function ValueText({ k, v }: { k: string; v: unknown }) {
  return <span className="changes-value">{formatValue(k, v)}</span>
}

/** 되돌리기 확인 창에 보여 줄 '지금 값 → 되돌릴 값' */
function RevertPreview({ change, plan, review }: {
  change: Change
  plan: Extract<RevertPlan, { ok: true }>
  review: RevertReview
}) {
  const patch = plan.patch as Record<string, unknown>
  return (
    <div className="stack">
      <p>{describeTarget(change)}의 아래 값을 {formatDateTime(change.at)} 이전 값으로 바꿉니다.</p>
      <table className="changes-diff">
        <thead>
          <tr><th>필드</th><th>이 기록 뒤 값</th><th>되돌릴 값</th></tr>
        </thead>
        <tbody>
          {plan.fields.map((k) => (
            <tr key={k}>
              <th scope="row">{fieldLabel(k)}</th>
              <td className="changes-after"><ValueText k={k} v={change.after?.[k]} /></td>
              <td className="changes-before"><ValueText k={k} v={patch[k]} /></td>
            </tr>
          ))}
        </tbody>
      </table>
      {review.notices.map((n) => <p key={n} className="changes-notice">{n}</p>)}
      <IssueList warnings={review.warnings} />
      <p className="small muted">이 기록 뒤에 같은 필드를 다시 고쳤다면 그 값도 덮어씁니다. 공개 중인 대상이면 앱에 바로 반영됩니다.</p>
    </div>
  )
}
