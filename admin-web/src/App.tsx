// 라우터. 화면 경로는 routes.ts의 paths와 맞춘다. 화면 코드는 src/pages/<폴더>/index.tsx 에서 가져온다.
import { BrowserRouter, Navigate, Route, Routes } from 'react-router-dom'
import { AuthProvider, RequireAuth } from './auth/AuthContext'
import { LoginPage } from './auth/LoginPage'
import { ConfirmProvider } from './components/ui/ConfirmDialog'
import { ToastProvider } from './components/ui/Toast'
import { Layout, NotFoundPage } from './layout/Layout'
import { PageErrorBoundary } from './layout/PageErrorBoundary'
import { lazy, Suspense } from 'react'
import { Loading } from './components/ui'

// 화면별로 나눠 불러온다 (번들 크기). 각 폴더의 index.tsx export 이름을 그대로 쓴다.
const ChangesPage = lazy(() => import('./pages/changes').then((m) => ({ default: m.ChangesPage })))
const GroupListPage = lazy(() => import('./pages/groups').then((m) => ({ default: m.GroupListPage })))
const GroupEditPage = lazy(() => import('./pages/groups').then((m) => ({ default: m.GroupEditPage })))
const MapPage = lazy(() => import('./pages/map').then((m) => ({ default: m.MapPage })))
const OrderPage = lazy(() => import('./pages/order').then((m) => ({ default: m.OrderPage })))
const SettingsPage = lazy(() => import('./pages/settings').then((m) => ({ default: m.SettingsPage })))
const SpotListPage = lazy(() => import('./pages/spots').then((m) => ({ default: m.SpotListPage })))
const SpotEditPage = lazy(() => import('./pages/spots').then((m) => ({ default: m.SpotEditPage })))

export default function App() {
  return (
    <BrowserRouter>
      <ToastProvider>
        <ConfirmProvider>
          <AuthProvider>
            <PageErrorBoundary>
            <Suspense fallback={<Loading full />}>
            <Routes>
              <Route path="/login" element={<LoginPage />} />
              <Route element={<RequireAuth><Layout /></RequireAuth>}>
                <Route index element={<Navigate to="/groups" replace />} />
                <Route path="groups" element={<GroupListPage />} />
                <Route path="groups/:groupId" element={<GroupEditPage />} />
                <Route path="groups/:groupId/spots" element={<SpotListPage />} />
                <Route path="groups/:groupId/spots/new" element={<SpotEditPage />} />
                <Route path="groups/:groupId/map" element={<MapPage />} />
                <Route path="groups/:groupId/order" element={<OrderPage />} />
                <Route path="spots/:spotId" element={<SpotEditPage />} />
                <Route path="changes" element={<ChangesPage />} />
                <Route path="settings" element={<SettingsPage />} />
                <Route path="*" element={<NotFoundPage />} />
              </Route>
            </Routes>
            </Suspense>
            </PageErrorBoundary>
          </AuthProvider>
        </ConfirmProvider>
      </ToastProvider>
    </BrowserRouter>
  )
}
