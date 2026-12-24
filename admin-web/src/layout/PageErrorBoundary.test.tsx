// @vitest-environment jsdom
import { cleanup, render, screen } from '@testing-library/react'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { PageErrorBoundary } from './PageErrorBoundary'

function Throw({ message }: { message: string }): never {
  throw new Error(message)
}

describe('PageErrorBoundary', () => {
  afterEach(() => {
    cleanup()
    vi.restoreAllMocks()
  })

  it('청크 불러오기 실패면 새 버전 안내와 새로 고침 버튼을 보여 준다', () => {
    vi.spyOn(console, 'error').mockImplementation(() => {})
    render(
      <PageErrorBoundary>
        <Throw message="Failed to fetch dynamically imported module: /assets/spots-abc.js" />
      </PageErrorBoundary>,
    )
    expect(screen.getByText('새 버전이 있습니다')).toBeTruthy()
    expect(screen.getByRole('button', { name: '새로 고침' })).toBeTruthy()
  })

  it('다른 오류면 오류 문장을 보여 준다', () => {
    vi.spyOn(console, 'error').mockImplementation(() => {})
    render(
      <PageErrorBoundary>
        <Throw message="boom" />
      </PageErrorBoundary>,
    )
    expect(screen.getByText('화면을 그리지 못했습니다')).toBeTruthy()
    expect(screen.getByText('오류: boom')).toBeTruthy()
  })

  it('오류가 없으면 자식을 그대로 그린다', () => {
    render(
      <PageErrorBoundary>
        <p>정상 화면</p>
      </PageErrorBoundary>,
    )
    expect(screen.getByText('정상 화면')).toBeTruthy()
  })
})
