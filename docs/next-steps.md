# 이어서 할 일 (2026-12-25 기준)

다음 세션의 리더와 Husky가 여기서부터 이어 간다. 자세한 결정과 검수 경과는 각 작업 문서에 있다. 상태 요약은 docs/milestones.md.

## 바로 다음 순서

에이전트 쪽: M6 D3 후속과 D4까지 끝났다(2026-12-25). 결정 없이 할 수 있는 코드 일은 남지 않았다.

- 지도 플러그인 결정 뒤: D5 지도 화면 (M3 B4 지도 영역 포함).
- Husky가 시나리오 초안을 확인하면: docs/scenarios/로 옮기고 M3 B6 검수 (B5 자동 대조는 초안 형식으로 구현됨, 초안 7개 통과).
- 실기기 체크리스트에서 문제가 나오면 그 수정.
- 앱 테스트 간헐 실패 해결 (2026-12-25): `app_state_test.dart`의 B7 '코스를 끄면 남은 받기를 멈추고…'가 동시에 시작한 받기의 요청을 기다리지 않고 셌다. 앱 동작은 정한 대로였고 테스트만 고쳤다.

Husky 쪽 (먼저 할수록 막힌 일이 풀리는 순서)

1. M2-A6 실기기 확인과 결정 2건 (백그라운드 구조, 지도 플러그인). 결정에 따라 D5와 M3 B4 지도 영역이 열리고, 권장안이 안 되면 네이티브·헤드리스 부분을 다시 만든다.
2. 판정 시나리오 초안 7개와 기대 결과 형식 확인 (docs/scenarios/draft/, 2026-12-25 에이전트가 만든 초안). M3 B6이 이것을 기다린다.
3. 맥미니 서버 확인 (M1 체크리스트, 응답 압축·보안 헤더).
4. M3·M4·M6 실기기 체크리스트, 맥미니 Xcode 작업, Sentry 설정.
5. M5 현장 주행 (관문 A), 그 뒤 실제 원고·사진 입력 (M6), M7 내부 배포.

자세한 목록은 아래 'Husky가 할 일'.

Android 빌드 확인 (2026-12-25, 클라우드 컨테이너, Flutter 3.50.3): 디버그·릴리스 apk 빌드 성공(릴리스는 arm64, 디버그 키 서명, 카카오 키·서버 주소·DSN 없이). 릴리스 `libapp.so`에 깨우기 기록 키(`debug_wake_log`)와 CSV 내보내기 문자열이 없음을 확인했다. 실기기 설치는 하지 않았다. 클라우드 환경 `gps-tracker-dev`는 `dl.google.com`과 `devrepo.kakao.com`(카카오맵 SDK)을 허용한다. Maven Central이 429를 내면 Gradle init 스크립트로 Google 미러(maven-central.storage-download.googleapis.com)를 쓴다.

## 저장소

- 이 폴더는 2026-12-24에 git 저장소로 만들었고, 원격 `origin`은 https://github.com/stargiveyou/GPS-Tracker-Dev (공개 저장소, main 브랜치)다. 2026-12-24에 첫 커밋 c8eabc9와 인계 문서 커밋 7a72e03을 push했다. 공개 저장소라서 비밀 값(.env, env.json, key.properties, keystore, 실제 키·도메인)은 올리지 않는다.
- 맥미니용 공개 저장소 https://github.com/stargiveyou/GPS-Tracker-Server 는 따로다. 이 폴더에 원격으로 붙이지 않는다. server/, admin-web/, contracts/, 맥미니 체크리스트 두 개만 `node tools/sync-server-repo.mjs <clone 폴더>`로 맞춰 올린다. 마지막 push는 e7b8c95(2026-12-17, M6 D2·D2b). 그 뒤 server/·admin-web/·contracts/는 바뀌지 않았다. push는 Husky가 요청할 때만 한다.
- 그동안 쓰던 GPS-Tracker-Server 사본(예전 세션 scratchpad의 gps-server-repo)은 .git/config가 없어져 쓸 수 없다. 다음에 올릴 때는 새 scratch 폴더에 다시 clone한 뒤 sync 스크립트를 돌리고 `git status`로 확인한다.

## 마일스톤 상태

| 마일스톤 | 상태 | 문서 |
| --- | --- | --- |
| M1 서버·관리 웹 v0 | 코드 완료. 맥미니 설정·백업 복원 확인은 Husky | docs/tasks/macmini-server-checklist.md, M1-W6-checklist.md |
| M2 기술 검증 | 코드 완료. 실기기 확인(A6)과 결정 2건(백그라운드 구조, 지도 플러그인)은 Husky | docs/tasks/M2-*.md |
| M3 기본 앱 | B1~B4·B7 완료·검수 통과. B5 구현, 시나리오 초안 7개 통과. B6은 Husky의 초안 확인 대기 | docs/tasks/M3-basic-app.md |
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
| D3 크래시 리포트 (순수 Dart sentry 10.9.0) | 완료 (후속 4건까지 검수 통과 2026-12-25) |
| D4 위치 로그 내보내기 (좌표 없이 CSV) | 완료 (검수 통과 2026-12-25, apk 빌드 확인). 실기기 미확인 |
| D5 지도 화면 | 지도 플러그인 결정(M2-A6) 대기 |
| D6 ngrok 월 사용량 계산 | 초안 완료 (M6-polish.md 'D6 계산') |
| D7 검수 | D1~D4·D2b 통과. D5는 구현 뒤 |

M6에서 에이전트가 할 코드 일은 D5(지도 플러그인 결정 뒤)뿐이다. 남은 것은 실제 원고·사진 입력(Husky)과 실기기 확인.

## Husky가 할 일 (모아 둠)

1. 맥미니 서버 설정: docs/tasks/macmini-server-checklist.md (6-1 응답 압축, 6-2 보안 헤더 포함). `~/gps`에서 `git pull` 뒤 `server`의 `REQUIRE_PG=1 npm test` (sharp 버전 확인).
2. M2-A6 실기기 확인과 결정 2건: 백그라운드 구조(권장안 유지 여부), 지도 플러그인.
3. M3 체크리스트: M3-B2-checklist.md(B2·B7), M3-B1-checklist.md(B1·B3), M3-B4-checklist.md.
4. M4 체크리스트: M4-checklist.md.
5. M6 체크리스트: M6-checklist.md (1 본문 재생, 2 크래시 리포트, 3 위치 로그 내보내기).
6. 맥미니 Xcode 작업: app/README.md '맥미니 확인 목록' (iOS 빌드, time-sensitive entitlement 연결, flutter_tts·오디오 세션, SpeechAudioSession).
7. Sentry: 계정·프로젝트, 'Prevent Storing of IP Addresses'·Data Scrubber 켜기, DSN은 빌드 명령에만 (app/README.md '크래시 리포트 (M6 D3)').
8. 판정 시나리오 초안 7개와 기대 결과 형식 확인(docs/scenarios/draft/, M3 B6).
9. 실제 코스 원고와 사진 (M6).

## 팀 운영 메모

- 리더(메인 세션), app-dev(app/), web-dev(server/·server-win/·admin-web/), reviewer(읽기만). 정의는 .claude/agents/.
- 두 팀원이 같은 파일을 동시에 고치지 않게, 같은 폴더 작업은 검수가 끝난 뒤 차례로 맡긴다.
- 검수 중에는 대상 코드를 바꾸지 않는다(설계안만 먼저 받는 식으로 기다리는 시간을 쓴다).
- 확인 명령: app/에서 `flutter analyze`, `flutter test`, `flutter build apk --debug` (Flutter는 C:\src\flutter\bin). 서버는 server-win에서 `REQUIRE_PG=1 npm test`.
