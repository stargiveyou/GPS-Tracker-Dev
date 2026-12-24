// 거리 계산 (server/src/geo.mjs와 같은 지구 반경). 판정 상수가 아니라 수학 상수만 쓴다.
export interface LatLng {
  lat: number
  lng: number
}

const R = 6371008.8
const rad = (d: number) => (d * Math.PI) / 180

/** 두 좌표 사이 거리(m), 하버사인 */
export function haversine(a: LatLng, b: LatLng): number {
  const dLat = rad(b.lat - a.lat)
  const dLng = rad(b.lng - a.lng)
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(rad(a.lat)) * Math.cos(rad(b.lat)) * Math.sin(dLng / 2) ** 2
  return 2 * R * Math.asin(Math.min(1, Math.sqrt(h)))
}

/** 순서대로 이은 직선 거리 합(m) */
export function pathLength(points: readonly LatLng[]): number {
  let sum = 0
  for (let i = 1; i < points.length; i++) sum += haversine(points[i - 1], points[i])
  return sum
}

/**
 * 점 p에서 선분 a-b까지 가장 짧은 거리(m). 국지 평면 근사(수 km 안에서는 오차가 작다).
 * 코스 순서 화면의 '가는 길에 ○번 먼저' 검사에 쓴다.
 */
export function distanceToSegment(p: LatLng, a: LatLng, b: LatLng): number {
  const lat0 = rad((a.lat + b.lat) / 2)
  const xy = (q: LatLng) => [rad(q.lng) * R * Math.cos(lat0), rad(q.lat) * R] as const
  const [px, py] = xy(p)
  const [ax, ay] = xy(a)
  const [bx, by] = xy(b)
  const dx = bx - ax
  const dy = by - ay
  const len2 = dx * dx + dy * dy
  let t = len2 === 0 ? 0 : ((px - ax) * dx + (py - ay) * dy) / len2
  t = Math.max(0, Math.min(1, t))
  return Math.hypot(px - (ax + t * dx), py - (ay + t * dy))
}

/** 소수점 6자리로 자른다 (DB에 저장하는 정밀도) */
export function round6(v: number): number {
  return Math.round(v * 1e6) / 1e6
}

export function isValidLatLng(lat: number, lng: number): boolean {
  return Number.isFinite(lat) && Number.isFinite(lng) && Math.abs(lat) <= 90 && Math.abs(lng) <= 180
}

/** 거리 표시: 1000m 미만은 m, 이상은 km(소수 1자리) */
export function formatDistance(m: number | null | undefined): string {
  if (m == null || !Number.isFinite(m)) return '-'
  return m < 1000 ? `${Math.round(m)}m` : `${(m / 1000).toFixed(1)}km`
}
