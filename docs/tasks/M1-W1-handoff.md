# W1 인계: 관리자 웹 공용 코드 (W2~W4가 읽는 문서)

W1 결과: `npm run build` 통과, vitest 50개 통과. 공용 파일(src/api, src/lib, src/components, src/hooks, src/auth, src/layout, App.tsx, routes.ts, styles.css, package.json)은 고치지 않는다. 필요하면 리더에게 요청한다.

## 화면 진입 파일 (자기 폴더만 고치고 index.tsx의 export 이름은 유지)

| 경로 | 컴포넌트 | 진입 파일 | 담당 |
| --- | --- | --- | --- |
| `/groups` | GroupListPage | src/pages/groups/index.tsx | W2 |
| `/groups/:groupId` | GroupEditPage | src/pages/groups/index.tsx | W2 |
| `/settings` | SettingsPage | src/pages/settings/index.tsx | W2 |
| `/changes` (`?group_id=`) | ChangesPage | src/pages/changes/index.tsx | W2 |
| `/groups/:groupId/spots` | SpotListPage | src/pages/spots/index.tsx | W3 |
| `/groups/:groupId/spots/new`, `/spots/:spotId` | SpotEditPage (둘 다) | src/pages/spots/index.tsx | W3 |
| `/groups/:groupId/map` | MapPage | src/pages/map/index.tsx | W4 |
| `/groups/:groupId/order` | OrderPage | src/pages/order/index.tsx | W4 |

- 라우트 매개변수는 `groupId` / `spotId`.
- `/groups/:groupId/*` 에서는 레이아웃이 GroupTabs를 자동으로 그린다. `/spots/:spotId` 는 W3가 `<GroupTabs groupId={spot.group_id} />` 를 직접 그린다.
- 화면별 css는 자기 폴더에 두고 import.

## API: `import { api, ApiError, errorMessage, mediaUrl, type ... } from '@/api'`

공통 헤더·쿠키·오류(ApiError(status, message, field?, constraint?))·401 리다이렉트는 클라이언트가 처리한다.

- 코스: `listGroups()`, `createGroup({title, summary?, body?, road_profile?})`, `setGroupOrder(ids)`, `getGroup(id): GroupDetail`(spots는 SpotWithImages, sort_order 순, route_legs 포함), `updateGroup(id, GroupPatch)`, `deleteGroup(id, confirmTitle)`, `duplicateGroup(id): {id}`, `setSpotOrder(groupId, ids)`, `recomputeRoutes(groupId)`, `uploadGroupCover(groupId, blob)`
- 지점: `createSpot(groupId, SpotCreate)`, `getSpot(id): SpotWithImages`, `updateSpot(id, SpotPatch)`(응답에 images 없음), `deleteSpot(id, confirmCode)`
- 사진: `uploadSpotImage(spotId, blob, caption='')`, `updateImage(id, {caption?, sort_order?})`, `deleteImage(id)`
- 기타: `resolveLink(url)`, `listChanges({group_id?, limit?}): Change[]`, `getSettings()`, `updateSettings({min_app_version})`, `version()`, `bundle()`
- 타입: `RouteLeg.path` 는 `[lng, lat][]`, `Change.id` 는 string, `Change.before/after` 는 행 전체 JSON. `mediaUrl(path)` → `/media/<path>`.

## 훅·경로

- `useApi(fn, deps)` → `{ data, error, loading, reload, setData }`
- `useAction(fn)` → `{ run, busy, error, setError }` (실패 시 run이 undefined 반환)
- `useAuth()` → `{ status, email, error, login, logout, recheck }`
- `paths`(src/routes.ts): `groups()`, `group(id)`, `spots(gid)`, `spotNew(gid)`, `spot(id)`, `map(gid)`, `order(gid)`, `changes(gid?)`, `settings()`

## UI: `import { ... } from '@/components/ui'`

`Button`(variant primary/secondary/danger/ghost, size, busy), `useConfirm()`(`await confirm({title, message?, confirmLabel?, danger?, typeToConfirm?})`), 제어형 `ConfirmDialog`, `StatusBadge`, `LegBadge`, `Alert`, `IssueList errors warnings`, `useToast()`, `Field`, `Modal`, `PageHeader`, `EmptyState`, `Loading`, `GroupTabs`.
CSS: `.card .table .num .row .stack .grid-2 .muted .small .spacer .badge-* .kakao-map .markdown`

## 카카오맵: `import { KakaoMap, useOverlays, toLatLng, ... } from '@/components/KakaoMap'`

- `<KakaoMap center? level? onReady={(map, maps) => ...} onClick={({lat,lng}) => ...} />` (center·level은 처음 한 번만, 키가 없으면 안내 표시)
- `useOverlays(map, (m) => Overlay[], deps)` — deps가 바뀌거나 떠나면 자동으로 지움
- `toLatLng`, `fromLatLng`, `pathToLatLngs(leg.path)`, `fitToPoints(map, points, padding?)`, `STATUS_COLORS`, `loadKakaoMaps()`, `hasKakaoKey()`

## lib: `import { ... } from '@/lib'`

- rules: `rules`, `ROAD_PROFILES`, `roadProfile(p)`, `roadProfileLabel(p)`, `presetEnterRadius(p)`, `effectiveEnterRadius(spot,p)`, `effectiveExitRadius(spot,p)`, `enterRadiusAtSpeed(spot,p,mps)`, `isEnterRadiusInRange(r)`, `isSummaryTooLong(s)`, `tourZone(points)` → `{center, radius, farthest}|null`, `isTourZoneTooLarge(zone)`
- geo: `haversine(a,b)`, `pathLength(points)`, `distanceToSegment(p,a,b)`, `round6`, `isValidLatLng`, `formatDistance(m)`
- coords: `resolveCoordinates(input, { reference?, resolveLink? })` → `{ok:true, lat, lng, source, plusCode?, finalUrl?}` | `{ok:false, error}` (짧은 Plus Code는 reference 필요, 보통 tourZone(...).center)
- plusCode: `plusCode.isValid/isShort/isFull/encode/decode/recoverNearest/findPlusCode`
- image: `shrinkImage(file, {targetBytes?, maxEdge?})` → `{blob, width, height, original}`, `formatBytes`
- checks: `checkSpot(spot, others, profile)` → `{errors, warnings}`, `checkOrder(ordered, activeSpots, profile)`, `brokenCluster`, `passByWarnings`
- markdown: `renderMarkdown(md)` (정리된 HTML)
- format: `formatDateTime`, `formatDate`, `formatDuration`, `STATUS_LABEL`

## 주의

- 실제 서버·카카오 키로는 아직 확인 못 함. 화면 테스트는 api 모킹으로 한다.
- 로컬 개발 세션 쿠키는 Secure라 `localhost`로 접속하거나 로컬 API를 `COOKIE_SECURE=false`로 띄운다.
