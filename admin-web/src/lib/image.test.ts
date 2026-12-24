import { describe, expect, it } from 'vitest'
import rulesJson from '@contracts/rules.json'
import { findEncoding, formatBytes, sizeWarningMessage, splitSizeWarning, uploadTargetBytes } from './image'

// 가짜 인코더: 크기 ∝ 면적 × 품질
const fakeEncoder = (bytesAtFull: number, fullEdge: number) => {
  const calls: { edge: number; quality: number }[] = []
  const encode = async ({ edge, quality }: { edge: number; quality: number }) => {
    calls.push({ edge, quality })
    return { size: Math.round(bytesAtFull * (edge / fullEdge) ** 2 * quality) }
  }
  return { encode, calls }
}

describe('사진 줄이기 탐색', () => {
  it('목표는 rules.json upload_target_kb', () => {
    expect(uploadTargetBytes()).toBe(rulesJson.admin_warnings.upload_target_kb * 1024)
  })
  it('품질만 낮춰 맞출 수 있으면 긴 변은 그대로', async () => {
    const target = uploadTargetBytes()
    const { encode } = fakeEncoder(target * 1.2, 1600)
    const { result, attempt } = await findEncoding(encode, { targetBytes: target, maxEdge: 1600, sourceEdge: 4000 })
    expect(result.size).toBeLessThanOrEqual(target)
    expect(attempt.edge).toBe(1600)
  })
  it('품질로 부족하면 긴 변을 줄인다', async () => {
    const target = uploadTargetBytes()
    const { encode } = fakeEncoder(target * 6, 1600)
    const { result, attempt } = await findEncoding(encode, { targetBytes: target, maxEdge: 1600, sourceEdge: 1600 })
    expect(result.size).toBeLessThanOrEqual(target)
    expect(attempt.edge).toBeLessThan(1600)
  })
  it('작은 원본은 키우지 않는다', async () => {
    const { encode, calls } = fakeEncoder(10, 800)
    await findEncoding(encode, { targetBytes: uploadTargetBytes(), maxEdge: 1600, sourceEdge: 800 })
    expect(calls[0].edge).toBe(800)
  })
  it('끝까지 못 맞추면 가장 작은 결과', async () => {
    const { encode } = fakeEncoder(1e12, 1600)
    const { result } = await findEncoding(encode, { targetBytes: 1, maxEdge: 1600, sourceEdge: 1600 })
    expect(result.size).toBeGreaterThan(1)
  })
  it('formatBytes', () => {
    expect(formatBytes(512)).toBe('512B')
    expect(formatBytes(300 * 1024)).toBe('300KB')
    expect(formatBytes(1.5 * 1024 * 1024)).toBe('1.5MB')
  })
})

describe('서버 size_warning (api.md 사진 크기 맞추기)', () => {
  it('저장 크기, 목표 크기, 앱 데이터가 늘어난다는 설명을 담는다', () => {
    const m = sizeWarningMessage({ bytes: 420 * 1024, target_bytes: uploadTargetBytes() })
    expect(m).toContain('420KB')
    expect(m).toContain(`목표 ${rulesJson.admin_warnings.upload_target_kb}KB`)
    expect(m).toContain('앱이 받는 데이터가 늘어납니다')
  })

  it('업로드 응답에서 size_warning을 떼어 낸다', () => {
    const w = { bytes: 400_000, target_bytes: 307_200 }
    expect(splitSizeWarning({ id: 'i1', bytes: 400_000, size_warning: w })).toEqual({ row: { id: 'i1', bytes: 400_000 }, warning: w })
    expect(splitSizeWarning({ id: 'i1', bytes: 1 })).toEqual({ row: { id: 'i1', bytes: 1 }, warning: null })
  })
})
