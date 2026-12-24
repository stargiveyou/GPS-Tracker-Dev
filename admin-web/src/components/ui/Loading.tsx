export function Loading({ text = '불러오는 중', full }: { text?: string; full?: boolean }) {
  return (
    <div className={full ? 'center-page' : 'loading'} role="status">
      <span className="spinner" aria-hidden /> {text}
    </div>
  )
}
