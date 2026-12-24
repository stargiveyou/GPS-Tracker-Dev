# GPS 근접 안내 앱 (GPS-Location-Tracker)

기획서 전체: docs/plan.md (원본 https://claude.ai/artifact/X4FU4fZSDkToVAjwxZ7uF9 에서 내보낸 사본)
마일스톤과 진행 상태: docs/milestones.md
이어서 할 일(세션 인계): docs/next-steps.md
팀 구성 화이트보드(사람용 링크): https://claude.ai/artifact/GmxXJRG7YvHadeW4v5KKtt

작업을 시작하기 전에 docs/plan.md에서 해당 마일스톤과 관련 섹션을 읽는다.

관리자가 등록한 좌표(지점)에 차로 다가가면 그 지점의 문구(토스트)나 설명 페이지를 바로 보여 주는 앱이다.
트래킹 앱이 아니다. 지도는 등록된 지점까지 카카오내비로 길을 안내하는 용도로만 쓴다.

## 바꾸면 안 되는 규칙

- 코스(그룹)는 서로 독립이다. 앱은 한 번에 한 코스만 켜고, 켜지 않은 코스는 알리지 않는다.
- 켠 코스의 지점은 순서와 관계없이 다가가면 즉시 표시한다. 순서는 길 안내 목적지만 정한다.
- 같은 cluster_key 지점은 한 번만 알린다.
- 주행 중(10km/h 이상)에는 설명 페이지를 자동으로 열지 않는다. 헤드업 알림과 음성만 쓴다. (사용자가 설정에서 동승자 모드를 켠 경우만 예외, plan.md 202줄. 기본은 꺼짐)
- 기기에는 지점별 마지막 표시 시각, 길 안내 목적지, 켠 코스와 코스를 켠 시각, 묶음과 공개 사진의 캐시만 남긴다. 진행 기록, 이동 경로, 위치 로그를 저장하거나 서버로 보내지 않는다. (코스를 켠 시각은 이번 투어에서 표시한 지점을 가리기 위한 값, 2026-12-13 Husky 승인) 앱 설정(알림·진동·동승자 모드 켜짐 여부)도 남긴다(2026-12-13 Husky 승인). 예외: 디버그 빌드에서만 깨우기 기록(시각, 깨운 원인, 정확도, 속도, 투어 구역 중심까지 거리, 판정 이벤트 이름. 좌표 없음)을 기기에 남긴다. 릴리스 빌드에는 남기지 않는다(2026-12-13 Husky 승인). 이 디버그 기록에는 판정 이벤트의 지점 번호와 그 지점까지 거리도 남길 수 있고, 디버그 화면에서 CSV로 공유 시트에 내보낼 수 있다. 서버로 보내지 않는다(2026-12-14 Husky 승인, 위치 로그 내보내기는 좌표 없이).
- 크래시 리포트에 좌표를 넣지 않는다.
- 판정 상수는 contracts/rules.md가 기준이다. 코드에 숫자를 따로 박지 않는다.

## 구성

| 부분 | 기술 | 위치 |
| --- | --- | --- |
| 서버 | 맥미니: PostgreSQL + API 서버 + nginx, ngrok 개발 도메인 하나 | server/ |
| Windows 테스트 서버 | 같은 서버 코드를 Windows PC에서 띄움 (포터블 PostgreSQL, nginx 대신 웹 앞단 스크립트). 운영에 쓰지 않음 | server-win/ |
| 관리자 웹 | React + Vite + 카카오맵 Web(JavaScript) SDK, nginx가 / 에서 서빙 | admin-web/ |
| 앱 | Flutter (+ Kotlin/Swift 네이티브 깨우기) | app/ |
| 계약 | DB 스키마, API 형식, 판정 상수 | contracts/ |
| 판정 시나리오 | 로그 재생 테스트의 입력과 기대 결과 | docs/scenarios/ |

- nginx 경로: `/` 관리자 웹, `/api` API 서버, `/media` 사진 파일.
- 앱과 관리자 웹의 모든 요청에 `ngrok-skip-browser-warning` 헤더를 붙인다.
- ngrok 무료 한도(월 나가는 데이터 1GB, 요청 2만 건) 때문에 앱은 버전을 먼저 확인하고 바뀌었을 때만 묶음을 받는다.
- DB 포트와 관리 도구는 맥미니 밖으로 열지 않는다.
- 카카오 REST 키는 서버 환경 변수에만 둔다. 저장소에 키를 커밋하지 않는다.
- iOS 빌드와 서명은 맥미니에서 한다.
- 맥미니는 GitHub 공개 저장소 https://github.com/stargiveyou/GPS-Tracker-Server 를 ~/gps 에 clone 해서 쓴다 (server/, admin-web/, contracts/, 맥미니 체크리스트 두 개만). 올릴 때는 `node tools/sync-server-repo.mjs <clone 폴더>`로 맞춘 뒤 확인하고 커밋·push 한다. 공개 저장소라 비밀 값을 올리지 않는다. push는 Husky가 요청할 때만 한다.
- 서버 코드(server/src, server/db, server/test/*.test.mjs)는 한 벌이고 server-win/ 이 그대로 실행한다. 서버 버그 수정·기능 추가로 OS마다 다른 부분(시작 방법, nginx 경로 규칙과 server-win/scripts/web.mjs, DB 관리, 테스트 하네스, .env.example 키)이 바뀌면 server/ 와 server-win/ 을 함께 각 OS에 맞게 고친다. 검수 때는 Windows에서 `server-win`의 `REQUIRE_PG=1 npm test`, 맥미니에서 `server`의 `REQUIRE_PG=1 npm test`를 돌린다. (2026-12-13 Husky 요청)

## 팀 운영

리더는 메인 세션이고, 팀원은 web-dev, app-dev, reviewer다 (.claude/agents/).

| 역할 | 쓸 수 있는 폴더 | 읽기만 |
| --- | --- | --- |
| 리더 | contracts/ 와 전체 | |
| web-dev | server/, server-win/, admin-web/ | contracts/, docs/ |
| app-dev | app/ | contracts/, docs/ |
| reviewer | 없음 | 전체 |

- 두 팀원이 같은 파일을 고치지 않는다. 계약 변경이 필요하면 리더에게 요청한다.
- docs/scenarios/ 는 Husky가 쓴다. app-dev는 시나리오와 기대 결과를 고치지 않는다. 시나리오가 틀렸다고 생각하면 리더에게 알린다.
- 작업 흐름: 리더가 마일스톤을 작업 5~6개로 쪼갬 → 개발자가 구현과 자체 테스트 후 reviewer에게 검수 요청 → reviewer가 규칙 체크리스트와 로그 재생 테스트로 통과·반려 판정.
- 실기기 확인, 현장 주행, 계정·서명·스토어 작업은 Husky가 한다. 에이전트는 확인 방법과 체크리스트를 준비한다.
