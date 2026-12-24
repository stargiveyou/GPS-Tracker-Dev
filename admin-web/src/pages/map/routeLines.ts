// route_legs를 지도에 그릴 선으로 바꾸는 순수 함수 (지도 화면과 코스 순서 화면이 같이 쓴다).
// 구간 규칙은 server/src/services/routes.mjs buildLegs와 같다: 같은 묶음(cluster_key)이 이어지면 한 구간으로 보고,
// 들어갈 때는 묶음의 첫 지점, 나올 때는 마지막 지점에서 잇는다.
import type { LegStatus, RouteLeg } from '@/api'
import type { LatLng } from '@/lib'

/** 구간 계산에 필요한 지점 필드 */
export interface LegSpot {
  id: string
  code: string
  lat: number
  lng: number
  cluster_key: string | null
}

export interface LegPair<S extends LegSpot = LegSpot> {
  key: string
  from: S
  to: S
}

export const legKey = (fromId: string, toId: string) => `${fromId}>${toId}`

/** 순서대로 놓인 공개 지점에서 서버가 계산할 구간 쌍 (묶음 안쪽 이동은 구간이 아님) */
export function legPairs<S extends LegSpot>(ordered: readonly S[]): LegPair<S>[] {
  const nodes: { first: S; last: S }[] = []
  for (const s of ordered) {
    const prev = nodes[nodes.length - 1]
    if (prev && s.cluster_key && prev.last.cluster_key === s.cluster_key) prev.last = s
    else nodes.push({ first: s, last: s })
  }
  const out: LegPair<S>[] = []
  for (let i = 0; i + 1 < nodes.length; i++) {
    const from = nodes[i].last
    const to = nodes[i + 1].first
    out.push({ key: legKey(from.id, to.id), from, to })
  }
  return out
}

export interface LegRow<S extends LegSpot = LegSpot> extends LegPair<S> {
  /** 서버가 아직 계산하지 않았으면 undefined */
  leg?: RouteLeg
}

/** 순서상 구간마다 저장된 route_leg를 붙인다. 예전 순서의 구간(아직 안 지워진 것)은 버린다 */
export function legRows<S extends LegSpot>(ordered: readonly S[], legs: readonly RouteLeg[]): LegRow<S>[] {
  const byKey = new Map(legs.map((l) => [legKey(l.from_spot, l.to_spot), l]))
  return legPairs(ordered).map((p) => ({ ...p, leg: byKey.get(p.key) }))
}

export interface LegLine {
  key: string
  status: LegStatus
  /** 그릴 점들 */
  points: LatLng[]
  /** true면 길찾기 경로가 아니라 두 지점을 이은 직선 (점선으로 그린다) */
  straight: boolean
  /** 직선 가운데 ('확인 필요' 표시 자리) */
  mid: LatLng
}

/**
 * 지도에 그릴 경로선. 정상(ok)이고 경로가 있으면 길찾기 경로(실선),
 * needs_check이거나 경로가 비어 있으면 두 지점을 잇는 직선(점선)으로 그린다 (contracts/api.md).
 * 아직 계산되지 않은 구간은 그리지 않는다.
 */
export function legLines(rows: readonly LegRow[]): LegLine[] {
  const out: LegLine[] = []
  for (const r of rows) {
    if (!r.leg) continue
    const a = { lat: r.from.lat, lng: r.from.lng }
    const b = { lat: r.to.lat, lng: r.to.lng }
    const mid = { lat: (a.lat + b.lat) / 2, lng: (a.lng + b.lng) / 2 }
    const usable = r.leg.status === 'ok' && r.leg.path.length >= 2
    out.push({
      key: r.key,
      status: r.leg.status,
      points: usable ? r.leg.path.map(([lng, lat]) => ({ lat, lng })) : [a, b],
      straight: !usable,
      mid,
    })
  }
  return out
}

/** 계산된 구간의 도로 거리·시간 합. 하나라도 빠졌거나 값이 없으면 complete=false */
export function legTotals(rows: readonly LegRow[]): { distance_m: number; duration_s: number; complete: boolean } {
  let distance_m = 0
  let duration_s = 0
  let complete = true
  for (const r of rows) {
    if (!r.leg || r.leg.distance_m == null || r.leg.duration_s == null) { complete = false; continue }
    distance_m += r.leg.distance_m
    duration_s += r.leg.duration_s
  }
  return { distance_m, duration_s, complete }
}
