import { NavLink } from 'react-router-dom'
import { paths } from '../../routes'

/** 코스 안 화면 탭: 코스 편집 / 지점 목록 / 지도 / 코스 순서. /groups/:groupId/* 에서는 레이아웃이 자동으로 그린다 */
export function GroupTabs({ groupId }: { groupId: string }) {
  const tabs = [
    { to: paths.group(groupId), label: '코스 편집', end: true },
    { to: paths.spots(groupId), label: '지점 목록', end: false },
    { to: paths.map(groupId), label: '지도', end: true },
    { to: paths.order(groupId), label: '코스 순서', end: true },
    { to: paths.changes(groupId), label: '변경 이력', end: true },
  ]
  return (
    <nav className="tabs">
      {tabs.map((t) => (
        <NavLink key={t.label} to={t.to} end={t.end} className={({ isActive }) => `tab${isActive ? ' active' : ''}`}>{t.label}</NavLink>
      ))}
    </nav>
  )
}
