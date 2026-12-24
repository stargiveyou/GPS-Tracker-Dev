// 앱 미리보기: 멈춰 있거나 천천히 갈 때(토스트 + 설명 카드)와 주행 중(헤드업 알림 + 음성)
import { useState } from 'react'
import { mediaUrl, type SpotImage } from '../../api'
import { renderMarkdown } from '../../lib/markdown'
import { rules } from '../../lib/rules'

type Mode = 'stopped' | 'driving'

export function AppPreview({ code, name, summary, body, images }: {
  code: string
  name: string
  summary: string
  body: string
  images: readonly SpotImage[]
}) {
  const [mode, setMode] = useState<Mode>('stopped')
  const speed = rules.driving_speed_kmh
  const cover = images[0]
  const title = `${code || '번호'} ${name || '이름 없음'}`
  const tooLong = [...summary].length > rules.admin_warnings.summary_max_chars

  return (
    <section className="card app-preview">
      <h2>앱 미리보기</h2>
      <div className="row" role="group" aria-label="미리보기 상황">
        <button type="button" className={`seg${mode === 'stopped' ? ' on' : ''}`} aria-pressed={mode === 'stopped'} onClick={() => setMode('stopped')}>
          {speed}km/h 미만
        </button>
        <button type="button" className={`seg${mode === 'driving' ? ' on' : ''}`} aria-pressed={mode === 'driving'} onClick={() => setMode('driving')}>
          주행 중 ({speed}km/h 이상)
        </button>
      </div>
      <p className="muted small">
        {mode === 'stopped'
          ? '지점에 다가가면 토스트가 뜨고 설명 페이지가 열립니다.'
          : `주행 중(${speed}km/h 이상)에는 설명 페이지를 자동으로 열지 않습니다. 헤드업 알림과 음성으로만 알려 줍니다.`}
      </p>

      <div className="phone" aria-label="휴대폰 화면">
        <div className="phone-notch" />
        {mode === 'stopped' ? (
          <div className="phone-screen" data-testid="preview-stopped">
            <div className="app-toast" data-testid="preview-toast">
              <div className="app-toast-title">{title}</div>
              {summary && <div className="app-toast-text">{summary}</div>}
            </div>
            <article className="app-card">
              {cover
                ? <img className="app-card-cover" src={mediaUrl(cover.path)} alt={cover.caption || ''} />
                : <div className="app-card-cover empty">대표 사진 없음</div>}
              {cover?.caption && <div className="app-card-caption">{cover.caption}</div>}
              <div className="app-card-body">
                <div className="app-card-code">{code}</div>
                <h3>{name || '이름 없음'}</h3>
                {summary && <p className="app-card-summary">{summary}</p>}
                <div className="markdown" dangerouslySetInnerHTML={{ __html: renderMarkdown(body) }} />
                {images.length > 1 && <div className="muted small">사진 {images.length}장 (넘겨 보기)</div>}
              </div>
            </article>
          </div>
        ) : (
          <div className="phone-screen driving" data-testid="preview-driving">
            <div className="headsup" data-testid="preview-headsup">
              <div className="headsup-app">GPS 근접 안내 · 지금</div>
              <div className="headsup-title">{title}</div>
              {summary && <div className="headsup-text">{summary}</div>}
            </div>
            <div className="driving-note">
              <div>음성: “{name || '이름 없음'}{summary ? `. ${summary}` : ''}”</div>
              <div className="muted small">설명 페이지는 멈춘 뒤 알림을 눌러 엽니다.</div>
            </div>
          </div>
        )}
      </div>
      {tooLong && <p className="field-msg error">요약이 {rules.admin_warnings.summary_max_chars}자를 넘어 알림에서 잘릴 수 있습니다.</p>}
    </section>
  )
}
