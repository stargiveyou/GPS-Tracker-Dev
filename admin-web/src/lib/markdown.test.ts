// @vitest-environment jsdom
import { describe, expect, it } from 'vitest'
import { renderMarkdown } from './markdown'

describe('마크다운 미리보기', () => {
  it('제목·목록을 HTML로 바꾼다', () => {
    const html = renderMarkdown('# 제목\n\n- 하나\n- 둘')
    expect(html).toContain('<h1>제목</h1>')
    expect(html).toContain('<li>하나</li>')
  })
  it('스크립트와 이벤트 속성은 지운다', () => {
    const html = renderMarkdown('<script>alert(1)</script><img src="x" onerror="alert(1)">')
    expect(html).not.toContain('<script')
    expect(html).not.toContain('onerror')
  })
})
