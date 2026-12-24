// 지도 화면 정보 창 내용 (카카오 CustomOverlay에 넣는 DOM). 글자는 textContent로만 넣어 HTML로 해석되지 않게 한다.
import type { SpotWithImages } from '@/api'
import { formatDistance, STATUS_LABEL } from '@/lib'
import type { SpotRadii } from './mapLogic'

/** 마커를 누르면 뜨는 정보 창. '지점 편집'은 onEdit, '×'는 onClose */
export function infoWindowContent(
  spot: Pick<SpotWithImages, 'code' | 'name' | 'status' | 'cluster_key' | 'summary'>,
  r: SpotRadii,
  on: { onEdit: () => void; onClose: () => void },
): HTMLElement {
  const box = document.createElement('div')
  box.className = 'mp-info'
  box.setAttribute('role', 'dialog')
  box.setAttribute('aria-label', `${spot.code} ${spot.name} 정보`)
  const title = document.createElement('strong')
  title.textContent = `${spot.code} ${spot.name}`
  const close = document.createElement('button')
  close.type = 'button'
  close.className = 'mp-info-close'
  close.setAttribute('aria-label', '닫기')
  close.textContent = '×'
  close.addEventListener('click', (e) => { e.stopPropagation(); on.onClose() })
  const head = document.createElement('div')
  head.className = 'mp-info-head'
  head.append(title, close)

  const lines = [
    `상태: ${STATUS_LABEL[spot.status]}`,
    `진입 ${formatDistance(r.enter)}${r.enterIsPreset ? ' (프리셋)' : ''} · 이탈 ${formatDistance(r.exit)}`,
    ...(spot.cluster_key ? [`묶음: ${spot.cluster_key}`] : []),
    ...(spot.summary ? [spot.summary] : []),
  ]
  const body = document.createElement('div')
  body.className = 'mp-info-body'
  for (const t of lines) {
    const p = document.createElement('div')
    p.textContent = t
    body.append(p)
  }
  const edit = document.createElement('button')
  edit.type = 'button'
  edit.className = 'btn btn-primary btn-sm'
  edit.textContent = '지점 편집'
  edit.addEventListener('click', (e) => { e.stopPropagation(); on.onEdit() })
  box.append(head, body, edit)
  return box
}
