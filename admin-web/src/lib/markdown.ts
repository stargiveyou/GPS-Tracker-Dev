// 마크다운 → 안전한 HTML (본문 미리보기용). 브라우저 전용 (DOMPurify는 DOM이 필요하다).
import DOMPurify from 'dompurify'
import { marked } from 'marked'

marked.setOptions({ gfm: true, breaks: true })

/** 마크다운을 HTML로 바꾸고 스크립트·이벤트 속성을 지운다. dangerouslySetInnerHTML에 넣어도 된다 */
export function renderMarkdown(md: string): string {
  const html = marked.parse(md ?? '', { async: false })
  return DOMPurify.sanitize(html, { USE_PROFILES: { html: true } })
}
