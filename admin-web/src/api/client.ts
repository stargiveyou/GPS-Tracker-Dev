// fetch 감싸기: 공통 헤더, 쿠키, 오류 → ApiError, 401 → 로그인 화면.

/** 서버 오류 응답 { error, field?, constraint? } 또는 연결 실패(status 0) */
export class ApiError extends Error {
  readonly status: number
  readonly field?: string
  readonly constraint?: string

  constructor(status: number, message: string, field?: string, constraint?: string) {
    super(message)
    this.name = 'ApiError'
    this.status = status
    this.field = field
    this.constraint = constraint
  }
}

export function isApiError(e: unknown): e is ApiError {
  return e instanceof ApiError
}

/** 화면에 보여 줄 오류 문장 */
export function errorMessage(e: unknown): string {
  if (e instanceof ApiError) return e.message
  if (e instanceof Error && e.message) return e.message
  return '알 수 없는 오류가 났습니다'
}

type UnauthorizedHandler = () => void
let onUnauthorized: UnauthorizedHandler | null = null

/** 401을 받으면 부를 함수 (AuthProvider가 등록: 세션 비우고 /login 으로) */
export function setUnauthorizedHandler(fn: UnauthorizedHandler | null): void {
  onUnauthorized = fn
}

export type Query = Record<string, string | number | boolean | null | undefined>

export interface RequestOptions {
  /** JSON 본문 */
  json?: unknown
  /** 파일 본문 (사진 업로드). Content-Type은 파일 형식(image/*) */
  file?: Blob
  query?: Query
  /** 401이어도 로그인 화면으로 보내지 않는다 (로그인, 세션 확인) */
  noAuthRedirect?: boolean
  signal?: AbortSignal
}

export function buildUrl(path: string, query?: Query): string {
  if (!query) return path
  const qs = new URLSearchParams()
  for (const [k, v] of Object.entries(query)) {
    if (v !== undefined && v !== null && v !== '') qs.set(k, String(v))
  }
  const s = qs.toString()
  return s ? `${path}?${s}` : path
}

/** 모든 API 요청은 이 함수를 지난다. 경로는 같은 도메인 /api/... */
export async function request<T>(method: string, path: string, opts: RequestOptions = {}): Promise<T> {
  const headers: Record<string, string> = { 'ngrok-skip-browser-warning': '1', Accept: 'application/json' }
  if (method !== 'GET' && method !== 'HEAD') headers['X-GPS-Admin'] = '1'
  let body: BodyInit | undefined
  if (opts.file) {
    headers['Content-Type'] = opts.file.type || 'image/jpeg'
    body = opts.file
  } else if (opts.json !== undefined) {
    headers['Content-Type'] = 'application/json'
    body = JSON.stringify(opts.json)
  }

  let res: Response
  try {
    res = await fetch(buildUrl(path, opts.query), { method, headers, body, credentials: 'include', signal: opts.signal })
  } catch (e) {
    if (e instanceof DOMException && e.name === 'AbortError') throw e
    throw new ApiError(0, '서버에 연결하지 못했습니다. 인터넷 연결이나 서버 상태를 확인해 주세요')
  }

  const text = await res.text()
  let data: unknown
  if (text) {
    try { data = JSON.parse(text) } catch { data = undefined }
  }

  if (!res.ok) {
    if (res.status === 401 && !opts.noAuthRedirect) onUnauthorized?.()
    const err = (data && typeof data === 'object' ? data : {}) as { error?: string; field?: string; constraint?: string }
    const message = err.error ?? (res.status === 401 ? '로그인이 필요합니다' : `서버 응답 오류 (${res.status})`)
    throw new ApiError(res.status, message, err.field, err.constraint)
  }
  if (text && data === undefined) {
    // ngrok 경고 페이지나 nginx HTML이 온 경우
    throw new ApiError(res.status, '서버가 JSON이 아닌 응답을 보냈습니다')
  }
  return data as T
}

/** 사진 경로(cover_path, images[].path) → 브라우저 주소 */
export function mediaUrl(path: string | null | undefined): string | undefined {
  return path ? `/media/${path}` : undefined
}
