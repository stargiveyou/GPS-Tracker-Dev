// @vitest-environment jsdom
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react'
import { ToastProvider } from '../../components/ui'
import { ApiError } from '../../api'
import { SettingsPage } from './SettingsPage'

const mocks = vi.hoisted(() => ({ getSettings: vi.fn(), updateSettings: vi.fn(), version: vi.fn() }))
vi.mock('../../api', async (orig) => ({ ...(await orig<typeof import('../../api')>()), api: mocks }))

const renderPage = () => render(<ToastProvider><SettingsPage /></ToastProvider>)

beforeEach(() => {
  mocks.getSettings.mockResolvedValue({ min_app_version: '1.0.0' })
  mocks.version.mockResolvedValue({ version: 42, min_app_version: '1.0.0' })
})
afterEach(() => { cleanup(); vi.clearAllMocks() })

describe('SettingsPage', () => {
  it('지금 값과 공개 내용 버전을 보여 준다', async () => {
    renderPage()
    expect(((await screen.findByLabelText(/^min_app_version/)) as HTMLInputElement).value).toBe('1.0.0')
    expect((await screen.findByTestId('content-version')).textContent).toBe('42')
    expect((screen.getByRole('button', { name: '저장' }) as HTMLButtonElement).disabled).toBe(true)
  })

  it('min_app_version 저장', async () => {
    mocks.updateSettings.mockResolvedValue({ min_app_version: '1.2.0' })
    renderPage()
    fireEvent.change(await screen.findByLabelText(/^min_app_version/), { target: { value: ' 1.2.0 ' } })
    fireEvent.click(screen.getByRole('button', { name: '저장' }))
    await waitFor(() => expect(mocks.updateSettings).toHaveBeenCalledWith({ min_app_version: '1.2.0' }))
    await waitFor(() => expect(document.body.textContent).toContain('지금 저장된 값: 1.2.0'))
  })

  it('서버 오류는 그대로', async () => {
    mocks.updateSettings.mockRejectedValue(new ApiError(400, 'min_app_version: 1.2.3 형식이어야 합니다'))
    renderPage()
    fireEvent.change(await screen.findByLabelText(/^min_app_version/), { target: { value: '1.2' } })
    fireEvent.click(screen.getByRole('button', { name: '저장' }))
    expect((await screen.findByRole('alert')).textContent).toContain('min_app_version: 1.2.3 형식이어야 합니다')
  })
})
