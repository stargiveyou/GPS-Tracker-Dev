import { describe, expect, it } from 'vitest'
import rulesJson from '@contracts/rules.json'
import { haversine } from './geo'
import {
  ROAD_PROFILES, effectiveEnterRadius, effectiveExitRadius, enterRadiusAtSpeed, isEnterRadiusInRange,
  isSummaryTooLong, isTourZoneTooLarge, presetEnterRadius, roadProfileLabel, rules, tourZone,
} from './rules'

const EXAMPLE = [
  [36.515313, 126.593953], [36.515538, 126.603516], [36.516687, 126.598641],
  [36.515262, 126.600047], [36.525462, 126.594953], [36.525562, 126.595203], [36.517937, 126.597047],
].map(([lat, lng]) => ({ lat, lng }))

describe('rules', () => {
  it('contracts/rules.json 값을 그대로 읽는다', () => {
    expect(rules.exit_radius_ratio).toBe(rulesJson.exit_radius_ratio)
    expect(ROAD_PROFILES).toEqual(['city', 'national', 'highway'])
    expect(presetEnterRadius('city')).toBe(rulesJson.road_profiles.city.enter_radius_m)
    expect(presetEnterRadius(null)).toBe(rulesJson.road_profiles[rulesJson.default_road_profile as 'national'].enter_radius_m)
    expect(roadProfileLabel('highway')).toBe(rulesJson.road_profiles.highway.label)
  })
  it('실효 반경: 지점 값이 없으면 프리셋, 이탈은 진입 × 비율', () => {
    const preset = rulesJson.road_profiles.national.enter_radius_m
    expect(effectiveEnterRadius({ enter_radius: null }, 'national')).toBe(preset)
    expect(effectiveEnterRadius({ enter_radius: 45 }, 'national')).toBe(45)
    expect(effectiveExitRadius({ enter_radius: null, exit_radius: null }, 'national')).toBe(Math.round(preset * rulesJson.exit_radius_ratio))
    expect(effectiveExitRadius({ enter_radius: 100, exit_radius: 400 }, 'national')).toBe(400)
  })
  it('속도 반영 진입 반경 = max(반경, 속도 × 계수)', () => {
    const p = rulesJson.road_profiles.highway
    expect(enterRadiusAtSpeed({}, 'highway', 0)).toBe(p.enter_radius_m)
    expect(enterRadiusAtSpeed({}, 'highway', 100)).toBe(100 * p.speed_factor_s)
  })
  it('반경 범위', () => {
    const { min, max } = rulesJson.enter_radius_range_m
    expect(isEnterRadiusInRange(min)).toBe(true)
    expect(isEnterRadiusInRange(max)).toBe(true)
    expect(isEnterRadiusInRange(min - 1)).toBe(false)
    expect(isEnterRadiusInRange(max + 1)).toBe(false)
  })
  it('투어 구역 = 범위 중앙 + 가장 먼 지점 거리 + margin', () => {
    const z = tourZone(EXAMPLE)!
    expect(z.center.lat).toBeCloseTo((36.515262 + 36.525562) / 2, 9)
    expect(z.center.lng).toBeCloseTo((126.593953 + 126.603516) / 2, 9)
    const far = Math.max(...EXAMPLE.map((p) => haversine(z.center, p)))
    expect(z.radius).toBeCloseTo(far + rulesJson.tour_zone_margin_m, 6)
    expect(isTourZoneTooLarge(z)).toBe(false)
    expect(tourZone([])).toBeNull()
    const huge = tourZone([{ lat: 36, lng: 126 }, { lat: 37, lng: 127 }])
    expect(isTourZoneTooLarge(huge)).toBe(true)
  })
  it('요약 길이 경고', () => {
    const n = rulesJson.admin_warnings.summary_max_chars
    expect(isSummaryTooLong('가'.repeat(n))).toBe(false)
    expect(isSummaryTooLong('가'.repeat(n + 1))).toBe(true)
  })
})
