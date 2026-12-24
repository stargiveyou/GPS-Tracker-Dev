// @vitest-environment jsdom
import { describe, expect, it, vi } from 'vitest'
import { infoWindowContent } from './infoWindow'

describe('infoWindowContent', () => {
  const spot = { code: '6-2', name: '<img src=x onerror=alert(1)>', status: 'active' as const, cluster_key: 'A', summary: '요약' }
  const r = { enter: 120, exit: 180, enterIsPreset: true, exitIsDefault: true }

  it('번호·이름·상태·반경·묶음을 글자로만 보여 준다', () => {
    const el = infoWindowContent(spot, r, { onEdit: vi.fn(), onClose: vi.fn() })
    expect(el.querySelector('img')).toBeNull()
    expect(el.textContent).toContain('6-2 <img src=x onerror=alert(1)>')
    expect(el.textContent).toContain('상태: 공개')
    expect(el.textContent).toContain('진입 120m (프리셋) · 이탈 180m')
    expect(el.textContent).toContain('묶음: A')
  })

  it('"지점 편집"은 onEdit, 닫기는 onClose', () => {
    const onEdit = vi.fn()
    const onClose = vi.fn()
    const el = infoWindowContent(spot, r, { onEdit, onClose })
    const buttons = [...el.querySelectorAll('button')]
    buttons.find((b) => b.textContent === '지점 편집')!.click()
    buttons.find((b) => b.getAttribute('aria-label') === '닫기')!.click()
    expect(onEdit).toHaveBeenCalledOnce()
    expect(onClose).toHaveBeenCalledOnce()
  })
})
