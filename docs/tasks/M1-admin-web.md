# M1 남은 작업: 관리자 웹 (리더가 쪼갬, 2026-12-13)

서버(server/)는 구현돼 있다. 단위 테스트 7개 통과, API 통합 테스트 18개는 PostgreSQL이 있는 맥미니에서 돌린다(없으면 skip).
W1 인계 문서: docs/tasks/M1-W1-handoff.md
관리자 웹(admin-web/)은 비어 있다. 기준 문서: docs/plan.md '관리자 웹사이트' 절, contracts/api.md, contracts/rules.md, contracts/rules.json.

## 공통 규칙

- React + Vite + TypeScript. 카카오맵 Web SDK는 `VITE_KAKAO_JS_KEY`(admin-web/.env.local, 커밋 금지)로 불러온다. `.env.example`만 커밋한다.
- 모든 API 요청: 같은 도메인 `/api`, `credentials: 'include'`, `ngrok-skip-browser-warning: 1`, GET이 아니면 `X-GPS-Admin: 1`.
- 판정·검증 숫자는 contracts/rules.json에서 import 한다. 코드에 숫자를 박지 않는다.
- 개발 서버는 `/api`, `/media`를 `VITE_API_ORIGIN`(기본 http://127.0.0.1:8787)으로 프록시한다.
- 화면별 코드는 `src/pages/<화면>/` 폴더 안에 둔다. W2~W4는 자기 폴더만 고친다. 공용 파일(src/api, src/lib, src/components, 라우터, package.json)을 고쳐야 하면 리더에게 요청한다.

## 작업

| # | 작업 | 담당 | 선행 | 상태 |
| --- | --- | --- | --- | --- |
| W1 | 바탕: Vite 프로젝트, API 클라이언트(타입 포함), 로그인·로그아웃, 레이아웃·라우터(모든 화면 자리 만들기), 카카오맵 로더 컴포넌트, 공용 lib(거리 계산, rules.json, 좌표 해석·Plus Code), 필요한 의존성 일괄 설치. 서버 테스트가 PostgreSQL 없으면 실패 대신 skip 하도록 수정 | web-dev | 없음 | 완료 |
| W2 | 그룹 목록(추가·복제·해제·삭제·앱 홈 순서), 그룹 편집(제목·요약·본문·도로 유형·대표 사진·공개 상태, 지점 목록으로 이동), 설정(min_app_version), 변경 이력(필터, 전후 값 보기, 이전 값으로 되돌리기 = PATCH) | web-dev | W1 | 완료 (W5 통과) |
| W3 | 지점 목록(상태 필터, 행에서 공개·해제), 지점 편집(좌표 4가지 입력, 지도 클릭·마커 드래그, 반경 슬라이더와 원, 묶음, 마크다운 미리보기, 사진 업로드·순서·캡션·삭제, 브라우저에서 300KB로 줄이기, 저장 전 오류·경고 검사, 앱 미리보기, 완전 삭제 확인) | web-dev | W1 | 완료 (W5 통과) |
| W4 | 지도 화면(상태별 색, 진입·이탈 반경 원, 투어 구역 원, 누르면 편집), 코스 순서(끌어서 놓기, 번호 마커, 직선 미리보기, 이전 순서와 총 거리 비교, '가는 길에 ○번 먼저' 경고, 묶음 연속 검사, 저장 후 route_legs 경로선·needs_check 표시, 강제 재계산) | web-dev | W1 | 완료 (W5 통과) |
| W5 | 검수: 규칙 체크리스트, `npm run build`, 서버 단위 테스트 | reviewer | W2~W4 | 완료 (1차 반려 → 재검수 통과, 2026-12-13) |
| W6 | 맥미니 설치(README 1~8), 관리자 계정, 예제 코스 7곳 등록, 백업·복원 시험 1회, 카카오 웹 플랫폼에 ngrok 도메인 등록 | Husky | W1~W5 | 대기 (체크리스트: M1-W6-checklist.md) |

## 후속 검토 (리더 결정 필요)

- [처리됨 2026-12-13] 이탈 반경 검사를 서버로 옮김: 지점 저장(POST·PATCH)과 도로 유형 변경 때 서버가 rules.json 기준으로 400(constraint exit_gt_enter). contracts/api.md '서버가 하는 일'. PATCH spots는 반경 필드가 없어도 저장될 값 전체를 검사한다(이미 위반 상태인 행은 같은 요청에서 고쳐야 저장됨, 리더 결정: 유지).
- 맥미니 테스트: `REQUIRE_PG=1 npm test`로 `skipped 0` 확인 (W6에서 Husky).
