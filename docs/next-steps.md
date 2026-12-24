# 이어서 할 일 (2026-12-24 기준, 같은 날 저장소·다음 순서 갱신)

다음 세션의 리더와 Husky가 여기서부터 이어 간다. 자세한 결정과 검수 경과는 각 작업 문서에 있다. 상태 요약은 docs/milestones.md.

## 바로 다음 순서

에이전트 쪽 (리더가 맡긴다)

1. app-dev: M6 D3 후속 4건과 D4를 이어서 끝낸다 (아래 '멈춘 작업'의 지시 그대로). 먼저 실패 테스트 1건을 고친다.
2. reviewer: D3 후속과 D4를 함께 검수한다. 통과하면 리더가 M6-polish.md와 M6-checklist.md('3. 위치 로그 내보내기')를 고친다.
3. 리더: milestones.md 상태 열을 갱신하고, 바뀐 내용을 GPS-Tracker-Dev에 커밋·push한다.
4. 그 뒤 에이전트가 할 코드 일은 지도 플러그인 결정 뒤 D5뿐이다. 결정 전에는 Husky 체크리스트와 시나리오를 기다린다.

Husky 쪽 (먼저 할수록 막힌 일이 풀리는 순서)

1. M2-A6 실기기 확인과 결정 2건 (백그라운드 구조, 지도 플러그인). 결정에 따라 D5와 M3 B4 지도 영역이 열리고, 권장안이 안 되면 네이티브·헤드리스 부분을 다시 만든다.
2. 판정 시나리오 7개와 기대 결과 형식 (docs/scenarios/, 지금은 README.md만 있음). M3 B5·B6이 이것을 기다린다.
3. 맥미니 서버 확인 (M1 체크리스트, 응답 압축·보안 헤더).
4. M3·M4·M6 실기기 체크리스트, 맥미니 Xcode 작업, Sentry 설정.
5. M5 현장 주행 (관문 A), 그 뒤 실제 원고·사진 입력 (M6), M7 내부 배포.

자세한 목록은 아래 'Husky가 할 일'.

## 저장소

- 이 폴더는 2026-12-24에 git 저장소로 만들었고, 원격 `origin`은 https://github.com/stargiveyou/GPS-Tracker-Dev (공개 저장소, main 브랜치)다. 2026-12-24에 첫 커밋 c8eabc9와 인계 문서 커밋 7a72e03을 push했다. 공개 저장소라서 비밀 값(.env, env.json, key.properties, keystore, 실제 키·도메인)은 올리지 않는다.
- 맥미니용 공개 저장소 https://github.com/stargiveyou/GPS-Tracker-Server 는 따로다. 이 폴더에 원격으로 붙이지 않는다. server/, admin-web/, contracts/, 맥미니 체크리스트 두 개만 `node tools/sync-server-repo.mjs <clone 폴더>`로 맞춰 올린다. 마지막 push는 e7b8c95(2026-12-17, M6 D2·D2b). 그 뒤 server/·admin-web/·contracts/는 바뀌지 않았다. push는 Husky가 요청할 때만 한다.
- 그동안 쓰던 GPS-Tracker-Server 사본(예전 세션 scratchpad의 gps-server-repo)은 .git/config가 없어져 쓸 수 없다. 다음에 올릴 때는 새 scratch 폴더에 다시 clone한 뒤 sync 스크립트를 돌리고 `git status`로 확인한다.

## 마일스톤 상태

| 마일스톤 | 상태 | 문서 |
| --- | --- | --- |
| M1 서버·관리 웹 v0 | 코드 완료. 맥미니 설정·백업 복원 확인은 Husky | docs/tasks/macmini-server-checklist.md, M1-W6-checklist.md |
| M2 기술 검증 | 코드 완료. 실기기 확인(A6)과 결정 2건(백그라운드 구조, 지도 플러그인)은 Husky | docs/tasks/M2-*.md |
| M3 기본 앱 | B1~B4·B7 완료·검수 통과. B5·B6은 Husky 시나리오 대기 | docs/tasks/M3-basic-app.md |
| M4 백그라운드 감지 | C1~C7 검수 통과. 실기기·맥미니 확인만 남음 | docs/tasks/M4-background.md, M4-checklist.md |
| M5 현장 테스트 | 시작 전 (Husky 주행) | |
| M6 완성도 | 원고 없이 되는 코드 진행 중 (아래) | docs/tasks/M6-polish.md, M6-checklist.md |
| M7 내부 배포 | 시작 전 | |

M2~M6 앱 코드는 '권장안(네이티브 깨우기 + 헤드리스 Dart)' 임시 결정 위에서 만들었다. M2 실기기에서 권장안이 안 되면 네이티브·헤드리스 부분을 다시 만든다.

## M6 진행 상황

| 작업 | 상태 |
| --- | --- |
| D1 설명 본문 재생 버튼 | 완료 (재검수 통과 2026-12-23) |
| D2 사진 크기 맞추기 / D2b 응답 압축 | 완료 (검수 통과, 후속까지 리더 확인 2026-12-17, GitHub push 됨) |
| D3 크래시 리포트 (순수 Dart sentry 10.9.0) | 완료 (검수 통과 2026-12-24). **후속 4건 진행 중에 멈춤** |
| D4 위치 로그 내보내기 (좌표 없이 CSV) | **진행 중에 멈춤** |
| D5 지도 화면 | 지도 플러그인 결정(M2-A6) 대기 |
| D6 ngrok 월 사용량 계산 | 초안 완료 (M6-polish.md 'D6 계산') |
| D7 검수 | D3 후속·D4 끝나면 |

### 멈춘 작업 (첫 커밋에 중간 상태로 들어 있음)

app-dev가 D3 후속과 D4를 하다가 세션이 끝났다. 2026-12-24 커밋 직전 상태:

- `flutter analyze`: info 1건 (lib/background/wake_log_csv.dart 75줄 prefer_interpolation_to_compose_strings)
- `flutter test`: +505 ~1 **-1**. 실패 1건은 test/background/background_test.dart '디버그 기록 좌표(lat, lng)가 없다: 정해진 필드만 있고…'. D4에서 깨우기 기록에 지점 번호·거리 필드를 더하는 중이라 기존 필드 목록 테스트와 어긋난 것으로 보인다(좌표를 넣은 것인지 반드시 확인).
  - 2026-12-24 리더 확인(analyze·test 결과는 위와 같음): 실패한 기록은 `{at, cause, acc, spd, dist, precise, ev, sp: [{e: ZoneStateChanged(entering), c: [9], d: 117}]}`이다. 새로 생긴 `sp`(이벤트·지점 번호·거리) 때문에 허용 필드 목록과 어긋난 것이고, lat·lng는 없다. 고칠 때는 허용 목록에 `sp`를 더하는 데서 그치지 말고, `sp` 안에도 좌표처럼 보이는 소수가 없는지 테스트로 막는다.
- D4 중간 파일: lib/config/debug_log_policy.dart, lib/background/wake_log.dart, wake_log_csv.dart, background_runner.dart, lib/ui/wake_log_export.dart
- D3 후속이 어디까지 됐는지는 확인하지 않았다: crash_scrub.dart·crash_scrub_test.dart·crash_reporting_test.dart가 검수 뒤 바뀌었을 수 있다.

**다시 시작할 때:** app-dev에게 아래 지시를 그대로 주고, 먼저 지금 파일 상태를 읽고 이어서 하게 한다.

- D3 후속 (리더 결정, 좌표 관련이라 고침)
  1. 퍼센트 인코딩: 거르기 전에 `%XX`를 한 번 풀어서 거른다(crash_scrub.dart lookbehind `(?<![\d.])` 때문에 `%22126.121212`, `%2036.131311`이 빠져나감). 이중 인코딩도 확인.
  2. JSON 숫자: 좌표 이름이 아닌 키 아래의 소수(정수가 아닌 double, 절댓값 180 이하)도 `<num>`으로. SDK 구조 필드가 깨지지 않는지 왕복 테스트.
  3. 소스 검사 테스트: lib/에 `Sentry.logger`, `Sentry.metrics`, `captureFeedback`, `startTransaction`, `startChild`가 없는지.
  4. 소수 2자리 쌍: 두 수가 쌍으로 붙어 있고 둘 다 범위 안이면 2자리부터 지운다(`36.52,126.60`). 홀로 있는 수는 3자리 기준 유지.
  - reviewer 탐침: scratchpad\probe_d3\d3_envelope_probe_test.dart (scratchpad는 지워질 수 있음)
- D4 (docs/tasks/M6-polish.md 'D4', CLAUDE.md 디버그 예외 2026-12-14 문구)
  - 디버그 빌드 깨우기 기록에 판정 이벤트의 지점 번호(code)와 그 지점까지 거리를 더한다. 좌표는 넣지 않는다.
  - 디버그 화면 'CSV로 내보내기' → 공유 시트. 임시 파일은 공유 뒤 지워 기기에 남지 않게. 헤드리스에 플러그인 등록이 필요한지 확인.
  - CSV 머리 줄·열 순서를 README에 적고, ISO 시각, 이스케이프, UTF-8 BOM 여부를 정한다.
  - 릴리스 빌드에는 버튼·기록 없음(debugWakeLog가 kDebugMode면 null인 구조 유지). 서버로 보내지 않음.
  - 기록 상한(정책 파일에 이름 붙여), isolate 사이 동시 쓰기 영향 보고.
  - 테스트: CSV 만들기(이스케이프, 빈 기록, 좌표 없음 덮개 정규식), 릴리스 게이트, 지점 번호·거리, 버튼 위젯, 되돌리기 확인.
- 끝나면 reviewer에게 D3 후속과 D4를 함께 검수 → 통과하면 M6-polish.md 갱신, M6-checklist.md에 '3. 위치 로그 내보내기' 장 추가.

그 뒤 M6에서 에이전트가 할 코드 일은 D5(지도 플러그인 결정 뒤)뿐이다. 남은 것은 실제 원고·사진 입력(Husky)과 실기기 확인.

## Husky가 할 일 (모아 둠)

1. 맥미니 서버 설정: docs/tasks/macmini-server-checklist.md (6-1 응답 압축, 6-2 보안 헤더 포함). `~/gps`에서 `git pull` 뒤 `server`의 `REQUIRE_PG=1 npm test` (sharp 버전 확인).
2. M2-A6 실기기 확인과 결정 2건: 백그라운드 구조(권장안 유지 여부), 지도 플러그인.
3. M3 체크리스트: M3-B2-checklist.md(B2·B7), M3-B1-checklist.md(B1·B3), M3-B4-checklist.md.
4. M4 체크리스트: M4-checklist.md.
5. M6 체크리스트: M6-checklist.md (1 본문 재생, 2 크래시 리포트).
6. 맥미니 Xcode 작업: app/README.md '맥미니 확인 목록' (iOS 빌드, time-sensitive entitlement 연결, flutter_tts·오디오 세션, SpeechAudioSession).
7. Sentry: 계정·프로젝트, 'Prevent Storing of IP Addresses'·Data Scrubber 켜기, DSN은 빌드 명령에만 (app/README.md '크래시 리포트 (M6 D3)').
8. 판정 시나리오 7개와 기대 결과 형식(docs/scenarios/, M3 B5·B6).
9. 실제 코스 원고와 사진 (M6).

## 팀 운영 메모

- 리더(메인 세션), app-dev(app/), web-dev(server/·server-win/·admin-web/), reviewer(읽기만). 정의는 .claude/agents/.
- 두 팀원이 같은 파일을 동시에 고치지 않게, 같은 폴더 작업은 검수가 끝난 뒤 차례로 맡긴다.
- 검수 중에는 대상 코드를 바꾸지 않는다(설계안만 먼저 받는 식으로 기다리는 시간을 쓴다).
- 확인 명령: app/에서 `flutter analyze`, `flutter test`, `flutter build apk --debug` (Flutter는 C:\src\flutter\bin). 서버는 server-win에서 `REQUIRE_PG=1 npm test`.
