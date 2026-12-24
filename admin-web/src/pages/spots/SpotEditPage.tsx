// 지점 편집 /spots/:spotId 와 새 지점 /groups/:groupId/spots/new
import { useEffect, useMemo, useState } from 'react'
import { useNavigate, useParams } from 'react-router-dom'
import {
  api, errorMessage, isApiError, type GroupDetail, type Spot, type SpotImage, type SpotWithImages,
} from '../../api'
import {
  Alert, Button, Field, GroupTabs, IssueList, Loading, PageHeader, StatusBadge, useConfirm, useToast,
} from '../../components/ui'
import { useApi } from '../../hooks/useApi'
import { checkSpot, type CheckResult, type Issue } from '../../lib/checks'
import { formatDistance, haversine, type LatLng } from '../../lib/geo'
import { formatDateTime, STATUS_LABEL } from '../../lib/format'
import { renderMarkdown } from '../../lib/markdown'
import {
  effectiveEnterRadius, effectiveExitRadius, presetEnterRadius, roadProfile, roadProfileLabel, rules,
} from '../../lib/rules'
import { paths } from '../../routes'
import { AppPreview } from './AppPreview'
import { CoordinatePaste } from './CoordinatePaste'
import { SpotImages } from './SpotImages'
import { SpotMap } from './SpotMap'
import {
  EMPTY_FORM, clusterSuggestions, diffPatch, editingTourZone, fieldErrorMap, formToValues, formatCoord, formatErrors,
  mergeChecks, plusCodeReference, serverErrorField, spotToForm, valuesLatLng, valuesToCreate, valuesToSpotLike,
  type FormField, type SpotForm, type SpotValues,
} from './spotForm'
import { useSpotStatusActions } from './useSpotStatusActions'
import './spots.css'

export function SpotEditPage() {
  const { spotId, groupId } = useParams()
  const { data, error, loading, reload } = useApi(async () => {
    if (spotId) {
      const spot = await api.getSpot(spotId)
      const group = await api.getGroup(spot.group_id)
      return { spot: spot as SpotWithImages | null, group }
    }
    return { spot: null, group: await api.getGroup(groupId ?? '') }
  }, [spotId, groupId])

  if (loading) return <Loading />
  if (error || !data) {
    return (
      <Alert kind="error" title={spotId ? '지점을 불러오지 못했습니다' : '코스를 불러오지 못했습니다'}>
        {error} <Button size="sm" onClick={() => void reload()}>다시 시도</Button>
      </Alert>
    )
  }
  return (
    <>
      {data.spot && <div className="spot-tabs"><GroupTabs groupId={data.spot.group_id} /></div>}
      <SpotEditor key={data.spot?.id ?? `new-${data.group.id}`} group={data.group} initialSpot={data.spot} />
    </>
  )
}

function SpotEditor({ group: initialGroup, initialSpot }: { group: GroupDetail; initialSpot: SpotWithImages | null }) {
  const navigate = useNavigate()
  // 코스 데이터: 공개·해제·저장 뒤 다시 받아 '코스 순서 N번째'와 겹침 검사가 바로 맞게 한다
  const [group, setGroup] = useState<GroupDetail>(initialGroup)
  const confirm = useConfirm()
  const toast = useToast()
  const actions = useSpotStatusActions()
  const profile = group.road_profile
  const { min: rMin, max: rMax } = rules.enter_radius_range_m
  const exitMax = Math.round(rMax * rules.exit_radius_ratio)

  const [saved, setSaved] = useState<Spot | null>(initialSpot)
  const [images, setImages] = useState<SpotImage[]>(initialSpot?.images ?? [])
  const [form, setForm] = useState<SpotForm>(() => (initialSpot ? spotToForm(initialSpot) : EMPTY_FORM))
  const [showChecks, setShowChecks] = useState(false)
  const [serverIssues, setServerIssues] = useState<Issue[]>([])
  const [saveError, setSaveError] = useState<string | null>(null)
  const [saving, setSaving] = useState(false)
  const [focusKey, setFocusKey] = useState(0)
  const [bodyTab, setBodyTab] = useState<'write' | 'preview'>('write')

  const others = useMemo(() => group.spots.filter((s) => s.id !== saved?.id), [group, saved?.id])
  const values = formToValues(form)
  const pos = valuesLatLng(values)
  const radiusSpot = {
    enter_radius: Number.isNaN(values.enter_radius) ? null : values.enter_radius,
    exit_radius: Number.isNaN(values.exit_radius) ? null : values.exit_radius,
  }
  const enterR = effectiveEnterRadius(radiusSpot, profile)
  const exitR = effectiveExitRadius(radiusSpot, profile)
  const autoExit = Math.round(enterR * rules.exit_radius_ratio)
  const preset = presetEnterRadius(profile)
  const zone = useMemo(
    () => editingTourZone(others, { status: form.status, pos }),
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [others, form.status, pos?.lat, pos?.lng],
  )
  const reference = useMemo(
    () => plusCodeReference(group.spots, pos),
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [group.spots, pos?.lat, pos?.lng],
  )
  const clusters = useMemo(() => clusterSuggestions(group.spots), [group.spots])

  const runChecks = (v: SpotValues): CheckResult =>
    mergeChecks(formatErrors(v), checkSpot(valuesToSpotLike(v, saved?.id), others, profile))
  const checks = runChecks(values)
  const patch = saved ? diffPatch(saved, values) : null
  const dirty = saved ? Object.keys(patch!).length > 0 : JSON.stringify(form) !== JSON.stringify(EMPTY_FORM)
  const fe = fieldErrorMap([...(showChecks ? checks.errors : []), ...serverIssues])
  const courseOrder = saved?.status === 'active'
    ? group.spots.filter((s) => s.status === 'active').findIndex((s) => s.id === saved.id) + 1
    : 0
  const nearest = pos
    ? others.map((s) => ({ s, d: haversine(pos, { lat: s.lat, lng: s.lng }) })).sort((a, b) => a.d - b.d)[0]
    : undefined

  // 저장하지 않은 변경이 있으면 창을 닫기 전에 묻는다
  useEffect(() => {
    if (!dirty) return
    const onBefore = (e: BeforeUnloadEvent) => { e.preventDefault() }
    window.addEventListener('beforeunload', onBefore)
    return () => window.removeEventListener('beforeunload', onBefore)
  }, [dirty])

  const set = (k: FormField) => (v: string) => {
    setForm((f) => ({ ...f, [k]: v }))
    setServerIssues((xs) => xs.filter((x) => x.field !== k))
  }
  const setPos = (p: LatLng, focus = false) => {
    setForm((f) => ({ ...f, lat: formatCoord(p.lat), lng: formatCoord(p.lng) }))
    setServerIssues((xs) => xs.filter((x) => x.field !== 'lat'))
    if (focus) setFocusKey((n) => n + 1)
  }
  const normalizeCoord = (k: 'lat' | 'lng') => {
    const n = Number(form[k].trim())
    if (form[k].trim() && Number.isFinite(n)) set(k)(formatCoord(n))
  }

  async function save() {
    const v = formToValues(form)
    const result = runChecks(v)
    setShowChecks(true)
    setSaveError(null)
    if (result.errors.length) {
      toast.error(`오류 ${result.errors.length}건을 고친 뒤 저장해 주세요`)
      return
    }
    const body = saved ? diffPatch(saved, v) : null
    if (body && Object.keys(body).length === 0) {
      toast.info('바뀐 내용이 없습니다')
      return
    }
    if (result.warnings.length) {
      const ok = await confirm({
        title: `경고 ${result.warnings.length}건이 있습니다`,
        message: <><IssueList warnings={result.warnings} /><p>그래도 저장할까요?</p></>,
        confirmLabel: '경고를 확인했고 저장',
      })
      if (!ok) return
    }
    if (saved && body?.status === 'inactive' && saved.status === 'active') {
      const ok = await confirm({
        title: '이 지점을 해제할까요?',
        message: <p>앱에서 사라집니다. 코스 순서에서도 빠집니다.</p>,
        confirmLabel: '해제하고 저장',
        danger: true,
      })
      if (!ok) return
    }

    setSaving(true)
    setServerIssues([])
    try {
      if (!saved) {
        const created = await api.createSpot(group.id, valuesToCreate(v))
        toast.success('새 지점을 저장했습니다 (작성 중). 이제 사진을 올릴 수 있습니다')
        navigate(paths.spot(created.id), { replace: true })
        return
      }
      const updated = await api.updateSpot(saved.id, body!)
      setSaved(updated)
      setForm(spotToForm(updated))
      setShowChecks(false)
      toast.success('저장했습니다')
      void refreshGroup()
    } catch (e) {
      const f = isApiError(e) ? serverErrorField(e.field, e.constraint) : null
      if (f) setServerIssues([{ field: f, message: errorMessage(e) }])
      setSaveError(errorMessage(e))
    } finally {
      setSaving(false)
    }
  }

  /** 코스 데이터를 다시 받는다. 실패해도 편집은 계속할 수 있으니 조용히 넘긴다 (다음에 열 때 맞춰진다) */
  async function refreshGroup() {
    try {
      setGroup(await api.getGroup(group.id))
    } catch {
      /* 무시 */
    }
  }

  const afterStatus = (u: Spot | null) => {
    if (!u) return
    setSaved(u)
    setForm(spotToForm(u))
    void refreshGroup()
  }

  async function reloadImages() {
    if (!saved) return
    try {
      setImages((await api.getSpot(saved.id)).images)
    } catch (e) {
      toast.error(errorMessage(e))
    }
  }

  const statusLocked = dirty ? '저장하지 않은 변경이 있습니다. 먼저 저장하세요' : undefined
  const statusButtons = saved && (
    <>
      {saved.status === 'draft' && (
        <Button disabled={dirty || !!actions.busy} title={statusLocked} busy={actions.isBusy(saved.id, 'publish')}
          onClick={async () => afterStatus(await actions.publish(saved, group.spots, profile))}>공개</Button>
      )}
      {saved.status === 'active' && (
        <Button disabled={dirty || !!actions.busy} title={statusLocked} busy={actions.isBusy(saved.id, 'unpublish')}
          onClick={async () => afterStatus(await actions.unpublish(saved))}>해제</Button>
      )}
      {saved.status === 'inactive' && (
        <>
          <Button disabled={dirty || !!actions.busy} title={statusLocked} busy={actions.isBusy(saved.id, 'publish')}
            onClick={async () => afterStatus(await actions.publish(saved, group.spots, profile))}>다시 공개</Button>
          <Button variant="danger" disabled={dirty || !!actions.busy} title={statusLocked} busy={actions.isBusy(saved.id, 'delete')}
            onClick={async () => { if (await actions.remove(saved)) navigate(paths.spots(group.id), { replace: true }) }}>완전 삭제</Button>
        </>
      )}
    </>
  )
  const saveButton = (
    <Button variant="primary" busy={saving} disabled={!!actions.busy || (!!saved && !dirty)} onClick={() => void save()}>
      {saved ? '저장' : '새 지점 저장'}
    </Button>
  )
  const summaryLen = [...form.summary].length
  const summaryMax = rules.admin_warnings.summary_max_chars

  return (
    <>
      <PageHeader
        back={{ to: paths.spots(group.id), label: `${group.title} 지점 목록` }}
        title={saved ? <>{saved.code} {saved.name} <StatusBadge status={saved.status} /></> : '새 지점'}
        subtitle={saved
          ? `마지막 수정 ${formatDateTime(saved.updated_at)}${courseOrder ? ` · 코스 순서 ${courseOrder}번째 (코스 순서 화면에서 바꿉니다)` : ''}${dirty ? ' · 저장하지 않은 변경 있음' : ''}`
          : '저장하면 작성 중(draft)으로 만들어지고, 앱에는 공개해야 보입니다'}
        actions={<>{statusButtons}{saveButton}</>}
      />

      {showChecks && <IssueList errors={checks.errors} warnings={checks.warnings} />}
      {saveError && <Alert kind="error" title="저장하지 못했습니다" onClose={() => setSaveError(null)}>{saveError}</Alert>}

      <div className="spot-edit-grid">
        <div className="stack">
          <section className="card">
            <h2>기본 정보</h2>
            <div className="grid-2 tight">
              <Field label="번호" hint="이름표일 뿐 순서와는 관계없습니다 (예: 6-2)" error={fe.code}>
                <input value={form.code} maxLength={20} onChange={(e) => set('code')(e.target.value)} />
              </Field>
              <Field label="상태" error={fe.status}
                hint={saved ? '공개하면 코스 맨 끝 순서로 갑니다' : '새 지점은 작성 중으로 저장됩니다. 저장한 뒤 공개하세요'}>
                <select value={form.status} disabled={!saved} onChange={(e) => set('status')(e.target.value)}>
                  {(['draft', 'active', 'inactive'] as const).map((s) => <option key={s} value={s}>{STATUS_LABEL[s]}</option>)}
                </select>
              </Field>
            </div>
            <Field label="이름" error={fe.name}>
              <input value={form.name} maxLength={100} onChange={(e) => set('name')(e.target.value)} />
            </Field>
            <Field
              label={`한 줄 요약 (${summaryLen}/${summaryMax}자)`}
              error={fe.summary}
              hint={summaryLen > summaryMax
                ? <span className="warn">{summaryMax}자를 넘어 알림에서 잘릴 수 있습니다</span>
                : '토스트와 헤드업 알림, 음성에 쓰입니다'}
            >
              <input value={form.summary} maxLength={500} onChange={(e) => set('summary')(e.target.value)} />
            </Field>
            <Field label="묶음 (cluster_key)" error={fe.cluster_key}
              hint={`너무 가까운 지점끼리 같은 값을 넣으면 앱이 한 번만 알립니다.${clusters.length ? ` 이 코스의 묶음: ${clusters.join(', ')}` : ''}`}>
              <input value={form.cluster_key} maxLength={40} list="spot-cluster-keys" placeholder="비우면 묶지 않음"
                onChange={(e) => set('cluster_key')(e.target.value)} />
            </Field>
            <datalist id="spot-cluster-keys">{clusters.map((c) => <option key={c} value={c} />)}</datalist>
          </section>

          <section className="card">
            <h2>반경</h2>
            <p className="muted small">
              도로 유형 {roadProfileLabel(profile)}: 프리셋 진입 반경 {preset}m. 앱은 빨리 달릴수록 진입 반경을
              속도 × {roadProfile(profile).speed_factor_s}초까지 넓힙니다.
            </p>
            <Field
              label="진입 반경 (m)"
              error={fe.enter_radius}
              hint={form.enter_radius.trim()
                ? `허용 ${rMin}~${rMax}m`
                : `비워 두면 프리셋 ${preset}m를 씁니다 (지금 프리셋 ${preset}m)`}
            >
              <input type="number" inputMode="numeric" min={rMin} max={rMax} step={1} value={form.enter_radius}
                placeholder={`프리셋 ${preset}`} onChange={(e) => set('enter_radius')(e.target.value)} />
            </Field>
            <div className="row radius-slider">
              <input type="range" aria-label="진입 반경 슬라이더" min={rMin} max={rMax} step={1}
                value={Math.min(rMax, Math.max(rMin, enterR))} onChange={(e) => set('enter_radius')(e.target.value)} />
              <Button size="sm" disabled={!form.enter_radius} onClick={() => set('enter_radius')('')}>프리셋 사용</Button>
            </div>
            <Field
              label="이탈 반경 (m)"
              error={fe.exit_radius}
              hint={form.exit_radius.trim()
                ? `진입 반경(${enterR}m)보다 크고 ${exitMax}m 이하`
                : `비워 두면 진입 × ${rules.exit_radius_ratio} = ${autoExit}m`}
            >
              <input type="number" inputMode="numeric" min={rMin} max={exitMax} step={1} value={form.exit_radius}
                placeholder={`자동 ${autoExit}`} onChange={(e) => set('exit_radius')(e.target.value)} />
            </Field>
          </section>

          <section className="card">
            <div className="row">
              <h2>본문</h2>
              <span className="spacer" />
              <div className="row" role="tablist" aria-label="본문 보기">
                <button type="button" role="tab" className={`seg${bodyTab === 'write' ? ' on' : ''}`} aria-selected={bodyTab === 'write'} onClick={() => setBodyTab('write')}>쓰기</button>
                <button type="button" role="tab" className={`seg${bodyTab === 'preview' ? ' on' : ''}`} aria-selected={bodyTab === 'preview'} onClick={() => setBodyTab('preview')}>미리보기</button>
              </div>
            </div>
            {bodyTab === 'write' ? (
              <Field label="본문 (마크다운)" error={fe.body} hint="**굵게**, # 제목, - 목록, [링크](주소)를 쓸 수 있습니다">
                <textarea className="body-editor" value={form.body} onChange={(e) => set('body')(e.target.value)} />
              </Field>
            ) : (
              <div className="markdown body-preview" data-testid="body-preview"
                dangerouslySetInnerHTML={{ __html: form.body.trim() ? renderMarkdown(form.body) : '<p class="muted">본문이 비어 있습니다</p>' }} />
            )}
          </section>
        </div>

        <div className="stack">
          <section className="card">
            <h2>좌표</h2>
            <CoordinatePaste reference={reference} onResolved={(p) => setPos(p, true)} />
            <div className="grid-2 tight">
              <Field label="위도">
                <input inputMode="decimal" value={form.lat} placeholder="36.515313"
                  onChange={(e) => set('lat')(e.target.value)} onBlur={() => normalizeCoord('lat')} />
              </Field>
              <Field label="경도">
                <input inputMode="decimal" value={form.lng} placeholder="126.593953"
                  onChange={(e) => set('lng')(e.target.value)} onBlur={() => normalizeCoord('lng')} />
              </Field>
            </div>
            {fe.lat && <p className="field-msg error coord-error" role="alert">{fe.lat}</p>}
            {nearest && (
              <p className="muted small">가장 가까운 지점: {nearest.s.code}번 {nearest.s.name} ({formatDistance(nearest.d)}, {STATUS_LABEL[nearest.s.status]})</p>
            )}
            <SpotMap
              pos={pos}
              enterRadius={enterR}
              exitRadius={exitR}
              others={others}
              profile={profile}
              zone={zone}
              onPick={(p) => setPos(p)}
              focusKey={focusKey}
            />
          </section>

          <AppPreview code={values.code} name={values.name} summary={form.summary} body={form.body} images={images} />
        </div>
      </div>

      <SpotImages spotId={saved?.id ?? null} images={images} onChange={setImages} onReload={reloadImages} />

      <div className="row spot-edit-foot">
        <span className="spacer" />
        {saveButton}
      </div>
    </>
  )
}
