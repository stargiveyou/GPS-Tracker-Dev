# API 형식 (M1 구현 기준, 리더만 수정)

- 모든 요청에 `ngrok-skip-browser-warning: 1` 헤더를 붙인다.
- 응답은 JSON. 오류는 `{ "error": "사람이 읽는 한국어 메시지", "field"?: "...", "constraint"?: "..." }`
- 구현: `server/src/app.mjs`, 규칙: `server/db/migrations/001_init.sql`, 통합 테스트: `server/test/api.test.mjs`

## 공개 (로그인 없음, 앱이 쓰는 것)

| 메서드 | 경로 | 응답 |
| --- | --- | --- |
| GET | /api/health | `{ ok: true }` |
| GET | /api/version | `{ version, min_app_version }` |
| GET | /api/bundle | `{ version, min_app_version, groups: [...] }`, `ETag: "v<version>"` |
| GET | /media/<path> | 사진 파일 (nginx가 직접 서빙) |

- bundle에는 공개(active) 코스와 그 안의 active 지점, 사진, 경로만 들어간다.
- 앱 동기화: version을 받고, 저장된 버전과 다를 때만 bundle을 받는다. `If-None-Match`를 보내면 같은 버전일 때 304(본문 없음).

bundle의 코스 하나:

```
{ id, title, summary, body, cover_path, sort_order, road_profile,
  spots: [ { id, code, name, summary, body, lat, lng, enter_radius, exit_radius,
             cluster_key, sort_order, images: [ { path, caption, width, height } ] } ],
  route_legs: [ { from_spot, to_spot, path: [[lng, lat], ...], distance_m, duration_s, status } ] }
```

- enter_radius가 null이면 코스 road_profile 프리셋 반경, exit_radius가 null이면 실효 진입 반경 × 비율을 쓴다 (contracts/rules.md).
- route_legs.status가 `needs_check`면 경로선을 그리지 않고 직선 미리보기만 보여 준다.

## 관리자 (로그인 세션 쿠키)

쓰기 요청(GET 말고 전부, 로그인 포함)에는 `X-GPS-Admin: 1` 헤더가 있어야 한다. 쿠키 이름은 `gps_session`, 경로는 `/api/admin`.

| 메서드 | 경로 | 하는 일 |
| --- | --- | --- |
| POST | /api/admin/login | `{ email, password }` → 쿠키 설정. 실패 5번이면 15분 잠김 (429) |
| POST | /api/admin/logout | 세션 삭제 |
| GET | /api/admin/me | `{ email }` |
| GET | /api/admin/groups | 코스 목록 + `active_spots`, `total_spots` |
| POST | /api/admin/groups | `{ title, summary?, body?, road_profile? }` → 새 코스(draft) |
| PUT | /api/admin/groups/order | `{ ids }` 모든 코스 순서 (앱 홈 순서) |
| GET | /api/admin/groups/:id | 코스 + 모든 상태의 지점(사진 포함) + route_legs |
| PATCH | /api/admin/groups/:id | `title, summary, body, road_profile, status` 중 바꿀 것만 |
| DELETE | /api/admin/groups/:id | `{ confirm: 코스 제목 }`, inactive 코스만 |
| POST | /api/admin/groups/:id/duplicate | `{ id }` 새 코스(draft), 사진 파일은 함께 씀 |
| PUT | /api/admin/groups/:id/order | `{ ids }` 공개 지점 전부, 묶음은 붙어 있어야 함 |
| POST | /api/admin/groups/:id/routes/recompute | 경로 강제 재계산 → `{ computed, skipped, needs_check, removed }` |
| POST | /api/admin/groups/:id/cover | 대표 사진 (본문 = 이미지 파일, `Content-Type: image/*`) |
| POST | /api/admin/groups/:id/spots | `{ code, name, lat, lng, summary?, body?, enter_radius?, exit_radius?, cluster_key? }` → 새 지점(draft) |
| GET | /api/admin/spots/:id | 지점 + 사진 |
| PATCH | /api/admin/spots/:id | 지점 필드 중 바꿀 것만 (status 포함) |
| DELETE | /api/admin/spots/:id | `{ confirm: 지점 번호 }`, inactive 지점만 |
| POST | /api/admin/spots/:id/images?caption= | 사진 (본문 = 이미지 파일, 최대 15MB) |
| PATCH | /api/admin/images/:id | `{ caption?, sort_order? }` |
| DELETE | /api/admin/images/:id | 사진 삭제 (더 쓰는 곳이 없으면 파일도 삭제) |
| POST | /api/admin/resolve-link | `{ url }` → `{ final_url, lat?, lng?, plus_code? }` 구글 지도 호스트만 |
| GET | /api/admin/changes?group_id=&limit= | 변경 이력 (최신순, 최대 200) |
| GET, PUT | /api/admin/settings | `{ min_app_version }` |

## 서버가 하는 일 (관리자 웹이 따로 할 필요 없음)

- 지점을 공개하면 코스 맨 끝 순서로 간다.
- 코스 공개 조건(공개 지점 2곳 이상, 묶음 연속)을 검사한다.
- 공개 내용이 바뀌면 version을 트랜잭션당 한 번 올리고, 변경 이력에 관리자 이메일과 전후 값을 남긴다.
- 지점 공개·해제, 좌표·묶음 변경, 순서 저장, 코스 공개·복제 뒤 2초 안에 경로를 다시 계산한다. 카카오 길찾기가 실패하면 한 번 더 시도하고, 그래도 실패하거나 직선의 3배를 넘으면 `needs_check`로 남긴다.
- 이탈 반경 검사(2026-12-13 추가): 지점 저장(POST·PATCH spots)과 코스 도로 유형 변경(PATCH groups의 road_profile) 때, 실효 이탈 반경(exit_radius)이 실효 진입 반경(enter_radius ?? 코스 프리셋, contracts/rules.json)보다 크지 않은 지점이 생기면 400으로 막는다. 응답은 `{ error, field: "exit_radius" 또는 "road_profile", constraint: "exit_gt_enter", spots?: [{ id, code, exit_radius, enter_radius }] }` (spots[].enter_radius는 새 프리셋을 넣은 실효 진입 반경). 반경 허용 범위도 rules.json에서 읽는다.
- 업로드 사진은 긴 변 1600px 이하 JPEG로 다시 만들고 EXIF를 지운다(크기 맞추기로 긴 변이 더 줄 수 있음, 아래 항목). 관리자 웹은 올리기 전에 브라우저에서 300KB 안팎으로 줄여 ngrok 데이터를 아낀다.
- 사진 크기 맞추기(2026-12-14 추가, M6 D2): 다시 만든 JPEG가 rules.json `admin_warnings.upload_target_kb`를 넘으면 서버가 품질을 낮추고, 그래도 넘으면 긴 변을 줄여 목표 안으로 맞춘다. 끝까지 못 맞추면 가장 작은 결과를 저장하고 성공 응답에 `size_warning: { bytes, target_bytes }`를 더한다(지점 사진 POST images, 대표 사진 POST cover 모두). 목표 안이면 `size_warning`은 없다. 성공 응답의 기존 필드는 그대로 둔다.
