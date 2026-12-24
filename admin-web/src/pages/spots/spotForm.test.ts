import { describe, expect, it } from 'vitest'
import { rules } from '../../lib/rules'
import {
  EMPTY_FORM, clusterSuggestions, diffPatch, enterRadiusLabel, fieldErrorMap, formToValues, formatErrors,
  plusCodeReference, reorderImages, serverErrorField, spotToForm, valuesToCreate,
} from './spotForm'
import { makeGroup } from './testFixtures'

describe('spotForm', () => {
  const group = makeGroup()
  const s7 = group.spots[1]

  it('빈 반경·묶음은 null, 좌표는 소수 6자리, 반경은 정수', () => {
    const v = formToValues({ ...EMPTY_FORM, code: ' 1 ', name: ' 정문 ', lat: '36.51531349', lng: '126.5939531', enter_radius: '', exit_radius: ' ', cluster_key: '  ' })
    expect(v).toMatchObject({ code: '1', name: '정문', lat: 36.515313, lng: 126.593953, enter_radius: null, exit_radius: null, cluster_key: null })
    expect(valuesToCreate(v)).toMatchObject({ enter_radius: null, exit_radius: null, cluster_key: null })
    expect(formToValues({ ...EMPTY_FORM, enter_radius: '99.6' }).enter_radius).toBe(100)
  })

  it('숫자가 아닌 값은 형식 오류', () => {
    const v = formToValues({ ...EMPTY_FORM, lat: 'abc', lng: '1', enter_radius: '많이', exit_radius: 'x' })
    expect(formatErrors(v).map((e) => e.field)).toEqual(['lat', 'enter_radius', 'exit_radius'])
  })

  it('바뀐 필드만 PATCH에 들어간다', () => {
    const form = spotToForm(s7)
    expect(diffPatch(s7, formToValues(form))).toEqual({})
    expect(diffPatch(s7, formToValues({ ...form, name: '새 이름' }))).toEqual({ name: '새 이름' })
    expect(diffPatch(s7, formToValues({ ...form, enter_radius: '' }))).toEqual({ enter_radius: null })
    expect(diffPatch(s7, formToValues({ ...form, lat: '36.5167', cluster_key: 'a' }))).toEqual({ lat: 36.5167, cluster_key: 'a' })
  })

  it('DB 좌표가 6자리보다 길어도 손대지 않으면 바뀐 것이 아니다', () => {
    const long = { ...s7, lat: 36.51668712345 }
    expect(diffPatch(long, formToValues(spotToForm(long)))).toEqual({})
  })

  it('서버 오류 field·constraint → 입력 칸', () => {
    expect(serverErrorField('code')).toBe('code')
    expect(serverErrorField('lng')).toBe('lat')
    expect(serverErrorField(undefined, 'spots_code_uniq')).toBe('code')
    expect(serverErrorField(undefined, 'spots_exit_gt_enter')).toBe('exit_radius')
    expect(serverErrorField('ids')).toBeNull()
    expect(fieldErrorMap([{ field: 'lng', message: 'a' }, { field: 'lat', message: 'b' }, { message: 'c' }])).toEqual({ lat: 'a / b' })
  })

  it('반경 표시: null이면 프리셋 실효값', () => {
    expect(enterRadiusLabel({ enter_radius: null }, 'national')).toBe(`프리셋 ${rules.road_profiles.national.enter_radius_m}m`)
    expect(enterRadiusLabel({ enter_radius: 80 }, 'national')).toBe('80m')
  })

  it('묶음 제안과 짧은 Plus Code 기준점', () => {
    expect(clusterSuggestions(group.spots)).toEqual(['north'])
    const ref = plusCodeReference(group.spots)!
    // 공개 지점(4, 7, 5)의 경계 상자 중앙
    expect(ref.lat).toBeCloseTo((36.516687 + 36.525562) / 2, 6)
    const onlyDraft = group.spots.filter((s) => s.status !== 'active')
    expect(plusCodeReference(onlyDraft)).toEqual({ lat: onlyDraft[0].lat, lng: onlyDraft[0].lng })
    expect(plusCodeReference([], { lat: 1, lng: 2 })).toEqual({ lat: 1, lng: 2 })
  })

  it('사진 순서 바꾸기: 1부터 다시 매기고 바뀐 것만', () => {
    const img = (id: string, sort_order: number) => ({ id, spot_id: 's', path: `${id}.jpg`, caption: '', sort_order, width: null, height: null, bytes: null, created_at: '' })
    const { list, changes } = reorderImages([img('a', 1), img('b', 2), img('c', 3)], 2, 0)
    expect(list.map((i) => i.id)).toEqual(['c', 'a', 'b'])
    expect(changes).toEqual([{ id: 'c', sort_order: 1 }, { id: 'a', sort_order: 2 }, { id: 'b', sort_order: 3 }])
    expect(reorderImages([img('a', 1), img('b', 2)], 0, 5).changes).toEqual([])
    expect(reorderImages([img('a', 1), img('b', 2), img('c', 3)], 2, 1).changes).toEqual([{ id: 'c', sort_order: 2 }, { id: 'b', sort_order: 3 }])
  })
})
