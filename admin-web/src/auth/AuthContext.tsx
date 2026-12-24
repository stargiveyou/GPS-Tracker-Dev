// 로그인 상태. 시작할 때 GET /api/admin/me 로 세션을 확인하고, 어떤 요청이든 401이면 로그인 화면으로 보낸다.
import { createContext, useCallback, useContext, useEffect, useMemo, useState, type ReactNode } from 'react'
import { Navigate, useLocation } from 'react-router-dom'
import { api } from '../api'
import { ApiError, errorMessage, setUnauthorizedHandler } from '../api/client'
import { Button } from '../components/ui/Button'
import { Loading } from '../components/ui/Loading'
import { paths } from '../routes'

type AuthStatus = 'loading' | 'in' | 'out' | 'error'

export interface AuthValue {
  status: AuthStatus
  /** 로그인한 관리자 이메일 */
  email: string | null
  /** 세션 확인 실패(서버 연결 안 됨 등) 문장 */
  error: string | null
  login: (email: string, password: string) => Promise<void>
  logout: () => Promise<void>
  recheck: () => Promise<void>
}

const AuthContext = createContext<AuthValue | null>(null)

export function AuthProvider({ children }: { children: ReactNode }) {
  const [status, setStatus] = useState<AuthStatus>('loading')
  const [email, setEmail] = useState<string | null>(null)
  const [error, setError] = useState<string | null>(null)

  const recheck = useCallback(async () => {
    setStatus('loading')
    setError(null)
    try {
      const me = await api.me()
      setEmail(me.email)
      setStatus('in')
    } catch (e) {
      setEmail(null)
      if (e instanceof ApiError && e.status === 401) {
        setStatus('out')
      } else {
        setError(errorMessage(e))
        setStatus('error')
      }
    }
  }, [])

  useEffect(() => {
    setUnauthorizedHandler(() => { setEmail(null); setStatus('out') })
    void recheck()
    return () => setUnauthorizedHandler(null)
  }, [recheck])

  const login = useCallback(async (em: string, password: string) => {
    const me = await api.login(em.trim().toLowerCase(), password)
    setEmail(me.email)
    setError(null)
    setStatus('in')
  }, [])

  const logout = useCallback(async () => {
    try { await api.logout() } catch { /* 이미 끝난 세션이어도 로그아웃으로 본다 */ }
    setEmail(null)
    setStatus('out')
  }, [])

  const value = useMemo(() => ({ status, email, error, login, logout, recheck }), [status, email, error, login, logout, recheck])
  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>
}

export function useAuth(): AuthValue {
  const v = useContext(AuthContext)
  if (!v) throw new Error('AuthProvider 밖에서 useAuth를 불렀습니다')
  return v
}

/** 로그인해야 보이는 화면을 감싼다. 로그인 안 했으면 /login 으로 (돌아올 주소를 state.from에) */
export function RequireAuth({ children }: { children: ReactNode }) {
  const { status, error, recheck } = useAuth()
  const location = useLocation()
  if (status === 'loading') return <Loading full text="로그인 확인 중" />
  if (status === 'error') {
    return (
      <div className="center-page">
        <div className="card narrow">
          <h2>서버에 연결하지 못했습니다</h2>
          <p className="muted">{error}</p>
          <Button onClick={() => void recheck()}>다시 시도</Button>
        </div>
      </div>
    )
  }
  if (status === 'out') return <Navigate to={paths.login()} replace state={{ from: location.pathname + location.search }} />
  return <>{children}</>
}
