# DB 스키마 (리더만 수정, M1 구현 기준)

실제 정의: `server/db/migrations/001_init.sql`. 이 문서와 다르면 마이그레이션 파일이 기준이다.

PostgreSQL. 맥미니 안에서만 열고 밖으로 노출하지 않는다.

## groups (코스)

| 필드 | 형식 | 설명 |
| --- | --- | --- |
| id | uuid | |
| title, summary, body | text | 앱에 보이는 제목·요약·본문 |
| cover_path | text | /media 아래 대표 사진 경로 |
| status | text | draft, active, inactive |
| sort_order | int | 앱 목록 순서 |
| road_profile | text | city, national(기본), highway |
| created_at, updated_at | timestamptz | |

## spots (지점)

| 필드 | 형식 | 설명 |
| --- | --- | --- |
| id | uuid | |
| group_id | uuid | 지점은 한 코스에만 속한다 |
| sort_order | int | 코스 안 길 안내 순서 |
| code, name | text | 번호(예: 6-2)와 이름 |
| summary, body | text | 토스트 문구와 설명 페이지 본문 |
| lat, lng | double | WGS84 |
| enter_radius | int null | null이면 코스 프리셋, 30~500 |
| exit_radius | int null | null이면 진입 반경 × 1.5 |
| cluster_key | text null | 같은 값끼리 한 번만 알림 |
| status | text | draft, active, inactive |
| created_at, updated_at | timestamptz | |

## 나머지

| 테이블 | 주요 필드 | 용도 |
| --- | --- | --- |
| spot_images | spot_id, path, caption, sort_order | 파일은 맥미니 디스크(/media), 경로만 저장 |
| spot_changes | spot_id, action, before, after, actor, at | 변경 이력, DB 트리거가 기록 |
| content_version | version, updated_at | 행 하나. 공개 내용이 바뀌면 트리거가 +1 |
| admins | email, password_hash(scrypt), created_at | 관리자 한 명, 공개 가입 없음 (`npm run create-admin`) |
| sessions | token_hash, admin_id, expires_at | 로그인 세션, 쿠키 토큰의 sha256만 저장 |
| app_settings | key, value | min_app_version |
| route_legs | from_spot, to_spot, path, distance_m, duration_s, status, computed_at | 구간별 자동차 경로 |

## 규칙

- 해제는 행을 지우지 않고 status를 inactive로 바꾼다.
- 완전 삭제는 inactive 지점(또는 코스)에서만, 이름을 다시 입력해야 한다. 코스를 지우면 지점과 사진도 지운다.
- 코스·지점·사진이 바뀌면 트리거가 spot_changes에 기록하고(관리자 이메일 포함), 공개 내용에 영향이 있으면 content_version을 트랜잭션당 한 번 올린다.
- 지점을 공개하면 코스 맨 끝 순서로 간다. 코스를 공개하려면 공개 지점 2곳 이상, 묶음이 연달아 있어야 한다.
- 코스 복제는 사진 파일을 복사하지 않고 함께 쓴다. 파일은 마지막으로 쓰는 행이 지워질 때 삭제된다.
