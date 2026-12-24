// contracts/api.md 의 모든 엔드포인트. 화면에서는 import { api } from '@/api'
import { request } from './client'
import type {
  Bundle, Change, Group, GroupCreate, GroupDetail, GroupListItem, GroupPatch, ImagePatch, Me, Ok,
  RecomputeResult, ResolveLinkResult, Settings, SpotCreate, SpotImage, SpotPatch, SpotWithImages, Spot, Uploaded,
  VersionInfo,
} from './types'

export * from './types'
export { ApiError, isApiError, errorMessage, mediaUrl, request, setUnauthorizedHandler } from './client'

const enc = encodeURIComponent

export const api = {
  // ---- 공개 (앱) ----
  health: () => request<{ ok: true }>('GET', '/api/health'),
  version: () => request<VersionInfo>('GET', '/api/version'),
  bundle: () => request<Bundle>('GET', '/api/bundle'),

  // ---- 로그인 ----
  /** 실패하면 ApiError(401). 5번 실패하면 429 (15분 잠김) */
  login: (email: string, password: string) =>
    request<Me>('POST', '/api/admin/login', { json: { email, password }, noAuthRedirect: true }),
  logout: () => request<Ok>('POST', '/api/admin/logout', { json: {}, noAuthRedirect: true }),
  /** 세션 확인. 로그인 안 했으면 ApiError(401) (로그인 화면으로 보내지 않음) */
  me: () => request<Me>('GET', '/api/admin/me', { noAuthRedirect: true }),

  // ---- 코스 ----
  listGroups: () => request<GroupListItem[]>('GET', '/api/admin/groups'),
  /** 새 코스는 항상 draft */
  createGroup: (data: GroupCreate) => request<Group>('POST', '/api/admin/groups', { json: data }),
  /** 앱 홈 순서. 모든 코스 id를 빠짐없이 */
  setGroupOrder: (ids: string[]) => request<Ok>('PUT', '/api/admin/groups/order', { json: { ids } }),
  /** 코스 + 모든 상태의 지점(사진 포함, sort_order 순) + route_legs */
  getGroup: (id: string) => request<GroupDetail>('GET', `/api/admin/groups/${enc(id)}`),
  updateGroup: (id: string, patch: GroupPatch) => request<Group>('PATCH', `/api/admin/groups/${enc(id)}`, { json: patch }),
  /** inactive 코스만. confirm = 코스 제목 */
  deleteGroup: (id: string, confirm: string) => request<Ok>('DELETE', `/api/admin/groups/${enc(id)}`, { json: { confirm } }),
  /** 새 코스(draft) id */
  duplicateGroup: (id: string) => request<{ id: string }>('POST', `/api/admin/groups/${enc(id)}/duplicate`, { json: {} }),
  /** 공개 지점 전부의 id를 새 순서로. 묶음은 붙어 있어야 함 */
  setSpotOrder: (groupId: string, ids: string[]) =>
    request<Ok>('PUT', `/api/admin/groups/${enc(groupId)}/order`, { json: { ids } }),
  recomputeRoutes: (groupId: string) =>
    request<RecomputeResult>('POST', `/api/admin/groups/${enc(groupId)}/routes/recompute`, { json: {} }),
  /** 대표 사진. 올리기 전에 lib/image.shrinkImage로 줄인다 */
  uploadGroupCover: (groupId: string, file: Blob) =>
    request<Uploaded<Group>>('POST', `/api/admin/groups/${enc(groupId)}/cover`, { file }),

  // ---- 지점 ----
  /** 새 지점은 항상 draft, 코스 맨 끝 순서 */
  createSpot: (groupId: string, data: SpotCreate) =>
    request<Spot>('POST', `/api/admin/groups/${enc(groupId)}/spots`, { json: data }),
  getSpot: (id: string) => request<SpotWithImages>('GET', `/api/admin/spots/${enc(id)}`),
  /** 바꿀 필드만. 응답에는 images가 없다 */
  updateSpot: (id: string, patch: SpotPatch) => request<Spot>('PATCH', `/api/admin/spots/${enc(id)}`, { json: patch }),
  /** inactive 지점만. confirm = 지점 번호(code) */
  deleteSpot: (id: string, confirm: string) => request<Ok>('DELETE', `/api/admin/spots/${enc(id)}`, { json: { confirm } }),

  // ---- 사진 ----
  /** 본문 = 이미지 파일(최대 15MB). 올리기 전에 lib/image.shrinkImage로 줄인다 */
  uploadSpotImage: (spotId: string, file: Blob, caption = '') =>
    request<Uploaded<SpotImage>>('POST', `/api/admin/spots/${enc(spotId)}/images`, { file, query: { caption } }),
  updateImage: (id: string, patch: ImagePatch) => request<SpotImage>('PATCH', `/api/admin/images/${enc(id)}`, { json: patch }),
  deleteImage: (id: string) => request<Ok>('DELETE', `/api/admin/images/${enc(id)}`, { json: {} }),

  // ---- 기타 ----
  /** 구글 지도 링크만. 좌표 해석은 lib/coords.resolveCoordinates(input, { resolveLink: api.resolveLink }) */
  resolveLink: (url: string) => request<ResolveLinkResult>('POST', '/api/admin/resolve-link', { json: { url } }),
  /** 최신순, limit 최대 200 (기본 50) */
  listChanges: (params: { group_id?: string; limit?: number } = {}) =>
    request<Change[]>('GET', '/api/admin/changes', { query: params }),
  getSettings: () => request<Settings>('GET', '/api/admin/settings'),
  updateSettings: (data: Settings) => request<Settings>('PUT', '/api/admin/settings', { json: data }),
}

export type Api = typeof api
