// 코스 편집: 제목, 한 줄 설명, 본문(마크다운 미리보기), 도로 유형, 대표 사진, 공개 상태. 바뀐 필드만 PATCH 한다.
import { useRef, useState } from 'react'
import { Link, useParams } from 'react-router-dom'
import { api, errorMessage, mediaUrl, type Group, type GroupDetail, type SizeWarning, type Status } from '../../api'
import {
  Alert, Button, Field, Loading, PageHeader, StatusBadge, useConfirm, useToast,
} from '../../components/ui'
import { useApi } from '../../hooks/useApi'
import { formatBytes, shrinkImage, sizeWarningMessage, splitSizeWarning } from '../../lib/image'
import { formatDateTime } from '../../lib/format'
import { renderMarkdown } from '../../lib/markdown'
import { ROAD_PROFILES, isSummaryTooLong, roadProfileLabel, rules, type RoadProfile } from '../../lib/rules'
import { paths } from '../../routes'
import {
  countSpots, exitRadiusConflictMessage, exitRadiusConflicts, formFromGroup, groupPatch, roadProfileHint, statusActions,
  type GroupForm,
} from './groupForm'
import './groups.css'

export function GroupEditPage() {
  const { groupId = '' } = useParams()
  const { data, error, loading, setData } = useApi(() => api.getGroup(groupId), [groupId])
  if (loading && !data) return <Loading />
  if (error && !data) {
    return (
      <>
        <PageHeader title="코스 편집" back={{ to: paths.groups(), label: '코스 목록' }} />
        <Alert kind="error">{error}</Alert>
      </>
    )
  }
  if (!data) return null
  return (
    <GroupEditor
      key={data.id}
      detail={data}
      onSaved={(row) => setData((d) => (d ? { ...d, ...row } : d))}
    />
  )
}

function GroupEditor({ detail, onSaved }: { detail: GroupDetail; onSaved: (row: Group) => void }) {
  const confirm = useConfirm()
  const toast = useToast()
  const [form, setForm] = useState<GroupForm>(() => formFromGroup(detail))
  const [preview, setPreview] = useState(false)
  const [saving, setSaving] = useState(false)
  const [saveError, setSaveError] = useState<string | null>(null)
  const [statusBusy, setStatusBusy] = useState(false)
  const [statusError, setStatusError] = useState<string | null>(null)
  const [coverBusy, setCoverBusy] = useState(false)
  const [coverError, setCoverError] = useState<string | null>(null)
  const [coverInfo, setCoverInfo] = useState<string | null>(null)
  const [coverWarning, setCoverWarning] = useState<SizeWarning | null>(null)
  const fileRef = useRef<HTMLInputElement>(null)

  const base = detail // 서버에 저장된 값 (저장·상태 변경 뒤 onSaved로 갱신된다)
  const patch = groupPatch(base, form)
  const changed = Object.keys(patch).length > 0
  const titleEmpty = !form.title.trim()
  const counts = countSpots(detail.spots)
  const summaryLen = [...form.summary].length
  const summaryLong = isSummaryTooLong(form.summary)
  // 도로 유형을 바꾸면 진입 반경(프리셋)이 지정된 이탈 반경 이상이 되는 지점이 있는지 (있으면 저장을 막는다)
  const conflicts = patch.road_profile ? exitRadiusConflicts(detail.spots, patch.road_profile) : []
  const set = <K extends keyof GroupForm>(k: K, v: GroupForm[K]) => setForm((f) => ({ ...f, [k]: v }))

  const save = async () => {
    if (titleEmpty) { setSaveError('제목을 입력하세요'); return }
    if (!changed) return
    if (conflicts.length) { setSaveError(exitRadiusConflictMessage(form.road_profile, conflicts)); return }
    setSaving(true)
    setSaveError(null)
    try {
      const row = await api.updateGroup(base.id, patch)
      onSaved(row)
      setForm((f) => ({ ...f, ...Object.fromEntries(Object.keys(patch).map((k) => [k, row[k as keyof GroupForm]])) }))
      toast.success('저장했습니다')
    } catch (e) {
      setSaveError(errorMessage(e))
    } finally {
      setSaving(false)
    }
  }

  const changeStatus = async (to: Status) => {
    if (to === 'inactive') {
      const ok = await confirm({
        title: '코스를 해제할까요?',
        message: '앱에서 사라집니다. 지점과 사진은 그대로 남고, 다시 공개할 수 있습니다.',
        confirmLabel: '해제',
        danger: true,
      })
      if (!ok) return
    }
    setStatusBusy(true)
    setStatusError(null)
    try {
      const row = await api.updateGroup(base.id, { status: to })
      onSaved(row)
      toast.success(to === 'active' ? '코스를 공개했습니다' : '코스를 해제했습니다')
    } catch (e) {
      setStatusError(errorMessage(e))
    } finally {
      setStatusBusy(false)
    }
  }

  const uploadCover = async (file: File | undefined) => {
    if (!file) return
    setCoverBusy(true)
    setCoverError(null)
    setCoverInfo(null)
    setCoverWarning(null)
    try {
      const shrunk = await shrinkImage(file)
      const { row, warning } = splitSizeWarning(await api.uploadGroupCover(base.id, shrunk.blob))
      onSaved(row)
      setCoverWarning(warning)
      setCoverInfo(shrunk.original
        ? `${formatBytes(file.size)} 그대로 올렸습니다`
        : `${formatBytes(file.size)} → ${formatBytes(shrunk.blob.size)} (${shrunk.width}×${shrunk.height})로 줄여 올렸습니다`)
      toast.success('대표 사진을 바꿨습니다')
    } catch (e) {
      setCoverError(errorMessage(e))
    } finally {
      setCoverBusy(false)
      if (fileRef.current) fileRef.current.value = ''
    }
  }

  return (
    <>
      <PageHeader
        title={<>{base.title} <StatusBadge status={base.status} /></>}
        subtitle={`마지막 수정 ${formatDateTime(base.updated_at)}`}
        back={{ to: paths.groups(), label: '코스 목록' }}
        actions={(
          <Button variant="primary" onClick={() => void save()} busy={saving} disabled={!changed || titleEmpty || conflicts.length > 0}>
            {changed ? '저장' : '바뀐 내용 없음'}
          </Button>
        )}
      />

      <div className="group-edit">
        <div className="stack">
          <section className="card">
            <h2>기본 정보</h2>
            {saveError && <Alert kind="error" title="저장하지 못했습니다" onClose={() => setSaveError(null)}>{saveError}</Alert>}
            <Field label="제목" error={titleEmpty ? '제목을 입력하세요' : undefined}>
              <input value={form.title} onChange={(e) => set('title', e.target.value)} />
            </Field>
            <Field
              label="한 줄 설명"
              hint={summaryLong
                ? undefined
                : `앱 홈 카드에 보입니다 (${summaryLen}/${rules.admin_warnings.summary_max_chars}자 권장)`}
              error={summaryLong
                ? `${rules.admin_warnings.summary_max_chars}자를 넘으면 앱에서 잘릴 수 있습니다 (지금 ${summaryLen}자)`
                : undefined}
            >
              <input value={form.summary} onChange={(e) => set('summary', e.target.value)} />
            </Field>
            <Field
              label="도로 유형"
              hint={`${roadProfileHint(form.road_profile)}. 반경을 비워 둔 지점 ${counts.presetRadius}곳에 적용됩니다.`}
              error={conflicts.length
                ? `${roadProfileHint(form.road_profile)}. 이탈 반경이 새 진입 반경보다 크지 않은 지점 ${conflicts.length}곳이 있어 저장할 수 없습니다.`
                : undefined}
            >
              <select value={form.road_profile} onChange={(e) => set('road_profile', e.target.value as RoadProfile)}>
                {ROAD_PROFILES.map((p) => <option key={p} value={p}>{roadProfileLabel(p)}</option>)}
              </select>
            </Field>
            {conflicts.length > 0 && (
              <Alert kind="error" title="도로 유형을 바꿀 수 없습니다">
                <p>
                  진입 반경을 비워 둔(프리셋 사용) 지점은 '{roadProfileLabel(form.road_profile)}' 진입 반경을 쓰게 되는데,
                  아래 지점은 지정한 이탈 반경이 그보다 크지 않습니다. 지점 편집에서 이탈 반경을 늘리거나 비운 뒤 다시 저장하세요.
                </p>
                <ul className="group-radius-conflicts">
                  {conflicts.map((c) => (
                    <li key={c.id}>
                      <Link to={paths.spot(c.id)}>{c.code}번 {c.name}</Link>: 이탈 반경 {c.exit}m ≤ 새 진입 반경 {c.enter}m
                    </li>
                  ))}
                </ul>
              </Alert>
            )}

            <div className="field">
              <div className="row">
                <span className="field-label">본문 설명 (마크다운)</span>
                <span className="spacer" />
                <div className="seg" role="tablist" aria-label="본문 보기">
                  <button type="button" role="tab" aria-selected={!preview} className={!preview ? 'on' : ''} onClick={() => setPreview(false)}>편집</button>
                  <button type="button" role="tab" aria-selected={preview} className={preview ? 'on' : ''} onClick={() => setPreview(true)}>미리보기</button>
                </div>
              </div>
              {preview ? (
                <div
                  className="markdown group-body-preview"
                  data-testid="body-preview"
                  dangerouslySetInnerHTML={{ __html: form.body.trim() ? renderMarkdown(form.body) : '<p class="muted">본문이 비어 있습니다.</p>' }}
                />
              ) : (
                <textarea
                  aria-label="본문 설명"
                  className="group-body-input"
                  value={form.body}
                  onChange={(e) => set('body', e.target.value)}
                  placeholder="코스 상세 화면에 보일 설명. **굵게**, - 목록, [링크](https://...) 를 쓸 수 있습니다."
                />
              )}
            </div>
            {changed && (
              <p className="small muted">저장 안 한 항목: {Object.keys(patch).map(formLabel).join(', ')}</p>
            )}
          </section>
        </div>

        <div className="stack">
          <section className="card">
            <h2>공개 상태</h2>
            <div className="row">
              <StatusBadge status={base.status} />
              <span className="small muted">
                {base.status === 'active' ? '앱 홈에 보입니다' : base.status === 'draft' ? '작성 중이라 앱에 보이지 않습니다' : '해제되어 앱에 보이지 않습니다'}
              </span>
            </div>
            <div className="row group-status-actions">
              {statusActions(base.status).map((a) => (
                <Button
                  key={a.to}
                  variant={a.danger ? 'danger' : 'primary'}
                  onClick={() => void changeStatus(a.to)}
                  busy={statusBusy}
                >{a.label}</Button>
              ))}
            </div>
            {base.status === 'inactive' && <p className="small muted">완전 삭제는 코스 목록에서 할 수 있습니다.</p>}
            {statusError && <Alert kind="error" title="상태를 바꾸지 못했습니다" onClose={() => setStatusError(null)}>{statusError}</Alert>}
          </section>

          <section className="card">
            <h2>대표 사진</h2>
            {base.cover_path
              ? <img className="group-cover" src={mediaUrl(base.cover_path)} alt={`${base.title} 대표 사진`} />
              : <div className="group-cover empty-cover muted small">대표 사진이 없습니다</div>}
            <label className="btn btn-secondary group-cover-pick">
              {coverBusy ? '올리는 중…' : base.cover_path ? '사진 바꾸기' : '사진 올리기'}
              <input
                ref={fileRef}
                type="file"
                accept="image/*"
                aria-label="대표 사진 파일"
                disabled={coverBusy}
                hidden
                onChange={(e) => void uploadCover(e.target.files?.[0])}
              />
            </label>
            <p className="small muted">올리기 전에 브라우저에서 {rules.admin_warnings.upload_target_kb}KB 안팎으로 줄입니다.</p>
            {coverInfo && <p className="small">{coverInfo}</p>}
            {coverWarning && (
              <Alert kind="warning" title="대표 사진이 목표 크기보다 큽니다" onClose={() => setCoverWarning(null)}>
                {sizeWarningMessage(coverWarning)}
              </Alert>
            )}
            {coverError && <Alert kind="error" title="사진을 올리지 못했습니다" onClose={() => setCoverError(null)}>{coverError}</Alert>}
          </section>

          <section className="card">
            <h2>이 코스의 지점</h2>
            <p>
              전체 <b>{counts.total}</b>곳 · 공개 <b>{counts.active}</b> · 작성 중 <b>{counts.draft}</b> · 해제 <b>{counts.inactive}</b>
            </p>
            <ul className="group-links">
              <li><Link to={paths.spots(base.id)}>지점 목록</Link></li>
              <li><Link to={paths.spotNew(base.id)}>새 지점 추가</Link></li>
              <li><Link to={paths.map(base.id)}>지도</Link></li>
              <li><Link to={paths.order(base.id)}>코스 순서</Link></li>
              <li><Link to={paths.changes(base.id)}>변경 이력</Link></li>
            </ul>
          </section>
        </div>
      </div>
    </>
  )
}

const FORM_LABEL: Record<keyof GroupForm, string> = {
  title: '제목', summary: '한 줄 설명', body: '본문 설명', road_profile: '도로 유형',
}
function formLabel(k: string): string {
  return FORM_LABEL[k as keyof GroupForm] ?? k
}
