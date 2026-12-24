# 관리자 웹

React + Vite + 카카오맵 Web(JavaScript) SDK. 빌드 결과를 맥미니 nginx가 `/` 에서 서빙한다.

- 카카오 개발자 콘솔의 웹 플랫폼에 ngrok 개발 도메인과 로컬 개발 주소를 등록한다.
- API 호출은 같은 도메인의 `/api` 로 보내고 `ngrok-skip-browser-warning` 헤더를 붙인다.
- 화면: 코스 목록, 코스 편집(도로 유형 포함), 지점 목록, 지점 편집, 코스 순서, 변경 이력. 디자인 템플릿은 기획 단계 디자인 캔버스를 따른다.
- API 형식은 contracts/api.md를 따른다.

## 개발

Node 22 이상 (작업 환경: Node 24, npm 11).

```
cd admin-web
npm install
cp .env.example .env.local     # VITE_KAKAO_JS_KEY 채우기 (커밋 금지)
npm run dev                    # http://localhost:5173
```

- 개발 서버는 `/api`, `/media` 를 `VITE_API_ORIGIN`(기본 `http://127.0.0.1:8787`)으로 넘긴다. API 서버(`server/`, `npm start`)를 먼저 띄운다.
- 세션 쿠키는 `Secure` 라서 http 주소에서는 `localhost` 로 접속한다(Chrome·Firefox는 localhost의 Secure 쿠키를 받는다). 안 되면 로컬 API 서버만 `COOKIE_SECURE=false` 로 띄운다.
- 카카오맵: 카카오 개발자 콘솔 > 앱 > 플랫폼 > Web 에 `http://localhost:5173` 과 ngrok 도메인을 등록한다. 키가 없으면 지도 자리에 '카카오 JS 키가 없습니다'가 뜨고 나머지 화면은 그대로 쓸 수 있다.
- 판정·검증 숫자는 `contracts/rules.json` 을 `@contracts/rules.json` 으로 import 해서 쓴다 (`src/lib/rules.ts`).

| 명령 | 하는 일 |
| --- | --- |
| `npm run dev` | 개발 서버 |
| `npm test` | vitest (lib 함수, API 클라이언트, 로그인 흐름) |
| `npm run typecheck` | 타입 검사만 |
| `npm run build` | 타입 검사 + `dist/` 빌드 |
| `npm run lint` | oxlint |

## 빌드와 배포 (맥미니)

```
cd admin-web
npm ci
npm run build                  # admin-web/dist 생성
```

nginx(`server/nginx/gps.conf`)의 `root` 가 `<gps>/admin-web/dist` 를 가리킨다. 빌드 뒤 nginx 재시작은 필요 없다. 해시가 붙은 `/assets/*` 는 30일 캐시라서, 새 빌드는 새 파일 이름으로 바로 반영된다.

운영 빌드에도 `VITE_KAKAO_JS_KEY` 가 필요하다 (맥미니의 `admin-web/.env.local` 또는 빌드 때 환경 변수). JS 키는 브라우저에 그대로 보이는 공개 키이고, 도메인 등록으로 보호된다. REST 키는 서버 환경 변수에만 둔다.

## 폴더

```
src/
  api/          API 클라이언트(client.ts)와 타입(types.ts), 엔드포인트 함수(index.ts의 api)
  auth/         로그인 상태(AuthProvider, RequireAuth, useAuth)와 로그인 화면
  components/
    KakaoMap/   SDK 로더, <KakaoMap>, 지도 그리기 도우미(useOverlays 등)
    ui/         Button, ConfirmDialog/useConfirm, StatusBadge, Alert/IssueList, Field, Modal, Toast, PageHeader, GroupTabs
  hooks/        useApi, useAction
  layout/       상단 메뉴, 코스 탭
  lib/          rules.json 헬퍼, 거리, Plus Code, 좌표 해석, 사진 줄이기, 저장 전 검사, 마크다운, 표시 형식
  pages/        화면별 폴더 (groups, settings, changes, spots, map, order). 각 폴더의 index.tsx가 진입 파일
  routes.ts     화면 주소(paths)
  App.tsx       라우터
```
