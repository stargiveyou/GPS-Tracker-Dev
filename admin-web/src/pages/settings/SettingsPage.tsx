// 설정: 앱 최소 버전(min_app_version) 보기·저장, 현재 공개 내용 버전(content version) 표시
import { useState } from 'react'
import { api, errorMessage, type Settings } from '../../api'
import { Alert, Button, Field, Loading, PageHeader, useToast } from '../../components/ui'
import { useApi } from '../../hooks/useApi'
import './settings.css'

export function SettingsPage() {
  const settings = useApi(() => api.getSettings(), [])
  const version = useApi(() => api.version(), [])
  return (
    <>
      <PageHeader title="설정" />
      <div className="grid-2">
        <section className="card">
          <h2>앱 최소 버전</h2>
          <p className="small muted">이 버전보다 낮은 앱은 업데이트 안내를 띄웁니다. 1.2.3 형식으로 적습니다.</p>
          {settings.error && <Alert kind="error">{settings.error}</Alert>}
          {settings.loading && !settings.data ? <Loading /> : settings.data && (
            <MinVersionForm
              key={settings.data.min_app_version}
              current={settings.data}
              onSaved={(s) => { settings.setData(s); void version.reload() }}
            />
          )}
        </section>
        <section className="card">
          <h2>공개 내용 버전</h2>
          <p className="small muted">공개 코스·지점·사진·경로가 바뀌면 서버가 번호를 올립니다. 앱은 이 번호가 바뀌었을 때만 묶음을 새로 받습니다.</p>
          {version.error && <Alert kind="error">{version.error}</Alert>}
          {version.loading && !version.data ? <Loading /> : version.data && (
            <div className="row">
              <span className="settings-version" data-testid="content-version">{version.data.version}</span>
              <span className="spacer" />
              <Button size="sm" onClick={() => void version.reload()} busy={version.loading}>새로 고침</Button>
            </div>
          )}
        </section>
      </div>
    </>
  )
}

function MinVersionForm({ current, onSaved }: { current: Settings; onSaved: (s: Settings) => void }) {
  const toast = useToast()
  const [value, setValue] = useState(current.min_app_version)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)
  const trimmed = value.trim()
  const changed = trimmed !== current.min_app_version
  const save = async () => {
    setBusy(true)
    setError(null)
    try {
      const s = await api.updateSettings({ min_app_version: trimmed })
      toast.success(`앱 최소 버전을 ${s.min_app_version}(으)로 저장했습니다`)
      onSaved(s)
    } catch (e) {
      setError(errorMessage(e))
    } finally {
      setBusy(false)
    }
  }
  return (
    <form onSubmit={(e) => { e.preventDefault(); if (changed && trimmed) void save() }}>
      <Field label="min_app_version" hint={`지금 저장된 값: ${current.min_app_version}`}>
        <input value={value} onChange={(e) => setValue(e.target.value)} placeholder="1.0.0" />
      </Field>
      {error && <Alert kind="error" title="저장하지 못했습니다">{error}</Alert>}
      <Button type="submit" variant="primary" busy={busy} disabled={!changed || !trimmed}>저장</Button>
    </form>
  )
}
