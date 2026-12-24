// 상단 메뉴 + 본문. /groups/:groupId/* 에서는 코스 탭을 함께 그린다.
import { Suspense } from 'react'
import { NavLink, Outlet, useLocation, useMatch } from 'react-router-dom'
import { useAuth } from '../auth/AuthContext'
import { Button } from '../components/ui/Button'
import { GroupTabs } from '../components/ui/GroupTabs'
import { Loading } from '../components/ui/Loading'
import { paths } from '../routes'
import { PageErrorBoundary } from './PageErrorBoundary'

export function Layout() {
  const { email, logout } = useAuth()
  const groupMatch = useMatch('/groups/:groupId/*')
  const groupId = groupMatch?.params.groupId
  const location = useLocation()
  const navCls = ({ isActive }: { isActive: boolean }) => `nav-link${isActive ? ' active' : ''}`
  return (
    <div className="layout">
      <header className="topbar">
        <NavLink to={paths.groups()} className="brand">GPS 근접 안내 관리자</NavLink>
        <nav className="topnav">
          <NavLink to={paths.groups()} className={navCls}>코스</NavLink>
          <NavLink to={paths.changes()} className={navCls}>변경 이력</NavLink>
          <NavLink to={paths.settings()} className={navCls}>설정</NavLink>
        </nav>
        <div className="topbar-user">
          <span className="muted">{email}</span>
          <Button size="sm" variant="ghost" onClick={() => void logout()}>로그아웃</Button>
        </div>
      </header>
      {groupId && (
        <div className="subbar"><GroupTabs groupId={groupId} /></div>
      )}
      <main className="content">
        {/* 화면을 옮기면 오류 상태를 지우고, 불러오는 동안에도 메뉴는 그대로 둔다 */}
        <PageErrorBoundary key={location.pathname}>
          <Suspense fallback={<Loading />}>
            <Outlet />
          </Suspense>
        </PageErrorBoundary>
      </main>
    </div>
  )
}

export function NotFoundPage() {
  return (
    <div className="card narrow">
      <h1>없는 화면입니다</h1>
      <p><NavLink to={paths.groups()}>코스 목록으로</NavLink></p>
    </div>
  )
}
