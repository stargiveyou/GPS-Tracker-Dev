# Windows 테스트 서버

맥미니 운영 서버(`../server`)를 이 Windows PC에서 띄워 시험하는 폴더다. 운영에 쓰지 않는다.

## 무엇을 공유하고 무엇을 따로 두나

서버 코드는 한 벌만 둔다. 버그 수정이나 기능 추가는 `server/src`, `server/db`, `server/test/*.test.mjs` 에 한 번만 하면 두 OS에 같이 들어간다. OS마다 다른 부분만 폴더별로 둔다.

| 부분 | 맥미니 (`server/`) | Windows (`server-win/`) |
| --- | --- | --- |
| API 코드, 마이그레이션, 테스트 본문 | `src/`, `db/`, `test/*.test.mjs` | 공유 (`../server` 를 그대로 실행) |
| npm 의존성 (pg, sharp) | `server/node_modules` | 공유. `server/` 에서 `npm install` |
| PostgreSQL | Homebrew 서비스 | `scripts/pg.mjs` (포터블 zip, 127.0.0.1만) |
| 웹 앞단 `/` `/api` `/media` | `nginx/gps.conf` | `scripts/web.mjs` |
| 상시 실행 | `launchd/*.plist` | 없음 (필요할 때 손으로 띄움) |
| 백업, 복원 시험 | `backup/*.sh` | 없음 (시험 데이터는 버려도 됨) |
| 테스트 하네스 | `test/support/testDb.mjs` (유닉스 소켓) | `test/support/testDb.mjs` (TCP, .exe, pg 패키지) |
| 설정 예시 | `.env.example` | `.env.example` (키 이름은 같고 `PG_*`, `WEB_*` 추가) |

서버를 고칠 때 OS에 따라 다른 부분(시작 방법, 경로, 웹 앞단 경로 규칙, DB 관리, 테스트 하네스, 설정 키)이 바뀌면 두 폴더를 함께 고친다. 예: nginx에 경로나 헤더를 추가하면 `scripts/web.mjs` 에도, 새 환경 변수를 만들면 두 `.env.example` 에 모두 넣는다.

## 처음 설치

필요한 것: Node 22 이상, PostgreSQL 17 Windows용 (설치 프로그램 또는 EDB zip을 풀어 둔 것. 이 PC는 `C:\src\pgsql17`).

```powershell
cd server;      npm install          # pg, sharp (Windows용 sharp가 받아진다)
cd ..\admin-web; npm install; npm run build   # / 에서 보여 줄 관리자 웹
cd ..\server-win
copy .env.example .env               # DATABASE_URL 의 CHANGE_ME 를 비밀번호로, PG_BIN 확인
npm run pg:init                      # data\pg 생성, 127.0.0.1:55432 에서 시작, DB 생성
npm run migrate
npm run create-admin -- you@example.com   # 비밀번호는 화면에 안 보이게 입력 (PowerShell 창에서)
```

`pg:init` 은 DATABASE_URL 의 사용자를 이 시험 클러스터의 슈퍼유저로 만든다. 맥미니에서는 일반 사용자다.

## 띄우기와 멈추기

창 두 개에서:

```powershell
npm run pg:start     # 이미 켜져 있으면 그냥 넘어간다
npm start            # API 서버 127.0.0.1:8787
```
```powershell
npm run web          # http://127.0.0.1:8080  → / 관리자 웹, /api, /media
```

멈출 때는 두 창에서 Ctrl+C, 그다음 `npm run pg:stop`. 상태 확인은 `npm run pg:status`.

웹 앞단은 nginx gzip 설정과 같게 응답을 압축한다: 텍스트 형식(JSON, JS, CSS, HTML, SVG)만, `Accept-Encoding: gzip`일 때만, Content-Length가 1KB 미만이면 그대로, 사진은 압축하지 않음, `Vary: Accept-Encoding`, 압축한 응답의 ETag는 `W/`, `/api`로 넘기는 `If-None-Match`는 `W/`를 뗀다. 압축 값을 바꾸면 `server/nginx/gps.conf`와 함께 고친다.

웹 앞단(`scripts/web.mjs`)이 nginx와 다른 점:
- `X-Forwarded-Proto`를 `http`로 보낸다 (nginx는 `https`). 지금 API는 이 헤더를 읽지 않는다. 읽게 되면 두 곳을 함께 고친다.
- 관리자 웹 `index.html` 대체 응답에 `Cache-Control: no-cache`를 붙인다 (nginx에는 없음).
- 경로를 정규화하지 않는 대신 `/api/` 경로에 `.`·`..` 조각이 있으면 400, 콜론이 든 `/media` 경로는 404로 막는다.
- `WEB_HOST`·`HOST`가 루프백 주소가 아니면 시작하지 않는다.

관리자 웹을 고치면서 볼 때는 `npm run web` 대신 `admin-web` 에서 `npm run dev` (5173, /api 를 8787로 넘긴다)를 써도 된다. 단 vite 개발 서버는 `/media` 도 API로 넘기므로 사진은 `npm run web` 쪽에서만 보인다.

앱(실기기)에서 붙이려면 ngrok을 이 PC에서 `ngrok http 8080` 으로 띄우고 `COOKIE_SECURE=true`, `TRUST_PROXY=true` 로 바꾼다. ngrok 개발 도메인은 하나뿐이라 맥미니와 동시에 쓰지 않는다.

## 테스트

```powershell
$env:REQUIRE_PG=1; npm test
```

`../server/test/*.test.mjs` 를 고치지 않고 그대로 돌리되, `test/register.mjs` 가 하네스(`./support/testDb.mjs`)만 이 폴더의 Windows용으로 바꿔 끼운다. 이어서 `test/web.test.mjs` (웹 앞단)가 돈다. 요약에서 `fail 0`, `skipped 0` 을 확인한다. PostgreSQL bin 폴더는 `PG_BIN` → `C:\src\pgsql17\bin` → `C:\Program Files\PostgreSQL\17(16)\bin` → PATH 순으로 찾는다.

맥미니 쪽은 `server/` 에서 `REQUIRE_PG=1 npm test` 로 같은 본문을 돌린다 (웹 앞단 테스트 제외).

## 지키는 것

- DB와 API, 웹 앞단은 모두 127.0.0.1에서만 듣는다. 방화벽 예외를 만들지 않는다.
- `.env`, `data/`, `media/` 는 커밋하지 않는다 (`.gitignore`). 카카오 REST 키는 `.env` 에만 둔다.
