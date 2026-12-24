import { describe, expect, it } from 'vitest'
import { rules } from '@/lib'
import { exampleSpot, exampleSpots } from '../order/testData'
import { ALL_STATUSES, courseTourZone, filterByStatus, spotRadii } from './mapLogic'

describe('mapLogic', () => {
  it('상태 필터', () => {
    const spots = [exampleSpot('a', 'A', 36.5, 126.6, 1, { status: 'draft' }), exampleSpot('b', 'B', 36.5, 126.6, 2)]
    expect(filterByStatus(spots, ALL_STATUSES)).toHaveLength(2)
    expect(filterByStatus(spots, { ...ALL_STATUSES, draft: false }).map((s) => s.id)).toEqual(['b'])
  })
  it('실효 반경: 비어 있으면 코스 도로 유형 프리셋, 이탈은 진입 × 비율', () => {
    const preset = rules.road_profiles.city.enter_radius_m
    expect(spotRadii({ enter_radius: null, exit_radius: null }, 'city')).toEqual({
      enter: preset, exit: Math.round(preset * rules.exit_radius_ratio), enterIsPreset: true, exitIsDefault: true,
    })
    expect(spotRadii({ enter_radius: 60, exit_radius: 200 }, 'highway')).toMatchObject({ enter: 60, exit: 200, enterIsPreset: false })
  })
  it('투어 구역은 공개 지점만 쓰고, 기준을 넘으면 tooLarge', () => {
    const spots = exampleSpots()
    const z = courseTourZone(spots)
    expect(z.zone).not.toBeNull()
    expect(z.tooLarge).toBe(false)
    expect(z.limit).toBe(rules.admin_warnings.tour_zone_max_radius_m)
    // 멀리 있는 draft 지점은 무시
    expect(courseTourZone([...spots, exampleSpot('far', 'F', 37.5, 127.0, 9, { status: 'draft' })]).tooLarge).toBe(false)
    expect(courseTourZone([...spots, exampleSpot('far', 'F', 37.5, 127.0, 9)]).tooLarge).toBe(true)
    expect(courseTourZone([]).zone).toBeNull()
  })
})
