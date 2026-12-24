// 올리기 전에 브라우저에서 사진을 줄인다 (ngrok 월 데이터 한도). 목표 크기는 rules.json admin_warnings.upload_target_kb.
// 서버가 긴 변 1600px JPEG로 다시 만들므로 그보다 크게 보낼 필요가 없다.
import { rules } from './rules'
import type { SizeWarning, Uploaded } from '../api/types'

/** 서버 IMAGE_MAX_EDGE 기본값(server/src/config.mjs)과 같다. 판정 상수가 아니라 화질 상한이다 */
export const DEFAULT_MAX_EDGE = 1600

export function uploadTargetBytes(): number {
  return rules.admin_warnings.upload_target_kb * 1024
}

export interface EncodeAttempt {
  edge: number
  quality: number
}

export interface ShrinkPlanOptions {
  targetBytes: number
  maxEdge: number
  /** 원본 긴 변(px). 이보다 크게 늘리지 않는다 */
  sourceEdge: number
  /** 시도할 JPEG 품질 (높은 것부터) */
  qualities?: number[]
  /** 품질을 다 내려도 크면 긴 변을 이 비율로 줄인다 */
  edgeStep?: number
  minEdge?: number
}

const DEFAULT_QUALITIES = [0.85, 0.75, 0.65, 0.55, 0.45]

/**
 * 크기 맞추기 탐색 (순수 함수, encode만 주입). 목표 이하가 되는 가장 좋은 (긴 변, 품질)을 찾는다.
 * 끝까지 못 맞추면 가장 작게 나온 결과를 돌려준다.
 */
export async function findEncoding<T extends { size: number }>(
  encode: (attempt: EncodeAttempt) => Promise<T>,
  opts: ShrinkPlanOptions,
): Promise<{ result: T; attempt: EncodeAttempt }> {
  const qualities = opts.qualities ?? DEFAULT_QUALITIES
  const step = opts.edgeStep ?? 0.8
  const minEdge = opts.minEdge ?? 480
  let edge = Math.min(opts.maxEdge, opts.sourceEdge)
  let best: { result: T; attempt: EncodeAttempt } | null = null
  for (;;) {
    for (const quality of qualities) {
      const attempt = { edge: Math.round(edge), quality }
      const result = await encode(attempt)
      if (!best || result.size < best.result.size) best = { result, attempt }
      if (result.size <= opts.targetBytes) return { result, attempt }
    }
    if (edge <= minEdge) break
    edge = Math.max(minEdge, edge * step)
  }
  return best!
}

export interface ShrinkResult {
  blob: Blob
  width: number
  height: number
  /** 원본을 그대로 보냈는지 */
  original: boolean
}

/**
 * 사진 파일을 JPEG로 줄인다. 이미 JPEG이고 목표 크기 이하이며 긴 변이 maxEdge 이하면 그대로 돌려준다.
 * 브라우저 전용 (createImageBitmap, canvas).
 */
export async function shrinkImage(
  file: Blob,
  { targetBytes = uploadTargetBytes(), maxEdge = DEFAULT_MAX_EDGE } = {},
): Promise<ShrinkResult> {
  const bitmap = await createImageBitmap(file, { imageOrientation: 'from-image' })
  try {
    const sourceEdge = Math.max(bitmap.width, bitmap.height)
    if (file.type === 'image/jpeg' && file.size <= targetBytes && sourceEdge <= maxEdge) {
      return { blob: file, width: bitmap.width, height: bitmap.height, original: true }
    }
    const canvas = document.createElement('canvas')
    const ctx = canvas.getContext('2d')
    if (!ctx) throw new Error('이 브라우저에서는 사진을 줄일 수 없습니다')
    const encode = async ({ edge, quality }: EncodeAttempt) => {
      const scale = Math.min(1, edge / sourceEdge)
      canvas.width = Math.max(1, Math.round(bitmap.width * scale))
      canvas.height = Math.max(1, Math.round(bitmap.height * scale))
      ctx.fillStyle = '#fff' // 투명 PNG는 흰 바탕
      ctx.fillRect(0, 0, canvas.width, canvas.height)
      ctx.drawImage(bitmap, 0, 0, canvas.width, canvas.height)
      const blob = await new Promise<Blob>((resolve, reject) =>
        canvas.toBlob((b) => (b ? resolve(b) : reject(new Error('사진을 JPEG로 바꾸지 못했습니다'))), 'image/jpeg', quality))
      return Object.assign(blob, { w: canvas.width, h: canvas.height })
    }
    const { result } = await findEncoding(encode, { targetBytes, maxEdge, sourceEdge })
    return { blob: result, width: result.w, height: result.h, original: false }
  } finally {
    bitmap.close()
  }
}

/** 바이트 표시 (예: 312KB, 1.4MB) */
export function formatBytes(n: number): string {
  if (n < 1024) return `${n}B`
  if (n < 1024 * 1024) return `${Math.round(n / 1024)}KB`
  return `${(n / 1024 / 1024).toFixed(1)}MB`
}

/**
 * 서버가 목표 크기 안으로 못 맞췄을 때(응답 size_warning) 보여 줄 설명.
 * 저장된 크기, 목표 크기, 앱이 받는 데이터가 늘어난다는 점을 담는다.
 */
export function sizeWarningMessage(w: SizeWarning): string {
  return `서버에 ${formatBytes(w.bytes)}로 저장했습니다. 목표 ${formatBytes(w.target_bytes)}보다 커서 앱이 받는 데이터가 늘어납니다 (ngrok 월 데이터 한도). 무늬가 덜 복잡한 사진이나 잘라낸 사진으로 바꾸는 것을 권합니다.`
}

/** 업로드 응답에서 size_warning을 떼어 낸다 (화면 상태에는 행만 둔다) */
export function splitSizeWarning<T extends object>(res: Uploaded<T>): { row: T; warning: SizeWarning | null } {
  const { size_warning, ...row } = res
  return { row: row as T, warning: size_warning ?? null }
}
