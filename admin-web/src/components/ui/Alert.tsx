import type { ReactNode } from 'react'
import type { Issue } from '../../lib/checks'

export type AlertKind = 'error' | 'warning' | 'info' | 'success'

/** 오류·경고·안내 상자 */
export function Alert({ kind = 'info', title, children, onClose }: {
  kind?: AlertKind
  title?: ReactNode
  children?: ReactNode
  onClose?: () => void
}) {
  return (
    <div className={`alert alert-${kind}`} role={kind === 'error' ? 'alert' : 'status'}>
      <div className="alert-body">
        {title && <strong className="alert-title">{title}</strong>}
        {children}
      </div>
      {onClose && <button type="button" className="alert-close" aria-label="닫기" onClick={onClose}>×</button>}
    </div>
  )
}

/** 저장 전 검사 결과 (lib/checks). 오류는 저장을 막고, 경고는 확인 후 저장 */
export function IssueList({ errors = [], warnings = [] }: { errors?: Issue[]; warnings?: Issue[] }) {
  if (!errors.length && !warnings.length) return null
  return (
    <div className="issue-list">
      {errors.length > 0 && (
        <Alert kind="error" title={`오류 ${errors.length}건 (저장할 수 없습니다)`}>
          <ul>{errors.map((i, n) => <li key={n}>{i.message}</li>)}</ul>
        </Alert>
      )}
      {warnings.length > 0 && (
        <Alert kind="warning" title={`경고 ${warnings.length}건`}>
          <ul>{warnings.map((i, n) => <li key={n}>{i.message}</li>)}</ul>
        </Alert>
      )}
    </div>
  )
}
