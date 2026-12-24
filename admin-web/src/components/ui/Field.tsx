import type { ReactNode } from 'react'

/** 입력 칸 한 줄: 라벨 + 입력 + 도움말/오류. children에 input/select/textarea를 넣는다 */
export function Field({ label, hint, error, children, inline }: {
  label: ReactNode
  hint?: ReactNode
  error?: ReactNode
  children: ReactNode
  inline?: boolean
}) {
  return (
    <label className={`field${inline ? ' field-inline' : ''}${error ? ' field-error' : ''}`}>
      <span className="field-label">{label}</span>
      {children}
      {error ? <span className="field-msg error">{error}</span> : hint ? <span className="field-msg">{hint}</span> : null}
    </label>
  )
}
