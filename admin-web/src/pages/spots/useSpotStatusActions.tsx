// 지점 공개·해제·완전 삭제 (지점 목록 행과 지점 편집 화면이 같이 쓴다).
import { useState } from 'react'
import { api, errorMessage, type RoadProfile, type Spot } from '../../api'
import { IssueList, useConfirm, useToast } from '../../components/ui'
import { checkSpot } from '../../lib/checks'

export type SpotAction = 'publish' | 'unpublish' | 'delete'

export function useSpotStatusActions() {
  const confirm = useConfirm()
  const toast = useToast()
  const [busy, setBusy] = useState<{ id: string; action: SpotAction } | null>(null)

  async function run<T>(spot: Spot, action: SpotAction, fn: () => Promise<T>): Promise<T | null> {
    setBusy({ id: spot.id, action })
    try {
      return await fn()
    } catch (e) {
      toast.error(errorMessage(e))
      return null
    } finally {
      setBusy(null)
    }
  }

  /**
   * draft·inactive → active. 저장 전 검사(공개 상태 기준)에 오류가 있으면 막고, 경고는 확인 창에 보여 준다.
   * @param groupSpots 같은 코스의 지점 전부 (자기 자신이 들어 있어도 된다)
   */
  async function publish(spot: Spot, groupSpots: readonly Spot[], profile: RoadProfile): Promise<Spot | null> {
    const others = groupSpots.filter((s) => s.id !== spot.id)
    const { errors, warnings } = checkSpot({ ...spot, status: 'active' }, others, profile)
    if (errors.length) {
      toast.error(`${spot.code}번을 공개할 수 없습니다: ${errors.map((e) => e.message).join(', ')}`)
      return null
    }
    const again = spot.status === 'inactive'
    const ok = await confirm({
      title: `${spot.code} ${spot.name} 지점을 ${again ? '다시 ' : ''}공개할까요?`,
      message: (
        <>
          <p>다음 동기화 때 앱 사용자에게 보입니다. 공개하면 코스 맨 끝 순서로 갑니다.</p>
          <IssueList warnings={warnings} />
        </>
      ),
      confirmLabel: warnings.length ? '경고를 확인했고 공개' : (again ? '다시 공개' : '공개'),
    })
    if (!ok) return null
    const updated = await run(spot, 'publish', () => api.updateSpot(spot.id, { status: 'active' }))
    if (updated) toast.success(`${spot.code}번을 공개했습니다`)
    return updated
  }

  /** active → inactive. '앱에서 사라집니다' 확인 */
  async function unpublish(spot: Spot): Promise<Spot | null> {
    const ok = await confirm({
      title: `${spot.code} ${spot.name} 지점을 해제할까요?`,
      message: <p>앱에서 사라집니다. 코스 순서에서도 빠지고, 다시 공개하면 맨 끝 순서로 돌아옵니다.</p>,
      confirmLabel: '해제',
      danger: true,
    })
    if (!ok) return null
    const updated = await run(spot, 'unpublish', () => api.updateSpot(spot.id, { status: 'inactive' }))
    if (updated) toast.success(`${spot.code}번을 해제했습니다`)
    return updated
  }

  /** 해제된 지점만. 지점 번호를 다시 입력해야 지운다 */
  async function remove(spot: Spot): Promise<boolean> {
    if (spot.status !== 'inactive') {
      toast.error('해제된 지점만 완전히 삭제할 수 있습니다')
      return false
    }
    const ok = await confirm({
      title: `${spot.code} ${spot.name} 지점을 완전히 삭제할까요?`,
      message: <p>사진과 함께 지워지며 되돌릴 수 없습니다. 변경 이력에는 기록이 남습니다.</p>,
      typeToConfirm: spot.code,
      typeToConfirmLabel: <>확인을 위해 지점 번호 <b>{spot.code}</b> 을(를) 똑같이 입력하세요</>,
      confirmLabel: '완전 삭제',
      danger: true,
    })
    if (!ok) return false
    const done = await run(spot, 'delete', () => api.deleteSpot(spot.id, spot.code))
    if (done) toast.success(`${spot.code}번을 완전히 삭제했습니다`)
    return !!done
  }

  const isBusy = (id: string, action?: SpotAction) => !!busy && busy.id === id && (!action || busy.action === action)

  return { publish, unpublish, remove, busy, isBusy }
}
