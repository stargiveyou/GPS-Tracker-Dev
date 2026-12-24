// '이전 값으로 되돌리기' 전에 웹이 하는 검사 (순수 함수).
// - status가 active에서 다른 상태로 가면 '앱에서 사라집니다' 안내 (지점 해제·코스 해제 확인 창과 같은 문구)
// - 지점이 active로 돌아가면 지점 공개와 같은 저장 전 검사(checkSpot, 같은 코스 다른 지점 기준): 오류는 막고 경고는 확인 창에
// - 코스가 active로 돌아가는 것은 서버의 공개 조건 검사에 맡긴다 (실패하면 서버 메시지를 그대로 보여 준다)
// - 코스 도로 유형을 되돌리면 코스 편집과 같은 이탈 반경 검사 (오류면 막는다)
import type { Change, RoadProfile, Spot, Status } from '../../api/types'
import { checkSpot, type Issue, type SpotLike } from '../../lib/checks'
import { rules } from '../../lib/rules'
import { exitRadiusConflictMessage, exitRadiusConflicts } from '../groups/groupForm'
import type { RevertPlan } from './changeDiff'

type OkPlan = Extract<RevertPlan, { ok: true }>

/** 확인 창 문구. src/pages/spots/useSpotStatusActions.tsx, src/pages/groups/GroupEditPage.tsx와 같게 맞춘다 */
export const REVERT_TEXT = {
  spotLeaveActive: '앱에서 사라집니다. 코스 순서에서도 빠지고, 다시 공개하면 맨 끝 순서로 돌아옵니다.',
  spotToActive: '다음 동기화 때 앱 사용자에게 보입니다. 공개하면 코스 맨 끝 순서로 갑니다.',
  groupLeaveActive: '앱에서 사라집니다. 지점과 사진은 그대로 남고, 다시 공개할 수 있습니다.',
  groupToActive: '다음 동기화 때 앱 홈에 보입니다. 공개 조건은 서버가 검사하고, 맞지 않으면 그 이유를 보여 줍니다.',
} as const

export interface RevertContext {
  /** 대상의 지금 상태 (모르면 이 기록 뒤 값으로 본다) */
  currentStatus?: Status | null
  /** 같은 코스의 지점 전부 (지점 공개 검사, 도로 유형 검사에 쓴다) */
  spots?: readonly Spot[]
  /** 코스 road_profile */
  profile?: RoadProfile
}

export interface RevertReview {
  /** 되돌리기를 막는 오류 */
  errors: string[]
  /** 확인 창에 보여 줄 경고 */
  warnings: Issue[]
  /** 확인 창에 보여 줄 안내 문구 */
  notices: string[]
  /** 앱에서 사라지는 되돌리기면 확인 창을 위험 표시로 */
  danger: boolean
}

const isStatus = (v: unknown): v is Status => v === 'draft' || v === 'active' || v === 'inactive'

/** 되돌리기 patch에 status가 있으면 지금 상태 → 되돌릴 상태 */
export function statusTransition(c: Change, plan: OkPlan, currentStatus?: Status | null): { from: Status | null; to: Status } | null {
  const to = (plan.patch as Record<string, unknown>).status
  if (!isStatus(to)) return null
  const after = c.after?.status
  const from = currentStatus ?? (isStatus(after) ? after : null)
  return { from, to }
}

/** 지점 상태 되돌리기·코스 도로 유형 되돌리기에 코스 지점 목록이 필요한지 */
export function needsGroupData(plan: OkPlan): boolean {
  const patch = plan.patch as Record<string, unknown>
  return plan.entity === 'spot' ? 'status' in patch : 'road_profile' in patch
}

export function reviewRevert(c: Change, plan: OkPlan, ctx: RevertContext = {}): RevertReview {
  const review: RevertReview = { errors: [], warnings: [], notices: [], danger: false }
  const patch = plan.patch as Record<string, unknown>
  const t = statusTransition(c, plan, ctx.currentStatus)

  if (t && t.from === 'active' && t.to !== 'active') {
    review.notices.push(plan.entity === 'spot' ? REVERT_TEXT.spotLeaveActive : REVERT_TEXT.groupLeaveActive)
    review.danger = true
  }

  if (t && t.to === 'active' && t.from !== 'active') {
    if (plan.entity === 'spot') {
      const spots = ctx.spots ?? []
      const current = spots.find((s) => s.id === plan.id) ?? (c.after as unknown as Spot | null)
      const next = { ...(current ?? {}), ...patch, id: plan.id, status: 'active' } as SpotLike
      const others = spots.filter((s) => s.id !== plan.id)
      const { errors, warnings } = checkSpot(next, others, ctx.profile ?? rules.default_road_profile)
      if (errors.length) {
        review.errors.push(`${next.code}번을 공개할 수 없습니다: ${errors.map((e) => e.message).join(', ')}`)
      }
      review.warnings.push(...warnings)
      review.notices.push(REVERT_TEXT.spotToActive)
    } else {
      review.notices.push(REVERT_TEXT.groupToActive)
    }
  }

  if (plan.entity === 'group' && typeof patch.road_profile === 'string' && ctx.spots) {
    const profile = patch.road_profile as RoadProfile
    const conflicts = exitRadiusConflicts(ctx.spots, profile)
    if (conflicts.length) review.errors.push(exitRadiusConflictMessage(profile, conflicts))
  }
  return review
}
