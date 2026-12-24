// 코스 목록: 추가, 복제, 공개·해제·다시 공개, 완전 삭제(해제된 코스만), 앱 홈 순서(끌어서 놓기 또는 위·아래 버튼)
import { useMemo, useState, type CSSProperties, type ReactNode } from 'react'
import { Link, useNavigate } from 'react-router-dom'
import {
  DndContext, KeyboardSensor, PointerSensor, closestCenter, useSensor, useSensors, type DragEndEvent,
} from '@dnd-kit/core'
import {
  SortableContext, arrayMove, sortableKeyboardCoordinates, useSortable, verticalListSortingStrategy,
} from '@dnd-kit/sortable'
import { CSS } from '@dnd-kit/utilities'
import { api, errorMessage, type GroupListItem, type Status } from '../../api'
import {
  Alert, Button, EmptyState, Field, Loading, Modal, PageHeader, StatusBadge, useConfirm, useToast,
} from '../../components/ui'
import { useApi } from '../../hooks/useApi'
import { formatDateTime } from '../../lib/format'
import { ROAD_PROFILES, roadProfileLabel, rules, type RoadProfile } from '../../lib/rules'
import { paths } from '../../routes'
import { applyOrder, roadProfileHint, statusActions } from './groupForm'
import './groups.css'

export function GroupListPage() {
  const navigate = useNavigate()
  const confirm = useConfirm()
  const toast = useToast()
  const { data, error, loading, reload } = useApi(() => api.listGroups(), [])
  const [order, setOrder] = useState<string[] | null>(null)
  const [busy, setBusy] = useState<string | null>(null)
  const [actionError, setActionError] = useState<string | null>(null)
  const [creating, setCreating] = useState(false)

  const rows = useMemo(() => applyOrder(data ?? [], order), [data, order])
  const ids = rows.map((g) => g.id)
  const dirty = order !== null && (data ?? []).some((g, i) => ids[i] !== g.id)

  const sensors = useSensors(
    useSensor(PointerSensor, { activationConstraint: { distance: 4 } }),
    useSensor(KeyboardSensor, { coordinateGetter: sortableKeyboardCoordinates }),
  )

  const move = (from: number, to: number) => {
    if (to < 0 || to >= ids.length || from === to) return
    setOrder(arrayMove(ids, from, to))
  }
  const onDragEnd = ({ active, over }: DragEndEvent) => {
    if (!over || active.id === over.id) return
    move(ids.indexOf(String(active.id)), ids.indexOf(String(over.id)))
  }

  /** 버튼 동작 공통: 처리 중 표시, 실패하면 서버 메시지를 위에 그대로 */
  const act = async (key: string, fn: () => Promise<void>) => {
    setBusy(key)
    setActionError(null)
    try {
      await fn()
    } catch (e) {
      setActionError(errorMessage(e))
    } finally {
      setBusy(null)
    }
  }

  const saveOrder = () => act('order', async () => {
    await api.setGroupOrder(ids)
    toast.success('앱 홈 순서를 저장했습니다')
    await reload()
    setOrder(null)
  })

  const duplicate = (g: GroupListItem) => act(`dup:${g.id}`, async () => {
    const { id } = await api.duplicateGroup(g.id)
    toast.success(`"${g.title}"을(를) 복제했습니다. 새 코스는 작성 중 상태입니다`)
    navigate(paths.group(id))
  })

  const changeStatus = async (g: GroupListItem, to: Status) => {
    if (to === 'inactive') {
      const ok = await confirm({
        title: `"${g.title}" 코스를 해제할까요?`,
        message: '앱에서 사라집니다. 지점과 사진은 그대로 남고, 다시 공개할 수 있습니다.',
        confirmLabel: '해제',
        danger: true,
      })
      if (!ok) return
    }
    await act(`status:${g.id}`, async () => {
      await api.updateGroup(g.id, { status: to })
      toast.success(to === 'active' ? `"${g.title}"을(를) 공개했습니다` : `"${g.title}"을(를) 해제했습니다`)
      await reload()
    })
  }

  const remove = async (g: GroupListItem) => {
    const ok = await confirm({
      title: '코스 완전 삭제',
      message: (
        <>
          <p><b>{g.title}</b> 코스와 소속 지점 {g.total_spots}곳, 사진이 모두 지워집니다.</p>
          <p className="muted small">되돌릴 수 없습니다. 지운 내용은 변경 이력에만 남습니다.</p>
        </>
      ),
      typeToConfirm: g.title,
      typeToConfirmLabel: <>확인을 위해 코스 제목 <b>{g.title}</b> 을(를) 똑같이 입력하세요</>,
      confirmLabel: '완전 삭제',
      danger: true,
    })
    if (!ok) return
    await act(`del:${g.id}`, async () => {
      await api.deleteGroup(g.id, g.title)
      toast.success(`"${g.title}" 코스를 삭제했습니다`)
      await reload()
    })
  }

  return (
    <>
      <PageHeader
        title="코스 목록"
        subtitle="앱 홈에는 공개 코스가 이 순서로 보입니다. 행을 끌거나 ↑↓ 버튼으로 순서를 바꾼 뒤 저장하세요."
        actions={<Button variant="primary" onClick={() => setCreating(true)}>새 코스 추가</Button>}
      />
      {error && <Alert kind="error">{error}</Alert>}
      {actionError && <Alert kind="error" title="처리하지 못했습니다" onClose={() => setActionError(null)}>{actionError}</Alert>}
      {dirty && (
        <Alert kind="warning">
          <div className="row">
            <span>앱 홈 순서를 바꿨습니다. 저장해야 앱에 반영됩니다.</span>
            <span className="spacer" />
            <Button size="sm" onClick={() => setOrder(null)} disabled={busy === 'order'}>바꾸기 전으로</Button>
            <Button size="sm" variant="primary" onClick={() => void saveOrder()} busy={busy === 'order'}>순서 저장</Button>
          </div>
        </Alert>
      )}

      {loading && !data ? <Loading /> : rows.length === 0 && !error ? (
        <EmptyState>코스가 없습니다. '새 코스 추가'로 첫 코스를 만드세요.</EmptyState>
      ) : rows.length > 0 && (
        <DndContext sensors={sensors} collisionDetection={closestCenter} onDragEnd={onDragEnd}>
          <table className="table groups-table">
            <thead>
              <tr>
                <th className="groups-col-order">순서</th>
                <th>제목</th>
                <th>상태</th>
                <th>도로 유형</th>
                <th className="num">공개 지점 / 전체</th>
                <th>수정일</th>
                <th className="groups-col-actions">관리</th>
              </tr>
            </thead>
            <SortableContext items={ids} strategy={verticalListSortingStrategy}>
              <tbody>
                {rows.map((g, i) => (
                  <SortableRow key={g.id} id={g.id} index={i} count={rows.length} title={g.title} onMove={move}>
                    <td><Link to={paths.group(g.id)}>{g.title}</Link></td>
                    <td><StatusBadge status={g.status} /></td>
                    <td>{roadProfileLabel(g.road_profile)}</td>
                    <td className="num">{g.active_spots} / {g.total_spots}</td>
                    <td className="nowrap">{formatDateTime(g.updated_at)}</td>
                    <td>
                      <div className="row groups-actions">
                        <Button size="sm" onClick={() => void duplicate(g)} busy={busy === `dup:${g.id}`} disabled={busy !== null}>복제</Button>
                        {statusActions(g.status).map((a) => (
                          <Button
                            key={a.to}
                            size="sm"
                            variant={a.danger ? 'secondary' : 'primary'}
                            onClick={() => void changeStatus(g, a.to)}
                            busy={busy === `status:${g.id}`}
                            disabled={busy !== null}
                          >{a.label}</Button>
                        ))}
                        {g.status === 'inactive' && (
                          <Button size="sm" variant="danger" onClick={() => void remove(g)} busy={busy === `del:${g.id}`} disabled={busy !== null}>완전 삭제</Button>
                        )}
                      </div>
                    </td>
                  </SortableRow>
                ))}
              </tbody>
            </SortableContext>
          </table>
        </DndContext>
      )}

      <NewGroupModal
        open={creating}
        onClose={() => setCreating(false)}
        onCreated={(id) => { setCreating(false); navigate(paths.group(id)) }}
      />
    </>
  )
}

function SortableRow({ id, index, count, title, onMove, children }: {
  id: string
  index: number
  count: number
  title: string
  onMove: (from: number, to: number) => void
  children: ReactNode
}) {
  const { attributes, listeners, setNodeRef, setActivatorNodeRef, transform, transition, isDragging } = useSortable({ id })
  const style: CSSProperties = {
    transform: CSS.Translate.toString(transform),
    transition,
    position: 'relative',
    zIndex: isDragging ? 2 : undefined,
    background: isDragging ? '#eef3fe' : undefined,
  }
  return (
    <tr ref={setNodeRef} style={style} className={isDragging ? 'dragging' : undefined}>
      <td className="groups-col-order">
        <div className="row groups-order">
          <button
            type="button"
            ref={setActivatorNodeRef}
            className="drag-handle"
            aria-label={`${title} 끌어서 순서 바꾸기`}
            {...attributes}
            {...listeners}
          >⠿</button>
          <span className="groups-order-num">{index + 1}</span>
          <Button size="sm" variant="ghost" aria-label={`${title} 위로`} disabled={index === 0} onClick={() => onMove(index, index - 1)}>↑</Button>
          <Button size="sm" variant="ghost" aria-label={`${title} 아래로`} disabled={index === count - 1} onClick={() => onMove(index, index + 1)}>↓</Button>
        </div>
      </td>
      {children}
    </tr>
  )
}

function NewGroupModal({ open, onClose, onCreated }: { open: boolean; onClose: () => void; onCreated: (id: string) => void }) {
  const [title, setTitle] = useState('')
  const [profile, setProfile] = useState<RoadProfile>(rules.default_road_profile)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const [wasOpen, setWasOpen] = useState(open)
  if (open !== wasOpen) { // 열 때마다 비운다
    setWasOpen(open)
    if (open) { setTitle(''); setProfile(rules.default_road_profile); setError(null) }
  }
  const submit = async () => {
    if (!title.trim()) { setError('제목을 입력하세요'); return }
    setBusy(true)
    setError(null)
    try {
      const g = await api.createGroup({ title: title.trim(), road_profile: profile })
      onCreated(g.id)
    } catch (e) {
      setError(errorMessage(e))
    } finally {
      setBusy(false)
    }
  }
  return (
    <Modal
      open={open}
      title="새 코스 추가"
      onClose={() => { if (!busy) onClose() }}
      footer={(
        <>
          <Button onClick={onClose} disabled={busy}>취소</Button>
          <Button variant="primary" onClick={() => void submit()} busy={busy}>추가</Button>
        </>
      )}
    >
      <form onSubmit={(e) => { e.preventDefault(); void submit() }}>
        <Field label="제목">
          <input autoFocus value={title} onChange={(e) => setTitle(e.target.value)} placeholder="예: 홍성 역사 코스" />
        </Field>
        <Field label="도로 유형" hint={roadProfileHint(profile)}>
          <select value={profile} onChange={(e) => setProfile(e.target.value as RoadProfile)}>
            {ROAD_PROFILES.map((p) => <option key={p} value={p}>{roadProfileLabel(p)}</option>)}
          </select>
        </Field>
        <p className="small muted">새 코스는 작성 중 상태로 만들어집니다. 지점을 만들어 공개한 뒤 코스를 공개할 수 있습니다.</p>
      </form>
      {error && <Alert kind="error">{error}</Alert>}
    </Modal>
  )
}
