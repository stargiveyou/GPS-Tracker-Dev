// 좌표 해석 (docs/plan.md '좌표_해석'): "위도, 경도" / 전체·짧은 Plus Code / 구글 지도 링크
import { isValidLatLng, round6, type LatLng } from './geo'
import { decode, findPlusCode, isFull, isShort, recoverNearest } from './pluscode'

export type CoordSource = 'latlng' | 'pluscode' | 'link'

export type CoordResult =
  | { ok: true; lat: number; lng: number; source: CoordSource; plusCode?: string; finalUrl?: string }
  | { ok: false; error: string }

/** 서버 POST /api/admin/resolve-link 응답 모양 */
export interface ResolvedLink {
  final_url: string
  lat?: number
  lng?: number
  plus_code?: string
}

export interface ResolveOptions {
  /** 짧은 Plus Code 기준점 (보통 투어 구역 중심) */
  reference?: LatLng | null
  /** 구글 링크를 서버로 따라가는 함수. 기본은 화면에서 api.resolveLink를 넘긴다 */
  resolveLink?: (url: string) => Promise<ResolvedLink>
}

export const FALLBACK_MESSAGE = '지도에서 직접 찍어 주세요'

const NUM = String.raw`[-+]?\d+(?:\.\d+)?`
const LATLNG_RE = new RegExp(String.raw`^\s*\(?\s*(${NUM})\s*(?:,|\s)\s*(${NUM})\s*\)?\s*$`)

/** "36.515313, 126.593953" 같은 위도·경도 글. 형식이 아니면 null, 범위를 벗어나면 오류 결과 */
export function parseLatLngText(input: string): CoordResult | null {
  const m = input.match(LATLNG_RE)
  if (!m) return null
  const lat = Number(m[1])
  const lng = Number(m[2])
  if (Math.abs(lat) > 90 || Math.abs(lng) > 180) {
    return { ok: false, error: '위도는 -90~90, 경도는 -180~180이어야 합니다 ("위도, 경도" 순서)' }
  }
  if (!isValidLatLng(lat, lng)) return { ok: false, error: '좌표 숫자를 읽을 수 없습니다' }
  return { ok: true, lat: round6(lat), lng: round6(lng), source: 'latlng' }
}

/** Plus Code가 들어 있으면 풀어서 칸의 중심을 돌려준다. 코드가 없으면 null */
export function parsePlusCodeText(input: string, reference?: LatLng | null): CoordResult | null {
  const code = findPlusCode(input)
  if (!code) return null
  let full = code
  if (isShort(code)) {
    if (!reference) {
      return { ok: false, error: `짧은 Plus Code(${code})는 기준점이 필요합니다. 전체 코드(예: 8Q88GH8V+4HG)를 넣거나 ${FALLBACK_MESSAGE}` }
    }
    full = recoverNearest(code, reference.lat, reference.lng)
  }
  if (!isFull(full)) return { ok: false, error: `Plus Code(${code})를 풀 수 없습니다` }
  const area = decode(full)
  return { ok: true, lat: round6(area.lat), lng: round6(area.lng), source: 'pluscode', plusCode: full }
}

/** 구글 지도 주소에서 좌표를 뽑는다 (!3d위도!4d경도, @위도,경도, q=위도,경도). 없으면 null */
export function extractLatLngFromUrl(href: string): LatLng | null {
  let s = href
  try { s = decodeURIComponent(href) } catch { /* 그대로 */ }
  const m = s.match(/!3d(-?\d+(?:\.\d+)?)!4d(-?\d+(?:\.\d+)?)/)
    ?? s.match(/@(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)/)
    ?? s.match(/[?&](?:q|ll|query)=(-?\d+(?:\.\d+)?),\s*(-?\d+(?:\.\d+)?)/)
  if (!m) return null
  const lat = Number(m[1])
  const lng = Number(m[2])
  return isValidLatLng(lat, lng) ? { lat: round6(lat), lng: round6(lng) } : null
}

function isLink(input: string): boolean {
  return /^https?:\/\//i.test(input.trim())
}

/**
 * 좌표 입력 하나를 해석한다. 실패하면 { ok:false, error } (지도 클릭 안내 포함).
 * 링크는 주소 안에 좌표가 있으면 바로 쓰고, 없으면 resolveLink(서버)로 최종 주소를 받아 다시 본다.
 */
export async function resolveCoordinates(input: string, opts: ResolveOptions = {}): Promise<CoordResult> {
  const text = input.trim()
  if (!text) return { ok: false, error: '좌표를 입력해 주세요' }

  if (isLink(text)) {
    const direct = extractLatLngFromUrl(text)
    if (direct) return { ok: true, ...direct, source: 'link', finalUrl: text }
    if (!opts.resolveLink) return { ok: false, error: `링크를 해석할 수 없습니다. ${FALLBACK_MESSAGE}` }
    let resolved: ResolvedLink
    try {
      resolved = await opts.resolveLink(text)
    } catch (e) {
      const msg = e instanceof Error && e.message ? e.message : '링크를 따라가지 못했습니다'
      return { ok: false, error: msg.includes(FALLBACK_MESSAGE) ? msg : `${msg}. ${FALLBACK_MESSAGE}` }
    }
    if (typeof resolved.lat === 'number' && typeof resolved.lng === 'number' && isValidLatLng(resolved.lat, resolved.lng)) {
      return { ok: true, lat: round6(resolved.lat), lng: round6(resolved.lng), source: 'link', finalUrl: resolved.final_url }
    }
    const fromUrl = extractLatLngFromUrl(resolved.final_url)
    if (fromUrl) return { ok: true, ...fromUrl, source: 'link', finalUrl: resolved.final_url }
    const code = resolved.plus_code ?? findPlusCode(resolved.final_url)
    if (code) {
      const pc = parsePlusCodeText(code, opts.reference)
      if (pc?.ok) return { ...pc, source: 'link', finalUrl: resolved.final_url }
      if (pc) return pc
    }
    return { ok: false, error: `링크에서 좌표를 찾지 못했습니다. ${FALLBACK_MESSAGE}` }
  }

  const ll = parseLatLngText(text)
  if (ll) return ll
  const pc = parsePlusCodeText(text, opts.reference)
  if (pc) return pc
  return { ok: false, error: `"위도, 경도", Plus Code, 구글 지도 링크 중 하나를 넣어 주세요. 안 되면 ${FALLBACK_MESSAGE}` }
}
