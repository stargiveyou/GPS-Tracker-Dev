# W6 맥미니 확인 체크리스트 (Husky)

M1 완료 기준을 확인하는 마지막 단계다. 코드 쪽(W1~W5)은 검수를 통과했다. 이 목록을 끝내면 docs/milestones.md의 M1을 '완료'로 바꾼다.

맥미니 설치 순서와 명령은 docs/tasks/macmini-server-checklist.md에 한 번에 정리했다(1·2·4장 대신 그 파일을 따라 하면 된다). 이 파일의 3장(관리자 웹 기능 점검)은 그대로 쓴다.

## 1. 준비

- [ ] 카카오 개발자 콘솔 웹 플랫폼에 ngrok 개발 도메인과 `http://localhost:5173` 등록
- [ ] JavaScript 키를 `admin-web/.env.local`에 `VITE_KAKAO_JS_KEY=...`로 넣기 (커밋 금지)
- [ ] REST 키는 `server/.env`의 `KAKAO_REST_KEY`에만 넣기

## 2. 서버 설치 (server/README.md '처음 설치' 1~8)

- [ ] PostgreSQL DB·사용자 만들기(`createuser gps -P -d`, 복원 시험에 createdb 권한 필요) → `npm install` → `.env` 채우기 → `npm run migrate`
- [ ] `npm run create-admin -- 이메일` (비밀번호 10자 이상)
- [ ] `REQUIRE_PG=1 npm test` 결과가 `fail 0`, `skipped 0`, `pass 33` (2026-12-13 기준 단위 14 + 통합 19) (경로가 다르면 `PG_BIN=/경로/bin`을 함께)
  - 2026-12-13 테스트 래퍼 수정 뒤 '사진: 줄여서 저장…'과 '코스 복제…' 두 통합 테스트가 실제로 돈다 (그전에는 본문이 빠진 채 통과로 표시됐다). 두 테스트가 각각 수십 ms 이상 걸리는지 확인한다. Windows PC에서는 `server-win`의 `REQUIRE_PG=1 npm test`로 40개(서버 33 + 웹 앞단 7) 모두 통과했다.
- [ ] 통합 테스트 중 '이탈 반경 검사: 진입 반경을 비운 지점은 코스 도로 유형 프리셋과 비교한다'가 통과 (서버 쪽 잠금 SQL을 처음 확인하는 테스트)
- [ ] 이미 데이터가 있으면, 이탈 반경 검사 이전에 저장된 위반 지점이 없는지 한 번 확인 (결과 0행이어야 함. 숫자는 지금 rules.json 프리셋):
  ```sql
  select s.id, s.code, s.status, s.enter_radius, s.exit_radius, g.road_profile from spots s join groups g on g.id = s.group_id
   where s.exit_radius is not null
     and s.exit_radius <= coalesce(s.enter_radius, case g.road_profile when 'city' then 80 when 'national' then 120 when 'highway' then 250 end);
  ```
- [ ] rules.json을 잠시 옮기면 `npm start`가 이유를 출력하고 시작하지 않는지 (확인 뒤 되돌림)
- [ ] launchd로 API 상시 실행, `curl http://127.0.0.1:8787/api/health` → `{ ok: true }`
- [ ] 관리자 웹 빌드: `admin-web/`에서 `npm install && npm run build` → `admin-web/dist`
- [ ] nginx에 `server/nginx/gps.conf`의 location 세 개 넣고 `nginx -t && nginx -s reload`

## 3. ngrok 도메인으로 관리자 웹 확인

- [ ] 로그인 → 새로 고침해도 로그인 유지(Secure 쿠키), 로그아웃 후 화면 접근 시 로그인으로 감
- [ ] 예제 코스 만들기 → 홍성 7곳 등록(plan.md '예제 코스 데이터' 표, GitHub 서버 저장소 README에도 있음). 일부는 Plus Code 짧은 코드(예: `GH8V+4HG`)로 넣어 좌표가 표와 맞는지
- [ ] 구글 지도 공유 링크(maps.app.goo.gl) 하나로 좌표 넣기, 실패하면 '지도에서 직접 찍어 주세요' 안내
- [ ] 6-2와 5에 같은 묶음(cluster_key) → 반경 겹침 경고가 사라지는지
- [ ] 지점 편집: 지도 클릭·마커 드래그, 진입·이탈 원, 투어 구역 원이 보이는지
- [ ] 사진: 아이폰 HEIC, 회전 정보가 있는 JPEG를 올려 300KB 안팎으로 줄고 방향이 맞는지, `/media` 사진이 화면에 보이는지
- [ ] 지점 공개 → 코스 공개 → `/api/version`의 version이 오르는지, 로그인 없이 `/api/bundle`에 공개 지점만 있는지
- [ ] 코스 순서: 마우스 끌기와 키보드(스페이스, ↑↓), 6-2·5를 떼어 놓으면 저장 버튼이 꺼지는지
- [ ] 순서 저장 뒤 카카오 길찾기 경로선이 그려지는지, needs_check 구간은 주황 점선인지, 강제 재계산
- [ ] 지도 화면: 상태별 색, 마커를 누르면 정보 창 → 지점 편집
- [ ] 지점 하나를 해제 → 변경 이력에서 되돌리기('앱에서 사라집니다'/검사 확인 창)
- [ ] 다시 배포한 뒤 열려 있던 탭에서 안 연 화면으로 가면 '새 버전이 있습니다' 안내

## 4. 백업 (M1 완료 기준)

- [ ] `backup/backup.env` 채우기 (BACKUP_DIR는 맥미니 밖 디스크)
- [ ] `bash backup/backup.sh` 한 번 → BACKUP_DIR/db, BACKUP_DIR/media 확인
- [ ] `bash backup/restore-test.sh` 통과 (행 수·버전 일치, 사진 누락 없음)
- [ ] launchd 백업(매일 03:30)·복원 시험(매달 1일) 등록, 다음 날 백업 파일이 쌓였는지

## 문제가 생기면

화면 이름, 한 일, 보인 오류 메시지(브라우저 콘솔 포함)를 리더 세션에 알려 준다. 좌표나 위치 로그를 붙일 필요는 없다.
