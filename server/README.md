# 맥미니 서버

맥미니 기본 설정(nginx, ngrok 서비스, 잠자기·전원)은 끝났다. 이 폴더는 DB, API 서버, nginx 경로, 백업이다 (M1).

Windows PC에서 시험할 때는 `../server-win` 이 이 폴더의 `src/`, `db/`, `test/*.test.mjs` 를 그대로 실행한다. 서버 코드는 여기서만 고치고, OS마다 다른 부분(시작 방법, nginx 경로 규칙, DB 관리, 테스트 하네스, `.env.example` 키)이 바뀌면 `server-win/` 도 함께 고친다 (`../server-win/README.md`).

## 구성

```
인터넷 → ngrok 개발 도메인 → nginx (nginx/gps.conf)
    /        → admin-web 빌드 결과
    /api     → API 서버 127.0.0.1:8787 (src/)
    /media   → 사진 폴더 (MEDIA_DIR)
PostgreSQL → 맥미니 안에서만 열림
```

- API 서버: Node 22 이상, 의존성은 `pg`, `sharp` 두 개뿐이다. 프레임워크 없이 node:http로 돈다.
- 규칙 대부분(공개 조건, 묶음 검사, 순서, 삭제 조건, 변경 이력, 버전 증가, 앱 묶음 JSON)은 DB 함수와 트리거에 있다: `db/migrations/001_init.sql`.
- API 형식: `../contracts/api.md`
- 판정 상수: 반경 허용 범위와 도로 유형 프리셋은 `../contracts/rules.json`에서 읽는다. 다른 곳에 두면 `RULES_PATH`로 지정한다(상대 경로는 server/ 기준). 파일이 없거나 값이 빠졌으면 서버는 이유를 출력하고 시작하지 않는다.
- 이탈 반경 검사: 지점 저장(POST·PATCH spots)과 코스 도로 유형 변경 때 실효 이탈 반경(exit_radius ?? 진입 × 비율)이 실효 진입 반경(enter_radius ?? 코스 프리셋)보다 크지 않으면 400 `constraint: "exit_gt_enter"`. DB 제약 `spots_exit_gt_enter`는 진입 반경을 비운 지점을 못 막으므로, 서버가 코스 행을 `for update`로 잠그고 같은 트랜잭션에서 검사한다 (`src/rules.mjs`, `src/app.mjs`).

## 처음 설치 (맥미니)

1. PostgreSQL에 DB와 사용자를 만든다: `createuser gps -P -d` → `createdb -O gps gps` (`-d`: 복원 시험 `backup/restore-test.sh`가 gps 사용자로 임시 DB를 만들고 지운다)
2. `server/` 에서 `npm install`
3. `.env.example` 을 `.env` 로 복사해 채운다 (DATABASE_URL, MEDIA_DIR, KAKAO_REST_KEY)
4. `npm run migrate` (서버 시작 때도 자동 적용)
5. 관리자 계정: `npm run create-admin -- 이메일` (비밀번호는 화면에 안 보이게 입력, 10자 이상)
6. `npm start` 로 확인 → `curl http://127.0.0.1:8787/api/health`
7. 상시 실행: `launchd/com.gps.api.plist` 의 경로를 고쳐 `~/Library/LaunchAgents/` 에 넣고 `launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.gps.api.plist`
8. nginx: `nginx/gps.conf` 의 location 세 개(각 location 안의 보안 헤더 줄 포함)와 gzip 여섯 줄을 기존 server 블록에 넣고 `nginx -t && nginx -s reload`

## DB 백업 (Husky가 복원 확인)

DB와 사진을 함께 백업한다. 사진은 DB 밖 디스크에 있어서 DB 덤프만으로는 복원되지 않는다.

1. `backup/backup.env.example` 을 `backup/backup.env` 로 복사해 채운다 (BACKUP_DIR는 맥미니 밖 디스크)
2. 손으로 한 번: `bash backup/backup.sh` → BACKUP_DIR/db 에 덤프, BACKUP_DIR/media 에 사진
3. 복원 시험: `bash backup/restore-test.sh` → 최신 덤프를 임시 DB에 복원, 운영 DB와 행 수·버전 비교, 사진 파일 누락 검사, 임시 DB 삭제
4. 자동 실행: `launchd/com.gps.backup.plist` (매일 03:30), `launchd/com.gps.restore-test.plist` (매달 1일)
5. 결과는 BACKUP_DIR/logs/backup.log. 실패하면 macOS 알림이 뜬다

외부 디스크가 빠져 있으면 백업은 맥미니 안에 쌓지 않고 실패로 끝난다.

M1 완료 기준: 매일 백업이 맥미니 밖 디스크에 쌓이고, 복원 시험을 1회 통과한다.

## 테스트

```
npm test
```

PostgreSQL 바이너리(initdb, pg_ctl, createdb)가 있으면 임시 클러스터를 띄워 실제 DB로 API 전체를 돌린다 (`test/support/testDb.mjs`). 없으면 통합 테스트는 실패하지 않고 `PostgreSQL 없음` 으로 skip 되고 단위 테스트만 돈다. 테스트에는 `pg` 대신 테스트 전용 최소 클라이언트(`test/support/miniPg.mjs`)를 쓴다.

바이너리는 이 순서로 찾는다: `PG_BIN` 환경 변수 → `/opt/homebrew/opt/postgresql@17/bin`, `@16` → `/usr/local/opt/postgresql@17/bin`, `@16` → `/Applications/Postgres.app/Contents/Versions/latest/bin` → `/usr/lib/postgresql/{17,16}/bin` → `/opt/homebrew/bin`, `/usr/local/bin` → PATH. Homebrew `postgresql@16`·`@17`은 keg-only라 PATH에 없을 수 있다. 다른 곳에 설치했으면 `PG_BIN=/경로/bin` 으로 알려 준다 (`backup/backup.env.example`의 `PG_BIN`과 같은 값).

**맥미니에서는 반드시 이렇게 돌린다.**

```
REQUIRE_PG=1 npm test
# 설치 위치가 다르면: PG_BIN=/opt/homebrew/opt/postgresql@16/bin REQUIRE_PG=1 npm test
```

`REQUIRE_PG=1`이면 PostgreSQL을 못 찾았을 때 skip 하지 않고 실패한다. 끝에 나오는 요약에서 `fail 0`, **`skipped 0`** 인지 확인한다. `skipped`가 0이 아니면 통합 테스트가 돌지 않은 것이다. 이유가 `sharp 없음`이면 `server/`에서 `npm install`을 다시 한다 (사진 테스트 2개).

## 보안 메모

- 관리자 세션: HttpOnly·Secure·SameSite=Strict 쿠키, DB에는 토큰의 sha256만 저장
- 관리자 쓰기 요청은 `X-GPS-Admin: 1` 헤더가 있어야 한다 (다른 사이트에서 위조한 요청 차단)
- 로그인 실패 5번이면 그 IP는 15분 잠김
- 업로드 사진은 긴 변 1600px JPEG로 다시 만들고 EXIF(촬영 위치 포함)를 지운다. 투명한 부분은 흰 바탕에 합성한다. 가로×세로가 `imageMaxInputPixels`(src/config.mjs)를 넘으면 400 "해상도가 너무 큽니다". `IMAGE_QUALITY`(1~100 정수)·`IMAGE_MAX_EDGE`(양의 정수)가 잘못됐으면 서버가 시작하지 않는다
- 다시 만든 JPEG가 목표 크기(contracts/rules.json `admin_warnings.upload_target_kb`)를 넘으면 품질을 낮추고, 그래도 넘으면 긴 변을 줄인다 (단계·최소 긴 변·최대 인코딩 횟수는 `src/config.mjs` 의 `imageFit`). 끝까지 못 맞추면 가장 작은 결과를 저장하고 응답에 `size_warning: { bytes, target_bytes }` 를 더한다 (contracts/api.md '사진 크기 맞추기')
- 구글 링크 해석은 구글 지도 호스트만 따라간다
