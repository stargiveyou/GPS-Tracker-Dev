import { createContext, useCallback, useContext, useState, type ReactNode } from 'react'
import { Alert } from './Alert'
import { Button } from './Button'
import { Modal } from './Modal'

export interface ConfirmOptions {
  title: ReactNode
  message?: ReactNode
  /** 확인 버튼 글자 (기본 '확인') */
  confirmLabel?: string
  cancelLabel?: string
  /** 빨간 확인 버튼 */
  danger?: boolean
  /** 이 글자를 똑같이 다시 입력해야 확인 버튼이 켜진다 (코스 제목, 지점 번호) */
  typeToConfirm?: string
  /** 다시 입력 칸 라벨 (기본 '확인을 위해 "{값}"을(를) 입력하세요') */
  typeToConfirmLabel?: ReactNode
}

export interface ConfirmDialogProps extends ConfirmOptions {
  open: boolean
  busy?: boolean
  /** 확인 뒤 서버 오류를 창 안에 보여 줄 때 */
  error?: string | null
  onConfirm: () => void
  onCancel: () => void
}

/** 확인 창 (제어 컴포넌트). 서버 호출 결과를 창 안에서 보여 주고 싶을 때 쓴다 */
export function ConfirmDialog({
  open, title, message, confirmLabel = '확인', cancelLabel = '취소', danger, typeToConfirm, typeToConfirmLabel,
  busy, error, onConfirm, onCancel,
}: ConfirmDialogProps) {
  const [typed, setTyped] = useState('')
  const [wasOpen, setWasOpen] = useState(open)
  if (open !== wasOpen) { // 열릴 때마다 입력을 비운다
    setWasOpen(open)
    if (open) setTyped('')
  }
  const ok = typeToConfirm === undefined || typed === typeToConfirm
  return (
    <Modal
      open={open}
      title={title}
      onClose={() => { if (!busy) onCancel() }}
      footer={(
        <>
          <Button onClick={onCancel} disabled={busy}>{cancelLabel}</Button>
          <Button variant={danger ? 'danger' : 'primary'} onClick={onConfirm} disabled={!ok} busy={busy}>{confirmLabel}</Button>
        </>
      )}
    >
      {message && <div className="confirm-message">{message}</div>}
      {typeToConfirm !== undefined && (
        <label className="field">
          <span className="field-label">{typeToConfirmLabel ?? <>확인을 위해 <b>{typeToConfirm}</b> 을(를) 똑같이 입력하세요</>}</span>
          <input
            autoFocus
            value={typed}
            onChange={(e) => setTyped(e.target.value)}
            onKeyDown={(e) => { if (e.key === 'Enter' && ok && !busy) onConfirm() }}
          />
        </label>
      )}
      {error && <Alert kind="error">{error}</Alert>}
    </Modal>
  )
}

type ConfirmFn = (opts: ConfirmOptions) => Promise<boolean>
const ConfirmContext = createContext<ConfirmFn | null>(null)

/** useConfirm()을 쓰려면 앱 바깥을 감싼다 (App.tsx에서 이미 감쌌다) */
export function ConfirmProvider({ children }: { children: ReactNode }) {
  const [state, setState] = useState<(ConfirmOptions & { resolve: (v: boolean) => void }) | null>(null)
  const confirm = useCallback<ConfirmFn>((opts) => new Promise((resolve) => setState({ ...opts, resolve })), [])
  const close = (v: boolean) => { state?.resolve(v); setState(null) }
  return (
    <ConfirmContext.Provider value={confirm}>
      {children}
      <ConfirmDialog
        title=""
        {...(state ? (({ resolve: _r, ...opts }) => opts)(state) : {})}
        open={!!state}
        onConfirm={() => close(true)}
        onCancel={() => close(false)}
      />
    </ConfirmContext.Provider>
  )
}

/**
 * const confirm = useConfirm()
 * if (await confirm({ title: '해제할까요?', message: '앱에서 사라집니다', danger: true })) ...
 * if (await confirm({ title: '완전 삭제', typeToConfirm: spot.code, danger: true, confirmLabel: '삭제' })) ...
 */
export function useConfirm(): ConfirmFn {
  const v = useContext(ConfirmContext)
  if (!v) throw new Error('ConfirmProvider 밖에서 useConfirm을 불렀습니다')
  return v
}
