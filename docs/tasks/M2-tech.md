# M2 기술 검증 작업 (리더가 쪼갬, 2026-12-13)

완료 기준(docs/milestones.md): Android·iOS 실기기에서 화면을 끈 채 네이티브 지오펜스가 앱을 깨우고, 헤드리스 Dart가 위치를 받아 기록함. kakao_map_sdk 지도에 경로선이 그려지고, 카카오내비가 WGS84 목적지로 열림.
산출물: 백그라운드 실행 구조 결정(권장안 유지 또는 대안), 지도 플러그인 사용 여부 결정.
기준 문서: docs/plan.md '근접 판정 로직'(179~246), '경로 안내'(247~331), '앱의 데이터 동기화'(332~352), '배터리, 권한, 개인정보'(493~505), '기술 보완 사항'(660~728), contracts/rules.md, contracts/rules.json, contracts/api.md.

## 개발 환경 (이 PC)

- Flutter 3.50.3 / Dart 3.14.3: `C:\src\flutter` (사용자 PATH에 추가됨)
- JDK 17: `C:\src\jdk-17`, Android SDK: `%LOCALAPPDATA%\Android\Sdk` (command-line tools만, SDK 라이선스는 Husky가 `flutter doctor --android-licenses`로 동의)
- iOS 빌드와 서명: 맥미니

## 공통 규칙

- app/ 만 쓴다. contracts/, docs/ 는 읽기만.
- 판정 숫자는 contracts/rules.json에서만 온다. 앱은 `app/assets/rules.json` 사본을 번들에 넣고, 사본이 원본과 같은지 테스트로 확인한다(다르면 실패). 사본 갱신은 `dart run tool/sync_rules.dart`.
- 판정 로직은 Dart 한 곳(`lib/judge/`)에만 둔다. 네이티브는 깨우기와 위치 전달만 한다.
- 위치·이동 경로를 파일·DB·서버에 남기지 않는다. 검증용 기록은 디버그 빌드에서만, 좌표 없이(시각, 깨운 원인, 정확도, 속도, 시험 구역 중심까지 거리) 남기고 릴리스 빌드에는 들어가지 않게 한다.
- 모든 HTTP 요청에 `ngrok-skip-browser-warning: 1`. 서버 주소·카카오 네이티브 키는 `--dart-define`(또는 `--dart-define-from-file=env.json`, 커밋 금지)로 받는다.

## 작업

| # | 작업 | 담당 | 선행 | 상태 |
| --- | --- | --- | --- | --- |
| A1 | 앱 뼈대: `flutter create`(Android·iOS), 패키지 구조, 환경 값(dart-define), 공통 HTTP 클라이언트(헤더), rules.json 사본과 동기화 도구·일치 테스트, 기본 화면 자리(코스 목록, 코스 상세, 디버그) | app-dev | 없음 | 완료 (A5 통과) |
| A2 | 판정 모듈(순수 Dart): 위치 필터, 신호 끊김, 지점·묶음 상태 전이, 재알림 대기, 주행 판정, 길 안내 목적지 넘기기. 로그 재생 테스트 틀(CSV → 이벤트 목록, docs/scenarios/*.csv가 생기면 자동으로 읽음) | app-dev | A1 | 완료 (A5 통과) |
| A3 | 백그라운드 실행 구조 시험 구현: Android(지오펜스 + 위치 포그라운드 서비스 + BOOT_COMPLETED + 헤드리스 FlutterEngine + 채널), iOS(영역 모니터링 + 백그라운드 위치 + 헤드리스 엔진). 디버그 기록 화면 | app-dev | A1, Android SDK | 완료 (A5 통과, Android 빌드 통과, iOS 미확인) |
| A4 | 지도·내비 검증: kakao_map_sdk로 bundle의 route_legs 경로선, 카카오내비(WGS84) 열기와 카카오맵 URL 스킴 대체 | app-dev | A3 | 완료 (A5 통과) |
| A5 | 검수: 규칙 체크리스트, `flutter analyze`, `flutter test`, Android 디버그 빌드 | reviewer | A2~A4 | 완료 (1차 반려 → 재검수 통과, 2026-12-13) |
| A6 | 실기기 확인(Android·iOS, 화면 꺼짐), 카카오 네이티브 키·디버그 키 해시 등록, 결정 2건 기록 | Husky | A3~A5 | 대기 (체크리스트: M2-A6-checklist.md) |
