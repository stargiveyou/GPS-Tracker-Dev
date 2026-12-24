import type { ReactNode } from 'react'
import { Link } from 'react-router-dom'

/** 화면 제목 줄: 왼쪽 제목(과 뒤로 링크), 오른쪽 버튼들 */
export function PageHeader({ title, subtitle, back, actions }: {
  title: ReactNode
  subtitle?: ReactNode
  back?: { to: string; label: string }
  actions?: ReactNode
}) {
  return (
    <div className="page-header">
      <div>
        {back && <Link className="back-link" to={back.to}>← {back.label}</Link>}
        <h1>{title}</h1>
        {subtitle && <p className="muted">{subtitle}</p>}
      </div>
      {actions && <div className="page-actions">{actions}</div>}
    </div>
  )
}

export function EmptyState({ children }: { children: ReactNode }) {
  return <div className="empty">{children}</div>
}
