// 화면 하나가 불러오기나 그리기에 실패해도 앱 전체가 흰 화면이 되지 않게 막는다.
// 다시 배포하면 이전 화면 파일(청크)이 지워지므로, 열려 있던 탭에서는 동적 import가 실패할 수 있다.
import { Component, type ReactNode } from 'react'

type Props = { children: ReactNode }
type State = { error: Error | null }

function isChunkLoadError(error: Error): boolean {
  return /dynamically imported module|Importing a module script failed|Failed to fetch|error loading dynamically/i.test(
    error.message,
  )
}

export class PageErrorBoundary extends Component<Props, State> {
  state: State = { error: null }

  static getDerivedStateFromError(error: Error): State {
    return { error }
  }

  render() {
    const { error } = this.state
    if (!error) return this.props.children
    const chunk = isChunkLoadError(error)
    return (
      <div className="card narrow" role="alert">
        <h1>{chunk ? '새 버전이 있습니다' : '화면을 그리지 못했습니다'}</h1>
        <p className="muted">
          {chunk
            ? '관리자 웹이 다시 배포되었습니다. 새로 고침하면 새 버전으로 열립니다.'
            : `오류: ${error.message}`}
        </p>
        <p>
          <button type="button" className="btn btn-primary" onClick={() => window.location.reload()}>
            새로 고침
          </button>
        </p>
      </div>
    )
  }
}
