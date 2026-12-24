# 맥미니 서버 설정 체크리스트

맥미니에서 이 파일을 위에서부터 따라 하면 운영 서버가 설정된다.
- 서버 구성: PostgreSQL, API 서버, nginx, ngrok, 백업
- 기준일: 2026-12-13
- 서버 코드는 Windows PC에서 만들고 검수를 통과한 상태다.
- 이 PC에는 맥미니 기본 설정(nginx, ngrok 서비스, 잠자기·전원)이 이미 되어 있다고 본다(M0).

Claude 세션이 이 파일을 읽고 대신 진행해도 된다. 단, 다음은 Husky가 직접 입력한다.
- 비밀번호
- 카카오 키
- ngrok 토큰

비밀 값은 아래 파일에만 넣고, 화면 출력, 로그, 커밋에 남기지 않는다.
- `server/.env`
- `admin-web/.env.local`
- `server/backup/backup.env`
- `~/.pgpass`

자세한 설명은 `server/README.md`에 있다. 이 파일은 순서와 확인 항목만 담는다.

---

## 0. 지금까지 된 것 (서버 쪽)

| 항목 | 상태 | 위치 |
| --- | --- | --- |
| DB 스키마·트리거 | 완료. 공개 조건, 묶음 검사, 순서, 변경 이력, 버전 증가, 앱 묶음 JSON | `server/db/migrations/001_init.sql`. 서버를 시작하면 자동으로 적용된다 |
| API 서버 | 완료. 관리자 로그인(세션 쿠키), 코스·지점·사진·순서·설정, 공개 `/api/version`·`/api/bundle`(ETag 304), 카카오 길찾기 경로 계산, 구글 링크·Plus Code 해석 | `server/src/` |
| 이탈 반경 검사 | 완료 (2026-12-13). 지점 저장과 도로 유형 변경 때 400 `exit_gt_enter` | `server/src/rules.mjs`, `app.mjs` |
| 판정 상수 읽기 | 완료. `contracts/rules.json`이 없으면 서버가 시작하지 않는다 | `RULES_PATH` (비우면 `../contracts/rules.json`) |
| 사진 처리 | 완료. 긴 변 1600px JPEG로 다시 만들고 EXIF(촬영 위치)를 지운다 | `server/src/services/media.mjs` |
| nginx 경로 | 설정 예시 있음 | `server/nginx/gps.conf` |
| 백업·복원 시험 | 스크립트 있음 | `server/backup/`, `server/launchd/` |
| 관리자 웹 | 완료. 코스, 지점 편집(지도), 지도, 코스 순서, 변경 이력, 설정 | `admin-web/` |
| 테스트 | Windows에서 40/40 통과(서버 33 + Windows 웹 앞단 7). 맥미니에서는 아직 돌려 보지 않았다 | `server/test/` |

2026-12-13에 고친 테스트 두 가지:
- **테스트 래퍼**: '사진…'과 '코스 복제…' 두 통합 테스트가 그동안 본문 없이 통과로 표시됐다. 래퍼를 고쳐 이제 실제로 돈다. 맥미니에서 처음 돌려 보는 것이다.
- **테스트 하네스**: 임시 DB가 시작 도중 실패해도 정리하도록 바꿨다.

Windows 쪽 사정:
- `server-win/`은 같은 서버 코드를 Windows PC에서 띄우는 시험 폴더다. 맥미니에는 필요 없다.
- 서버 코드는 `server/` 한 벌만 있다.

---

## 1. 파일 받기

맥미니에서 쓰는 부분(server, admin-web, contracts, 이 체크리스트)은 GitHub 저장소 https://github.com/stargiveyou/GPS-Tracker-Server 에 있다. **공개 저장소**이므로 비밀 값은 절대 커밋하지 않는다.

맥미니 폴더 구조는 아래와 같다. launchd와 nginx 예시가 이 경로를 쓴다. 다른 경로를 쓰면 2·5·6장의 경로도 함께 바꾼다.

```
~/gps/           ← 저장소를 여기에 clone
  server/
  admin-web/
  contracts/     ← 서버가 ../contracts/rules.json을 읽는다. 꼭 server 옆에 둔다
  docs/tasks/    ← 이 체크리스트
  media/         ← 사진 저장 폴더 (새로 만든다, .gitignore)
  logs/          ← launchd 로그 (새로 만든다, .gitignore)
```

- [ ] `git clone https://github.com/stargiveyou/GPS-Tracker-Server.git ~/gps`
- [ ] `mkdir -p ~/gps/media ~/gps/logs`
- [ ] `node_modules/`, `admin-web/dist/`, 모든 `.env`·`.env.local`·`backup.env`는 저장소에 없다. 맥미니에서 아래 단계로 만든다.
- 앱(`app/`, iOS 빌드용, M2-A6)은 이 저장소에 없다. Windows PC에서 따로 옮긴다 (`app/build/`, `app/.dart_tool/`, `app/ios/Pods/`, `env.json` 제외).
- [ ] `ls ~/gps/contracts/rules.json`이 있는지 확인한다

---

## 2. 도구 설치

- [ ] Node 22 이상
  - `brew install node`
  - `node -v`가 v22 이상인지 본다
  - `which node`의 경로를 적어 둔다. Apple Silicon은 보통 `/opt/homebrew/bin/node`이고, 5장 plist에 쓴다.
- [ ] PostgreSQL 17
  ```bash
  brew install postgresql@17
  brew services start postgresql@17
  export PATH="/opt/homebrew/opt/postgresql@17/bin:$PATH"   # keg-only라 PATH에 없다. ~/.zshrc에도 넣는다
  psql -V
  ```
- [ ] DB 포트가 맥미니 밖으로 열리지 않았는지 확인한다
  - `lsof -nP -iTCP:5432 -sTCP:LISTEN` 결과에 `127.0.0.1`과 `[::1]`만 보여야 한다. `*:5432`가 보이면 안 된다.
  - Homebrew 기본값 `listen_addresses='localhost'`를 바꾸지 않는다.

---

## 3. DB와 서버

- [ ] DB 사용자와 DB를 만든다
  ```bash
  createuser gps -P -d      # 비밀번호 입력. -d는 복원 시험이 임시 DB를 만들기 때문에 필요
  createdb -O gps gps
  ```
  - 이미 `-d` 없이 만들었으면 `psql -d postgres -c 'alter role gps createdb'`를 실행한다.
- [ ] 의존성을 설치한다: `cd ~/gps/server && npm install`
  - sharp 맥용 바이너리가 받아진다.
- [ ] `.env`를 만든다: `cp .env.example .env && chmod 600 .env`. 값은 아래처럼 채운다.

  | 키 | 값 |
  | --- | --- |
  | `DATABASE_URL` | `postgres://gps:<비밀번호>@127.0.0.1:5432/gps` |
  | `MEDIA_DIR` | `/Users/<맥 사용자>/gps/media` |
  | `KAKAO_REST_KEY` | 카카오 REST 키. 비우면 경로가 모두 '확인 필요'로 저장된다 |
  | `COOKIE_SECURE` | `true` (ngrok이 https라서) |
  | `TRUST_PROXY` | `true` (nginx 뒤에서 돌기 때문) |
  | `HOST` | `127.0.0.1` |
  | `PORT` | `8787` |
  | `RULES_PATH` | 비워 둔다 |

- [ ] `npm run migrate` → `applied 001_init.sql`이 나와야 한다
- [ ] `npm run create-admin -- <관리자 이메일>`
  - 비밀번호는 화면에 안 보이게 입력되고, 10자 이상이어야 한다.
- [ ] **테스트를 돌린다**: `REQUIRE_PG=1 npm test`
  - 결과가 `fail 0`, **`skipped 0`**, `pass 33`이어야 한다.
  - PostgreSQL을 못 찾으면 `PG_BIN=/opt/homebrew/opt/postgresql@17/bin REQUIRE_PG=1 npm test`로 돌린다.
  - '사진: 줄여서 저장…'과 '코스 복제…'가 각각 수십 ms 이상 걸리는지 본다. 0.1ms 근처면 본문이 돌지 않은 것이다.
  - `skipped`에 'sharp 없음'이 있으면 `npm install`을 다시 한다.
  - '이탈 반경 검사: 진입 반경을 비운 지점은…'이 통과해야 한다.
  - 끝난 뒤 `ls $TMPDIR | grep gps-`가 비어 있어야 한다. 임시 DB가 정리됐다는 뜻이다.
- [ ] rules.json 안전장치를 확인한다
  - `mv ../contracts/rules.json /tmp/` 후 `npm start`를 실행한다.
  - '서버를 시작하지 않습니다' 메시지가 나오고 종료되는지 본다.
  - 확인한 뒤 `mv /tmp/rules.json ../contracts/`로 되돌린다.
- [ ] 이미 운영 데이터가 있는 DB라면, 이탈 반경 위반 지점이 없는지 확인한다. 결과는 0행이어야 한다.
  ```sql
  select s.id, s.code, s.status, s.enter_radius, s.exit_radius, g.road_profile from spots s join groups g on g.id = s.group_id
   where s.exit_radius is not null
     and s.exit_radius <= coalesce(s.enter_radius, case g.road_profile when 'city' then 80 when 'national' then 120 when 'highway' then 250 end);
  ```

---

## 4. 관리자 웹 빌드

- [ ] `cd ~/gps/admin-web && cp .env.example .env.local`
  - `VITE_KAKAO_JS_KEY=`에 JavaScript 키를 넣는다. 빌드할 때 이 값이 들어가므로 빌드 전에 넣어야 한다.
- [ ] 카카오 개발자 콘솔 > 플랫폼 > Web에 ngrok 개발 도메인(`https://…ngrok-free.app`)을 등록한다
  - 관리자 웹을 개발할 때도 쓸 거면 `http://localhost:5173`도 등록한다.
- [ ] `npm install && npm test && npm run build`
  - 테스트가 모두 통과하고 `dist/index.html`이 생겨야 한다.

---

## 5. API 서버 상시 실행 (launchd)

- [ ] 복사한 뒤 **복사본**의 경로를 고친다 (저장소 파일을 고치면 `git pull`이 충돌한다)
  ```bash
  cp ~/gps/server/launchd/com.gps.api.plist ~/Library/LaunchAgents/
  sed -i '' "s#CHANGE_ME#$(whoami)#g" ~/Library/LaunchAgents/com.gps.api.plist
  ```
  - node 경로(`/opt/homebrew/bin/node`)가 2장에서 적어 둔 값과 다르면 복사본에서 바꾼다.
- [ ] 등록한다: `launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.gps.api.plist`
- [ ] 확인한다
  - `curl -s http://127.0.0.1:8787/api/health` → `{"ok":true}`
  - `tail ~/gps/logs/api.log`에 `gps api listening on http://127.0.0.1:8787`이 있어야 한다.
  - KAKAO_REST_KEY를 넣었다면 경고 줄이 없어야 한다.
- [ ] 다시 시작해 본다: `launchctl kickstart -k gui/$(id -u)/com.gps.api` → health가 다시 `ok`
- [ ] 8787 포트가 밖으로 열리지 않았는지 본다: `lsof -nP -iTCP:8787 -sTCP:LISTEN` 결과에 `127.0.0.1`만 있어야 한다

---

## 6. nginx

- [ ] `server/nginx/gps.conf`의 location 세 개를 nginx 설정 폴더(예: `/opt/homebrew/etc/nginx/`)의 기존 server 블록에 옮겨 넣는다 (저장소 파일은 고치지 않는다)
  - 세 개: `/`, `/api/`, `/media/`, 그리고 `/assets/` 캐시 설정
  - `root`는 `/Users/<사용자>/gps/admin-web/dist`로 바꾼다.
  - `alias`는 `/Users/<사용자>/gps/media/`로 바꾼다. 끝의 `/`를 빼면 안 된다 (`location /media/`와 짝).
  - `client_max_body_size 16m`과 보안 헤더 세 줄도 함께 넣는다.
- [ ] `nginx -t && nginx -s reload`
- [ ] 로컬에서 확인한다. 8080은 ngrok이 보내는 포트다. 다른 포트를 쓰면 그 포트로 바꾼다.
  - `curl -sI http://127.0.0.1:8080/` → 200
  - `curl -s http://127.0.0.1:8080/api/version` → `{"version":…,"min_app_version":"1.0.0"}`
  - `curl -s -o /dev/null -w '%{http_code}' -X POST http://127.0.0.1:8080/media/x.jpg` → 403
- [ ] `/`가 403이면 nginx 작업자가 홈 폴더를 읽지 못하는 것이다
  - `brew services`로 사용자 권한으로 돌리는지 확인한다.
  - 아니면 `~/gps`의 읽기 권한을 확인한다.

### 6-1. 응답 압축 (M6 D2b, 2026-12-17)

- [ ] `server/nginx/gps.conf`의 gzip 여섯 줄(`gzip on` ~ `gzip_vary on`)을 기존 server 블록에 넣는다. `location /api/` 안의 `set $gps_if_none_match ...`, `if (...)`, `proxy_set_header If-None-Match ...` 세 부분도 함께 옮긴다. 그다음 `nginx -t && nginx -s reload`
- [ ] 관리자 웹 JS 압축: `curl -s -o /dev/null -D - -H 'Accept-Encoding: gzip' http://127.0.0.1:8080/assets/$(ls ~/gps/admin-web/dist/assets | grep '^index-.*\.js$')` → `Content-Encoding: gzip`, `Vary: Accept-Encoding`
- [ ] 묶음 압축과 약한 ETag (공개 코스가 있어 묶음이 1KB를 넘을 때만): `curl -s -o /dev/null -D - -H 'Accept-Encoding: gzip' http://127.0.0.1:8080/api/bundle` → `Content-Encoding: gzip`, `ETag: W/"v<버전>"`
- [ ] 작은 API 응답은 압축하지 않음: `curl -s -o /dev/null -D - -H 'Accept-Encoding: gzip' http://127.0.0.1:8080/api/version` → `Content-Encoding` 없음, `Content-Length` 있음
- [ ] 압축을 안 받는 클라이언트: `curl -s -o /dev/null -D - http://127.0.0.1:8080/api/bundle` → `Content-Encoding` 없음, `ETag: "v<버전>"`
- [ ] 앱 방식 304: `V=$(curl -s http://127.0.0.1:8080/api/version | sed -E 's/.*"version":([0-9]+).*/\1/'); curl -s -o /dev/null -w '%{http_code}\n' -H 'Accept-Encoding: gzip' -H "If-None-Match: \"v$V\"" http://127.0.0.1:8080/api/bundle` → `304`
- [ ] 약한 ETag를 돌려보내도 304: 위 명령에서 `-H "If-None-Match: W/\"v$V\""` → `304`
- [ ] 사진은 압축하지 않음: `curl -s -o /dev/null -D - -H 'Accept-Encoding: gzip' -H 'ngrok-skip-browser-warning: 1' https://<도메인>/media/<저장된 사진 경로>` → `Content-Encoding` 없음, `Content-Type: image/jpeg`
- [ ] ngrok을 거쳐서도 압축됨 (묶음이 1KB를 넘을 때만): `curl -s -o /dev/null -D - -H 'Accept-Encoding: gzip' -H 'ngrok-skip-browser-warning: 1' https://<도메인>/api/bundle` → `Content-Encoding: gzip`

### 6-2. 보안 헤더와 오류 처리 (M6 D2 마무리, 2026-12-17)

- [ ] `server/nginx/gps.conf`의 `/assets/`와 `/media/` location 안 보안 헤더 세 줄(X-Content-Type-Options, X-Frame-Options, Referrer-Policy)도 옮겨 넣는다. 그다음 `nginx -t && nginx -s reload`
- [ ] 관리자 웹 JS: `curl -s -o /dev/null -D - http://127.0.0.1:8080/assets/$(ls ~/gps/admin-web/dist/assets | grep '^index-.*\.js$')` → `X-Frame-Options: DENY`, `Referrer-Policy: same-origin`, `X-Content-Type-Options: nosniff`, `Cache-Control: public, immutable`
- [ ] 사진: `curl -s -o /dev/null -D - http://127.0.0.1:8080/media/<저장된 사진 경로>` → 보안 헤더 세 개, `Content-Type: image/jpeg`
- [ ] 없는 사진: `curl -s -o /dev/null -D - http://127.0.0.1:8080/media/none.jpg` → 404, 보안 헤더 세 개
- [ ] `/`와 `/api/version`에도 보안 헤더 세 개가 그대로 있음: `curl -s -o /dev/null -D - http://127.0.0.1:8080/` , `curl -s -o /dev/null -D - http://127.0.0.1:8080/api/version`
- [ ] 잘못된 경로에도 API가 죽지 않음: `printf 'GET //[ HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n' | nc 127.0.0.1 8787` → `400`, 이어서 `curl -s http://127.0.0.1:8787/api/version` 이 응답함

---

## 7. ngrok 도메인으로 확인

- [ ] ngrok 서비스가 8080으로 보내는지 확인한다(M0 설정)
- [ ] 다른 기기(휴대폰 등)에서 아래가 되는지 본다
  - `https://<도메인>/`에서 관리자 웹이 열리고 로그인된다.
  - 새로 고침해도 로그인이 유지된다. Secure 쿠키이기 때문이다.
- [ ] `curl -s -H 'ngrok-skip-browser-warning: 1' https://<도메인>/api/version`이 응답한다
- [ ] 관리자 웹 기능 점검은 `docs/tasks/M1-W6-checklist.md` 3장을 따른다
  - 점검 내용: 예제 코스 7곳 등록, 사진, 공개, 순서, 경로선, 되돌리기
- [ ] DB 포트(5432)와 관리 도구가 ngrok이나 nginx로 열려 있지 않은지 확인한다

---

## 8. 백업 (M1 완료 기준)

- [ ] 맥미니 밖 디스크를 연결하고 백업 폴더를 만든다. 예: `/Volumes/<디스크>/gps-backup`
- [ ] 백업 설정을 만든다: `cp ~/gps/server/backup/backup.env.example ~/gps/server/backup/backup.env && chmod 600 ~/gps/server/backup/backup.env`
  - `BACKUP_DIR` = 위 폴더
  - `MEDIA_DIR` = `/Users/<사용자>/gps/media`
  - `PG_BIN` = `/opt/homebrew/opt/postgresql@17/bin`
- [ ] DB 비밀번호는 `~/.pgpass`에 넣는다
  - 내용: `127.0.0.1:5432:*:gps:<비밀번호>`
  - `chmod 600 ~/.pgpass`
- [ ] `bash ~/gps/server/backup/backup.sh` → `BACKUP_DIR/db/gps-*.dump`와 `BACKUP_DIR/media/`가 생겨야 한다
- [ ] `bash ~/gps/server/backup/restore-test.sh` → `BACKUP_DIR/logs/backup.log`에 '통과'가 남아야 한다
  - 'permission denied to create database'가 나오면 3장의 `alter role gps createdb`를 실행한다.
- [ ] 자동 실행을 등록한다
  - 등록할 파일: `com.gps.backup.plist`(매일 03:30), `com.gps.restore-test.plist`(매달 1일 04:30)
  - 5장처럼 `~/Library/LaunchAgents/`에 복사한 뒤 복사본의 `CHANGE_ME`를 고치고 `launchctl bootstrap gui/$(id -u) …`
- [ ] 다음 날 `BACKUP_DIR/db`에 새 덤프가 생겼는지 본다
- [ ] 외부 디스크를 뺀 채 `backup.sh`를 돌려 본다 → 실패해야 하고, 맥미니 안에 백업이 쌓이면 안 된다

**여기까지 끝나면 M1 완료다.** 아래 둘을 고친다.
- `docs/milestones.md` M1 상태를 '완료'로 바꾼다.
- `docs/tasks/M1-W6-checklist.md`에 체크한다.

---

## 9. 앞으로 서버를 업데이트할 때 (매번)

서버 코드는 Windows PC에서 고치고 `server-win`으로 테스트한 뒤 GitHub 저장소에 올린다. 맥미니는 `git pull`로 받는다.

- [ ] 업데이트 전에 백업한다: `bash ~/gps/server/backup/backup.sh`
- [ ] `cd ~/gps && git pull`
  - `.env`, `backup.env`, `.env.local`은 .gitignore라 그대로 남는다. 맥미니에서 고친 plist·nginx 설정은 저장소 파일이 아니라 복사본(`~/Library/LaunchAgents`, nginx 설정 폴더)을 고친 것이어야 pull이 충돌하지 않는다.
  - `.env.example`에 새 키가 생겼으면 `.env`에도 추가한다.
- [ ] `package.json`이 바뀌었으면 `npm install`을 실행한다. `server/`와 `admin-web/` 각각이다.
- [ ] `cd ~/gps/server && REQUIRE_PG=1 npm test` → `fail 0`, `skipped 0`
- [ ] API를 다시 시작한다: `launchctl kickstart -k gui/$(id -u)/com.gps.api`
  - 새 마이그레이션은 시작할 때 자동으로 적용된다.
  - `api.log`에 `applied …`가 있는지 본다.
- [ ] 관리자 웹이 바뀌었으면 `cd ~/gps/admin-web && npm run build`
  - 열려 있던 브라우저 탭에는 '새 버전이 있습니다' 안내가 뜬다.
- [ ] nginx 경로나 헤더가 바뀌었으면(`server/nginx/gps.conf`) 설정을 반영하고 `nginx -t && nginx -s reload`
- [ ] `curl -s http://127.0.0.1:8787/api/health`와 ngrok 도메인 `/api/version`을 확인한다

---

## 10. 앞으로 맥미니에서 할 일 (마일스톤별)

| 시점 | 할 일 | 문서 |
| --- | --- | --- |
| M2-A6 (지금) | 앱 iOS 빌드와 서명은 맥미니에서 한다(서버와 별개). Xcode, CocoaPods, Flutter 설치 → `app/`에서 `flutter build ios` | `docs/tasks/M2-A6-checklist.md` 1장 |
| M2-A6·M3 | 실기기 시험 때 이 서버를 쓴다. 앱 `env.json`의 `API_BASE_URL` = ngrok 도메인 | `app/README.md` |
| M3 B2 확인 | 관리자 웹 설정에서 `min_app_version`을 올렸다가 되돌리는 시험. 요청 수는 ngrok inspector(`http://127.0.0.1:4040`)에서 센다 | `docs/tasks/M3-B2-checklist.md` |
| M3 이후 | 판정 시나리오를 바꿔도 서버는 바뀌지 않는다. 서버 변경이 생기면 9장 절차를 따른다 | |
| M6 | 실제 코스 원고와 사진 입력. 사진은 장당 300KB 안팎(서버가 1600px로 줄인다). ngrok 대시보드에서 월 사용량을 확인한다(나가는 데이터 1GB, 요청 2만 건) | `docs/plan.md` M6 |
| M7 | 배포 빌드 서명(iOS)은 맥미니에서 한다 | `docs/plan.md` M7 |

## 지키는 것

- DB(5432)와 API(8787)는 127.0.0.1에서만 듣는다. 밖으로 나가는 길은 nginx(8080) → ngrok 하나뿐이다.
- 카카오 REST 키는 `server/.env`에만 둔다. JavaScript 키는 `admin-web/.env.local`에 둔다. 둘 다 커밋하지 않는다.
- 비밀 값 파일(`.env`, `backup.env`, `.pgpass`)은 `chmod 600`으로 둔다.
- 서버 로그와 크래시 리포트에 좌표나 위치 로그를 남기지 않는다. 서버는 앱에서 위치를 받지 않는다.

## 문제가 생기면

리더 세션(Windows PC)에 아래를 알려 준다.
- 몇 장 몇 번째 항목인지
- 실행한 명령
- 오류 메시지. `~/gps/logs/api.log`의 마지막 줄들과 브라우저 콘솔 메시지를 포함한다.

비밀번호, 키, 좌표는 붙이지 않는다.
