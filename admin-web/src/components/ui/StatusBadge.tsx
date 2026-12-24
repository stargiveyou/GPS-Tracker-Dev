import type { Status } from '../../api/types'
import { STATUS_LABEL } from '../../lib/format'

/** draft=작성 중(회색), active=공개(초록), inactive=해제(빨강 옅게) */
export function StatusBadge({ status }: { status: Status }) {
  return <span className={`badge badge-${status}`}>{STATUS_LABEL[status] ?? status}</span>
}

/** route_legs.status: needs_check면 '확인 필요' */
export function LegBadge({ status }: { status: 'ok' | 'needs_check' }) {
  return status === 'ok'
    ? <span className="badge badge-active">경로 정상</span>
    : <span className="badge badge-warning">확인 필요</span>
}
