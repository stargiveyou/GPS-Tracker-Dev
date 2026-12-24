// 화면 주소 만들기. 링크와 navigate()는 이것만 쓴다 (주소 문자열을 화면마다 따로 쓰지 않는다)
const e = encodeURIComponent

export const paths = {
  login: () => '/login',
  groups: () => '/groups',
  group: (groupId: string) => `/groups/${e(groupId)}`,
  spots: (groupId: string) => `/groups/${e(groupId)}/spots`,
  spotNew: (groupId: string) => `/groups/${e(groupId)}/spots/new`,
  spot: (spotId: string) => `/spots/${e(spotId)}`,
  map: (groupId: string) => `/groups/${e(groupId)}/map`,
  order: (groupId: string) => `/groups/${e(groupId)}/order`,
  changes: (groupId?: string) => (groupId ? `/changes?group_id=${e(groupId)}` : '/changes'),
  settings: () => '/settings',
}
