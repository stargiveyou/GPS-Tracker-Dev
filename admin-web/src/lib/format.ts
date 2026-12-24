// 화면 표시용 형식

const pad = (n: number) => String(n).padStart(2, '0')

/** ISO 시각 → 'YYYY-MM-DD HH:mm' (브라우저 시간대) */
export function formatDateTime(iso: string | null | undefined): string {
  if (!iso) return '-'
  const d = new Date(iso)
  if (Number.isNaN(d.getTime())) return '-'
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}`
}

/** ISO 시각 → 'YYYY-MM-DD' */
export function formatDate(iso: string | null | undefined): string {
  return formatDateTime(iso).slice(0, 10)
}

/** 초 → '12분', '1시간 5분' */
export function formatDuration(s: number | null | undefined): string {
  if (s == null || !Number.isFinite(s)) return '-'
  const m = Math.round(s / 60)
  if (m < 60) return `${m}분`
  return `${Math.floor(m / 60)}시간 ${m % 60}분`
}

export const STATUS_LABEL = { draft: '작성 중', active: '공개', inactive: '해제' } as const
