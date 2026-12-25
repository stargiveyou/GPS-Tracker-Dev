# 모바일 앱

Flutter. 백그라운드에서는 Kotlin/Swift 네이티브 코드가 OS 지오펜스로 앱을 깨우고, 판정은 헤드리스 Dart 하나에서 한다.

- 판정 상수: contracts/rules.md
- 판정 테스트: docs/scenarios/ 의 시나리오를 재생해 기대 결과와 비교
- 동기화: GET /api/version → 바뀌었을 때만 GET /api/bundle, 사진은 캐시. 동기화 중에 코스를 켜면 동기화가 끝난 뒤 새 bundle로 켜고, 새 bundle에 그 코스가 없으면 켜지 않고 화면에 알린다(켠 코스가 빠졌을 때도 끄고 알린다)
- 모든 요청에 `ngrok-skip-browser-warning` 헤더
- 길 안내: 카카오내비 SDK (자동차, WGS84), 없으면 카카오맵 URL 스킴
- iOS 빌드와 서명은 맥미니에서 한다. 카카오 키 해시는 디버그·릴리스·Play 서명 세 가지를 등록한다.

## 개발 방법

### 식별자

| 항목 | 값 | 쓰는 곳 |
| --- | --- | --- |
| 조직 | `com.huskyworks` | flutter create --org |
| Android 패키지(applicationId, namespace) | `com.huskyworks.proximityguide` | 카카오 콘솔 Android 플랫폼 |
| iOS 번들 ID | `com.huskyworks.proximityguide` | 카카오 콘솔 iOS 플랫폼, 맥미니 서명 |
| Dart 패키지 | `proximity_guide` | `import 'package:proximity_guide/...'` |
| 표시 이름 | 근접 안내 | Android label, iOS CFBundleDisplayName |

두 OS의 식별자를 같게 맞췄다 (iOS 번들 ID에는 밑줄을 쓸 수 없어 밑줄 없이). 카카오 콘솔에 등록하기 전이면 바꿔도 된다.

### 최소 버전

- Android minSdk 26 (Android 8.0). 이유:
  - 백그라운드 구조(지오펜스 → 위치 포그라운드 서비스 → 헤드리스 Dart)를 Android 8.0의 백그라운드 실행 제한 기준 한 갈래로만 짠다. 8.0 미만 분기를 따로 두지 않는다.
  - 헤드업 알림은 알림 채널(API 26)의 중요도로 정한다. 26 미만은 알림 우선순위를 따로 다뤄야 한다.
  - Flutter 기본값(24)과 shared_preferences(24)보다 높아 의존성 문제가 없다. A4에서 확인한 카카오 쪽 최소 버전: kakao_map_sdk 1.3.2는 API 23, kakao_flutter_sdk_navi 2.1.0은 API 21이라 26을 그대로 둔다.
  - Android 7.x 이하 기기는 국내 사용 비중이 매우 작아, 지원하지 않아도 내부 테스트와 배포에 지장이 적다고 판단했다.
- iOS 15.0 (Flutter 기본값). 백그라운드 위치·영역 모니터링 확인(A3) 뒤 필요하면 올린다. 카카오맵(KakaoMapsSDK 2.12.19)·카카오 SDK는 iOS 13 이상이라 문제없다.

### 환경 값

서버 주소와 카카오 네이티브 키는 코드에 넣지 않고 `--dart-define-from-file`로 받는다.

```
cp env.example.json env.json      # env.json은 .gitignore에 있다. 커밋하지 않는다.
flutter run --dart-define-from-file=env.json
```

| 키 | 값 |
| --- | --- |
| API_BASE_URL | ngrok 개발 도메인 (예: https://xxxx.ngrok-free.app). /api, /media는 nginx가 나눈다 |
| KAKAO_NATIVE_APP_KEY | 카카오 네이티브 앱 키 (카카오맵 지도, 카카오내비) |
| SENTRY_DSN | 크래시 리포트 DSN (M6 D3). 비우면 수집하지 않는다 (개발 빌드 기본) |
| SENTRY_IN_DEBUG | `true`면 디버그 빌드에서도 보낸다 (연결 시험용). 기본 `false` |
| SENTRY_RELEASE | 선택. 예: `proximity_guide@1.0.0+1`. 비우면 화면 엔진은 앱 버전으로 채우고 헤드리스는 비워 보낸다 |

API_BASE_URL이 없으면 동기화하지 않고 기기에 저장된 bundle만 쓴다. 사진도 받지 않는다.
KAKAO_NATIVE_APP_KEY가 없으면 카카오맵 대신 간략 지도(타일 없음)를 그리고, 길 안내는 카카오맵 URL 스킴으로만 연다.

### 판정 상수

판정 숫자는 `contracts/rules.json`(리더만 수정)에서만 온다. 앱은 그 사본 `assets/rules.json`을 번들에 넣어 읽는다.

```
dart run tool/sync_rules.dart     # 원본이 바뀌면 사본 갱신 (app/ 에서)
```

`test/rules_sync_test.dart`가 사본과 원본이 바이트 단위로 같은지 확인한다. 다르면 테스트가 실패하고 위 명령을 알려 준다.

### 확인

```
flutter pub get
flutter analyze
flutter test
```

### 로그 재생

- `test/replay/scenario_replay_test.dart`가 `docs/scenarios/*.csv`(Husky 작성)를 찾아 판정 모듈에 넣고, 이벤트 표를 출력하며 `build/replay/<이름>.md`로도 남긴다. `docs/scenarios/` 폴더가 없으면 실패하고(경로 오류를 조용히 넘기지 않음), 폴더는 있는데 CSV가 0개면 'Husky 시나리오 없음'으로 건너뛴다.
- `*.expected.md`의 `기대` 블록(표시 시각 범위·지점·종류·거리, 목적지 변경)과 자동으로 대조하고, 적지 않은 표시나 목적지 변경이 있어도 실패한다(M3 B5, `test/replay/expected.dart`). 블록이 없으면 실패한다. 사람이 쓴 문장은 대조하지 않는다. 형식: `docs/scenarios/draft/README.md`.
- `docs/scenarios/draft/`는 Husky가 확인하기 전 초안이다. 같은 방법으로 돌리되 테스트 이름에 '초안'이 붙는다. 정답은 `docs/scenarios/`에 있는 것뿐이다.
- 파일 하나를 재생해 표로 보기:

```
dart run tool/replay.dart <로그.csv> --course test/fixtures/hongseong_bundle.json --course-id course-hongseong
    [--profile city|national|highway] [--destination <지점 번호>] [--course-off] [--all]
```

`--all`은 상태 전이, 위치 제외(정확도 컷, 끊김 뒤), 신호 끊김, 재알림 대기로 보류한 표시까지 보여 준다. 표와 이벤트에는 좌표를 넣지 않는다 (시각, 지점 번호, 종류, 속도, 지점까지 거리만).

### 구조

```
lib/
  main.dart               앱 시작 (환경 값, 저장소, 동기화 연결)
  app_state.dart          화면 상태 (ChangeNotifier + InheritedNotifier)
  config/                 env.dart (dart-define), rules_loader.dart (assets/rules.json)
  data/                   bundle.dart (API 형식 모델), local_store.dart (기기 저장 다섯 가지)
  net/                    api_client.dart (ngrok 헤더, version·bundle), sync_service.dart, media_cache.dart (사진 캐시)
  map/                    코스 지도 (A4)
    course_map_model.dart bundle 코스 → 마커·경로선·진입 원 (순수 Dart)
    course_map.dart       MapCanvas 인터페이스, 그리기 순서·모양, 간략 지도(키 없을 때)
    kakao_course_map.dart kakao_map_sdk를 쓰는 유일한 파일
  nav/                    길 안내 (A4)
    route_guide.dart      카카오내비 → 카카오맵 URL 스킴 → 설치 안내 (포트 뒤, 순수 Dart)
    kakao_navi.dart       Kakao SDK 내비 모듈·url_launcher 구현
  background/             백그라운드 실행 (A3). 헤드리스 Dart 쪽
    background_main.dart  헤드리스 엔진 진입점 backgroundMain(지오펜스 진입), bootMain(부팅·앱 업데이트 재등록), recordWakeMain(디버그: 시작 실패 기록)
    background_runner.dart 저장소 → Judge → 알림·목적지 저장·표시 시각 저장, 투어 구역 이탈 시 중지 요청
    channels.dart         플랫폼 채널 이름과 메시지 형식, 화면 쪽 권한·구역 등록(LocationPlatform)
    tour_zone.dart        투어 구역 계산 (지점 범위 중앙, 가장 먼 지점 + tour_zone_margin_m)
    notifications.dart    flutter_local_notifications (헤드업 채널, iOS time-sensitive, 탭 → 지점 페이지)
    wake_log.dart         깨우기 기록 (디버그 빌드 전용, 좌표 없음)
    wake_log_csv.dart     깨우기 기록 → CSV (M6 D4, 순수 함수)
    speech.dart           음성(TTS): 근접 안내 줄(SpeechQueue), flutter_tts 엔진, 오디오 포커스 채널 (M4, M6 D1)
  crash/                  크래시 리포트 (M6 D3, 순수 Dart Sentry)
    crash_reporting.dart  엔진마다 init, 옵션, 잡히지 않은 오류 훅, 시험 오류
    crash_scrub.dart      좌표 거르기 (beforeSend·beforeBreadcrumb, 순수 함수)
  judge/                  판정 모듈. 순수 Dart, Flutter 의존 없음
    rules.dart            Rules (rules.json → 타입)
    models.dart           입력(LocationSample, JudgeCourse, JudgeSpot)과 이벤트
    judge.dart            Judge(실시간), runJudge(위치 목록 → 이벤트 목록)
    position_filter.dart  정확도 가중 칼만 필터
    geo.dart              하버사인, 평면 근사
    from_bundle.dart      bundle 코스 → JudgeCourse
    replay.dart           CSV 읽기, 재생 표
  ui/                     코스 목록, 코스 상세, 지점 페이지, 권한 화면·경고, 배터리 안내(자리), 디버그
    body_reader.dart      설명 본문 재생 버튼과 재생 상태 (M6 D1)
    wake_log_export.dart  깨우기 기록 CSV를 공유 시트로, 임시 파일 정리 (M6 D4, 디버그 빌드 전용)
    speech_text.dart      마크다운 본문 → 읽을 글, 덩어리 나누기 (M6 D1)
tool/                     sync_rules.dart, replay.dart
test/
  background/             헤드리스 판정·구역 등록 (플랫폼 채널 모킹)
  judge/                  판정 단위 테스트 (합성 위치 열, Husky 시나리오를 대신하지 않음)
  replay/                 docs/scenarios 로그 재생
  net/, data/             동기화·저장소·사진 캐시 (http 모킹)
  map/, nav/              지도 입력 변환·그리기(가짜 MapCanvas, 가짜 지도 위젯), 길 안내(가짜 포트)
  fixtures/               예제 코스 bundle (홍성 7곳, 6-2·5 묶음)
```

### 기기에 저장하는 것

`lib/data/local_store.dart`의 다섯 키뿐이다: bundle 캐시, 지점별 마지막 표시 시각, 길 안내 목적지, 켠 코스 id, 코스를 켠 시각(`active_course_started_at`, epoch ms, Husky 승인 2026-12-13). 진행 기록·이동 경로·위치 로그는 저장하지 않고 서버로 보내지도 않는다. 테스트가 이 밖의 키를 쓰지 않는지 확인한다.

- 코스를 켠 시각: 켜면 지금 시각, 다른 코스로 바꾸면 새 시각, 끄면 지운다. 헤드리스 판정이 `JudgeSetup.sessionStartT`로 받아, 엔진이 다시 떠도 이번 투어에서 이미 표시한 지점(`spot_last_shown >= 켠 시각`)을 길 안내 목적지 후보에서 뺀다. 지난 투어의 표시 시각은 재알림 대기에만 쓰인다.
- 크래시 리포트(M6 D3)는 기기에 남기지 않는다 (순수 Dart SDK, 디스크 캐시 없음, 보내지 못하면 버린다).
- 사진 파일은 이 저장소가 아니라 앱 캐시 폴더(`getApplicationCacheDirectory()/media`)에 둔다. bundle 내용(공개 사진)의 사본이고 위치와 상관없다.

디버그 빌드 예외: 깨우기 기록 `debug_wake_log`(시각, 원인, 정확도, 속도, 구역 중심까지 거리, 판정 이벤트 종류, 지점 이벤트의 지점 번호와 그 지점까지 거리(Husky 승인 2026-12-14), 최근 300개 = `DebugLogPolicy.wakeLogMaxEntries`). 좌표는 없다. `debugWakeLog()`가 `kDebugMode`(컴파일 상수)일 때만 기록 객체를 만들어 릴리스 빌드에는 코드 경로가 없다. 투어 구역 좌표는 저장하지 않는다(OS 지오펜스·영역에만 있고, 필요하면 bundle에서 다시 계산한다).

### 깨우기 기록 CSV 내보내기 (M6 D4, 디버그 빌드 전용)

디버그 화면 '깨우기 기록'의 'CSV로 내보내기'가 공유 시트를 연다. 좌표는 없고 서버로 보내지 않는다. 릴리스 빌드에는 버튼도 기록도 없다(`kDebugMode`).

열 순서: `time,cause,accuracy_m,speed_kmh,zone_distance_m,precise,events,spot_event,spot_codes,spot_distance_m,note`

- 오래된 기록부터. 한 기록에 지점 이벤트가 여럿이면 지점 이벤트마다 한 줄(앞 열과 note는 되풀이), 없으면 지점 열이 빈 한 줄.
- `time`: 기기 현지 시각 ISO 8601, 초까지, UTC 차이 포함 (`2026-12-24T10:05:30+09:00`).
- `accuracy_m`·`speed_kmh`는 소수 1자리, 거리는 정수 m. 모르면 빈 칸. `events`는 `; `로, 묶음의 `spot_codes`는 `/`로 잇는다(거리는 첫 번째 지점까지).
- 이스케이프는 RFC 4180, 줄 끝 CRLF, UTF-8 BOM 있음(한국어 Excel이 글자를 깨지 않게). Excel에서 바로 열면 지점 번호 `6-2`가 날짜로 바뀔 수 있으니 '데이터 > 텍스트/CSV에서'로 가져오고 `spot_codes` 열을 텍스트로 둔다.
- 임시 파일: 앱 임시 폴더 `wake_log_export/`에 만들고 공유가 끝나면 지운다. Android는 share_plus가 `share_plus/`에 사본을 하나 더 만든다. 받는 앱이 늦게 읽을 수 있어 바로 지우지 않고 다음 내보내기, 디버그 화면 열기, 앱 시작(디버그 빌드) 때 지운다.
- 동시 쓰기: 화면과 헤드리스 isolate가 같은 키에 쓰므로 `IsolateNameServer` 이름을 잠금으로 쓴다(`wake_log.dart` 머리 주석). 잠금을 쥔 엔진이 죽으면 1초 뒤 가져오고, 그때만 기록이 겹쳐 하나가 빠질 수 있다.
- `share_plus`는 화면 엔진에서만 쓴다. 헤드리스 등록은 필요 없다.

## 백그라운드 실행 (A3)

깨우기는 네이티브, 판정은 헤드리스 Dart 하나 (docs/plan.md '백그라운드 실행 구조').

| | Android (Kotlin) | iOS (Swift, `ios/Runner/AppDelegate.swift` 한 파일) |
| --- | --- | --- |
| 구역 | GeofencingClient 지오펜스 하나 (`ZoneManager`), INITIAL_TRIGGER_ENTER | CLCircularRegion 하나, 등록 뒤 requestState |
| 깨우기 | `GeofenceReceiver` → 위치 타입 포그라운드 서비스 `TourLocationService` | didDetermineState(.inside) → 표준 위치 갱신 |
| 위치 | FusedLocation 고정밀 1초 | automotiveNavigation, BestForNavigation, 자동 일시정지 끔, 백그라운드 갱신 |
| Dart | 헤드리스 FlutterEngine → `backgroundMain` | 헤드리스 FlutterEngine → `backgroundMain` |
| 정확한 위치 | FINE 권한 여부 → precise | accuracyAuthorization → precise, 임시 정확한 위치 요청 |
| 재부팅·앱 업데이트 | `BootReceiver`(BOOT_COMPLETED, MY_PACKAGE_REPLACED) → `ZoneReregisterJob`(JobScheduler) → 헤드리스 `bootMain`이 구역만 재등록, 일시적 실패는 최대 5번 다시 시도. LOCKED_BOOT_COMPLETED는 받지 않음 | OS가 영역을 보관한다고 보고 코드는 그대로 둠 (Apple 문서 표현이 불명확해 맥미니·실기기 확인 항목). 앱을 켜면 AppState.init이 다시 등록 |
| 강제 종료 | 지오펜스는 남는다. 시스템이 죽인 서비스는 START_STICKY로 다시 만들어진다(아래) | launchOptions .location → 매니저 다시 만듦 |

- 채널: 화면 `com.huskyworks.proximityguide/location`, 헤드리스 `com.huskyworks.proximityguide/background` (형식은 `lib/background/channels.dart`).
- 구역 이탈: Dart가 정한다. 정확한 위치로 구역 안을 한 번 본 뒤 구역 밖이 오면, 또는 OS 이탈 알림이 왔는데 마지막 위치가 안이 아니면 `stopLocationService`.
- 헤드리스 시작 실패: `startBackground`(backgroundMain 본문)가 알림 초기화·판정 상수·저장소 읽기 실패를 잡아 ready 대신 `stopLocationService`를 보낸다. 깨진 `spot_last_shown`은 버리고 빈 값으로 시작한다(bundle 캐시와 같게).
- 네이티브 안전장치 (판정 없이 위치만 도는 상태를 막는다. 판정 상수가 아니라 실행 값이라 rules.json에 두지 않는다):
  - Dart가 30초 안에 ready를 보내지 않으면 스스로 멈춘다 (Android `READY_TIMEOUT_MS`, iOS `readyTimeoutS`).
  - Dart가 준비되기 전에 구역 이탈이 오면 Dart에 넘기지 않고 직접 멈춘다.
- Android START_STICKY: 투어 중 시스템이 프로세스를 죽이면 서비스가 intent 없이 다시 만들어진다. 네이티브는 켠 코스를 읽을 수 없어(DataStore) 헤드리스 Dart를 다시 띄우고 `onWake{cause: service_restart}`만 보낸다. Dart는 켠 코스가 없으면 바로 멈추고, 있으면 코스 구역으로 판단하되 첫 정확한 위치가 구역 밖이면 멈춘다(죽어 있는 동안 구역을 벗어났을 수 있다). Android 12+에서 다시 만들 때 startForeground가 백그라운드 시작 제한에 걸리면 알림으로 알리고 멈추며, 다음 지오펜스 이벤트나 앱 실행 때 다시 시작한다.
- 위치 서비스 시작 실패 (`StartFailure`, 기술 보완 5): 지오펜스 진입에서 시작하기 전에 위치 권한·'항상 허용'·기기 위치를 먼저 확인하고, 안 되면 시작하지 않는다(startForegroundService 뒤 startForeground를 못 부르면 시스템이 앱을 멈추므로). 시작 예외(ForegroundServiceStartNotAllowedException, SecurityException)도 잡는다. 어느 경우든 '안내 상태' 채널 알림으로 알리고 판정 없이 끝낸다. 디버그 빌드는 `recordWakeMain`으로 깨우기 기록에 원인을 남긴다(좌표 없음).

### 헤드리스 엔진 플러그인

헤드리스 엔진(판정 `backgroundMain`, Android 부팅 `bootMain`·디버그 기록 `recordWakeMain`. 엔진은 `HeadlessTask`)은 자동 등록을 끄고 아래 플러그인만 직접 등록한다. 화면용 플러그인(카카오맵 플랫폼 뷰, 카카오 SDK, url_launcher, package_info_plus, path_provider, share_plus)이 화면 없는 엔진에 붙지 않게 하려는 것이다. 화면 엔진은 지금처럼 GeneratedPluginRegistrant를 쓴다.

| 플러그인 | 쓰는 곳 | Android 판정 | Android 부팅 | iOS 판정 |
| --- | --- | --- | --- | --- |
| `shared_preferences` (`shared_preferences_android` / `shared_preferences_foundation`) | LocalStore, 깨우기 기록 | O | O | O |
| `jni` | shared_preferences_android 2.5.x가 JNI로 Kotlin API를 찾는다. JniPlugin이 JNI 클래스 로더를 정한다 | O | O | 해당 없음 |
| `jni_flutter` | 위와 같음 (엔진별 Context) | O | O | 해당 없음 |
| `flutter_local_notifications` | 지점 알림, 정확한 위치 필요 알림 | O | | O |
| `flutter_tts` | 음성 안내 (M4 C4) | O | | O |

- 등록 코드: Android `Channels.kt`의 `HeadlessPlugins` (`FlutterEngine(context, null, false)` 뒤), iOS `AppDelegate.swift`의 `HeadlessPlugins`.
- iOS shared_preferences_foundation이 쓰는 `objective_c`는 FFI라 등록할 것이 없다.
- **주의**: 헤드리스 Dart가 쓰는 플러그인을 더하거나, 위 플러그인을 올렸는데 새 네이티브 의존이 생기면(예: jni) 두 `HeadlessPlugins`와 이 표를 함께 고친다. 빠지면 헤드리스 쪽에서만 MissingPluginException이 나고 화면에서는 멀쩡해 보인다(그때는 `startBackground`가 실패를 잡아 위치 서비스를 멈춘다). `test/background/headless_plugins_test.dart`가 헤드리스 Dart의 import, 두 목록, GeneratedPluginRegistrant, 이 표를 대조한다.
- 헤드리스 쪽은 동기화(네트워크)를 하지 않는다.
- 알림을 누르면 `spot:<id>` payload로 지점 페이지로 간다. 앱이 꺼져 있다가 알림으로 켜져도 같다(`getNotificationAppLaunchDetails`).
- 디버그 화면: 깨우기 기록, '시험 구역을 지금 위치 근처로 등록'(반경 tour_zone_margin_m, 좌표 저장 안 함, 재부팅·앱 재실행 때 코스 구역으로 바뀜).

### 음성 안내 (M4 C4)

- 읽을지: 헤드리스 판정(BackgroundRunner) 한 곳에서 한 표시에 한 번 정한다. `display_rules.dart`의 `shouldSpeakSpot` = 알림 켬 그리고 (앱이 뒤 또는 주행 중). 주행 중은 화면의 카드 자동 열기와 같은 함수 `isDrivingForDisplay` (센서 속도 ≥ rules.json driving_speed_kmh, 모르면 주행 중, 동승자 모드면 주행 아님). 앱이 앞인지는 화면 넘기기에서 화면이 claim했는지로 본다 (답이 없으면 뒤로 본다).
- 무엇을: 지점(묶음은 대표)의 등록 문구(summary). 비어 있으면 지점 이름. 설명 본문은 읽지 않는다. 목적지가 넘어가면 같은 문구 끝에 '다음 목적지는 ○○입니다'.
- 줄: `SpeechQueue`가 차례로 읽고 앞 문구를 끊지 않는다. 상한은 켠 코스 지점 수, 넘치면 새 문구를 버린다. 판정은 기다리지 않는다.
- 엔진: `flutter_tts` (헤드리스 판정 엔진에 직접 등록, `speak(focus: false)`). Android 오디오 포커스는 우리 채널 `SpeechAudioFocus.kt`(`com.huskyworks.proximityguide/audio_focus`, 판정 엔진 = 주인 JUDGE. M6 D1부터 화면 엔진에도 주인 BODY로 붙는다, 아래 '설명 본문 재생')가 AudioFocusRequest(GAIN_TRANSIENT_MAY_DUCK, USAGE_ASSISTANCE_NAVIGATION_GUIDANCE/CONTENT_TYPE_SPEECH)로 잡고 돌려준다. 줄 한 묶음에 한 번 잡고 줄이 빌 때 돌려준다(문장 사이에 내비 소리가 출렁이지 않게). 오류·시간 초과·멈춤에서도 돌려주고, `TourLocationService.onDestroy`가 한 번 더 돌려준다(멱등). 거절되면(통화 중 등) 그 문장은 버리고 깨우기 기록에 `tts_focus_denied`. 읽는 중 포커스를 잃으면(AUDIOFOCUS_LOSS·LOSS_TRANSIENT, 전화 등) 네이티브가 먼저 돌려주고 `onFocusLost`로 알린다. Dart는 지금 문장을 멈추고 남은 줄을 버린다(통화가 끝나도 다시 읽지 않음, 기록 `tts_focus_lost`). LOSS_TRANSIENT_CAN_DUCK은 계속 읽는다. 돌려주는 동안 들어온 문장은 돌려주기가 끝난 뒤 바로 다음 묶음으로 읽는다. TTS 출력도 USAGE_ASSISTANCE_NAVIGATION_GUIDANCE. iOS는 playback·voicePrompt·duckOthers, 끝나면 notifyOthersOnDeactivation. init은 종류만 정하고 세션을 올리지 않는다: 포커스를 잡은 뒤 첫 문구 직전에 `setSharedInstance(true)`(M6 D1 검수 R1·권고 4. 종류를 정하기 전에 올리면 기본 종류로 올라가 음악이 멈추고, init에서 올렸다가 읽지 않고 끝나면 세션이 남는다). 숫자는 `lib/config/speech_policy.dart`.
- 한국어 음성이 없거나 엔진이 실패하면 음성 없이 알림만. 디버그 오버레이에 한 줄, 깨우기 기록에 `tts_noKorean`·`tts_failed`.
- Android 11+: 매니페스트 `<queries>`에 `android.intent.action.TTS_SERVICE`.
- 엔진이 멈췄을 때: 문구 하나가 시간을 넘기거나, 읽기 오류 콜백이 오거나, 플러그인이 읽지 않았다고(0) 답하면 엔진 `stop()`을 부른다 (flutter_tts Android는 끝 신호가 없으면 speaking이 남아 다음 speak가 소리 없이 0으로 끝난다). 헤드리스가 멈출 때(`_requestStop`)도 위치 서비스 중지 요청 전에 `stop()`. iOS는 `stop()` 뒤 세션을 직접 내린다(`setSharedInstance(false)`).
- 엔진 초기화가 failed(noKorean 제외)면 `initRetryDelay` 뒤 처음 오는 문구에서 한 번만 다시 준비한다. 기다리는 동안 온 문구는 버린다.
- 다음 목적지(Android 알림): 본문은 BigTextStyle이라 펼치면 전체가 보이고, 접힌 알림·헤드업에서는 subText(위쪽 줄) `다음: ○○`로 보인다.
- (M6 D1) 헤드리스 `SpeechQueue.stop()`은 읽는 중일 때만 엔진 `stop()`을 부른다. 쉬는 동안 iOS 엔진 `stop()`의 `setSharedInstance(false)`가 화면의 설명 본문을 끊지 않게.

### 설명 본문 재생 (M6 D1)

- 지점 설명 카드(다시 보기에서 연 카드 포함)의 지점마다 '본문 듣기' 버튼 (`lib/ui/body_reader.dart`). 본문만, 마크다운 기호를 뺀 글로 읽는다 (`lib/ui/speech_text.dart`: 제목·강조·목록·인용·코드·표·HTML을 빼고, 링크는 글만, 사진·주소는 읽지 않음). 긴 본문은 `bodyChunkMaxChars`로 나눠 차례로 읽는다.
- 시작: 차가 멈췄을 때만 (`SpotPresenter.bodyDriving`, `isDrivingForDisplay` 그대로, 동승자 모드면 가능). 헤드리스가 넘긴 마지막 위치가 `bodySpeedMaxAge` 안이면 추적 여부와 상관없이 그 센서 속도로 본다 (주행 중 구역을 막 벗어나면 꺼져 있다가 그 시간 뒤 켜진다. 검수 권고 2). 최근 위치가 없을 때: 추적 중이면 모름 = 주행(터널, 구역에 들어간 직후 첫 위치 전), 추적하지 않으면(투어 꺼짐, 투어 구역 밖) 켠다 (리더 결정 2026-12-17: 주행 여부를 알 수 없고 페이지는 손으로 연다. 집에서 다시 보기). '추적 중' = 켠 코스가 있고 헤드리스 요청 포트(`headlessPortName`)가 등록돼 있으며 그 포트가 `AppState.retiredHeadlessPort`가 아님 (헤드리스는 첫 위치 전에 등록하고 구역 이탈·시작 실패 때 지운다. 코스 끄기·바꾸기에서는 네이티브가 엔진을 지워 이름이 남으므로, 화면이 멈추기 직전에 등록돼 있던 포트를 메모리에 기억해 가린다. 이름을 지우지 않아 새 헤드리스의 이름을 지우는 경쟁이 없다. 검수 권고 1). 주행 중에는 버튼을 끄고 '차가 멈추면 들을 수 있어요'. 누르는 순간에도 다시 본다. 위치 메시지(`ui_bridge.dart` 'location')에 센서 속도를 더했다 (메모리에만).
- 멈춤: 사용자, 카드 닫기, 다른 지점 카드 열기, 새 지점 표시(헤드리스 offer를 받는 순간 `UiSpotReceiver.onOffer`, 화면 grant), 앱이 뒤로(resumed가 아님), 켠 코스가 바뀜(끄기·바꾸기), 포커스 잃음(근접 안내가 끊음·통화). 이어 읽지 않는다. 듣는 중 차가 움직이는 것만으로는 멈추지 않는다.
- 근접 안내 우선 (같은 프로세스의 두 엔진): 오디오 포커스 채널(`audio_focus`)을 두 엔진에 붙이고 네이티브가 붙인 엔진으로 주인을 가른다 (Android `SpeechAudioFocus` JUDGE·BODY, iOS `SpeechAudioSession` judge·body). 근접 안내가 잡을 때 본문이 잡고 있으면 먼저 풀고 화면에 `onFocusLost("preempted")`, 근접 안내가 잡고 있는 동안 본문 요청은 거절(버튼에 '다른 음성이 나오는 중'). Android는 주인마다 리스너·요청을 따로 둔다 (그냥 두면 본문 리스너에 LOSS_TRANSIENT_CAN_DUCK이 와 계속 읽힌다). 보통은 offer가 헤드리스 음성보다 먼저 화면에 닿아 본문이 먼저 멈춘다. claim이 늦어(화면 isolate가 멈춤) 헤드리스가 먼저 읽기 시작하면 포커스 선점으로 멈추는데, 화면 isolate가 멈춰 있던 동안은 겹칠 수 있다 (화면의 TTS를 네이티브에서 직접 멈출 길이 없다).
- iOS 세션: 헤드리스도 포커스 채널을 쓴다(M6 전에는 `NoSpeechFocus`). 세션은 주인이 아무도 없을 때만 `SpeechAudioSession`이 내린다. 본문은 세션을 직접 내리지 않고(`stopSpeaking`만), 재생마다 포커스를 받은 뒤 `activateSession`(`setSharedInstance(true)`)으로만 올린다 (init은 종류만 정한다: 준비 중 취소·시간 초과·거절이면 한 번도 올리지 않는다). 본문 엔진은 `autoStopSharedSession(false)`(덩어리 사이에 다른 앱 소리가 출렁이지 않게). `stopTracking`은 본문 재생 중이면 세션을 내리지 않는다(0.5초 다시 시도도). 그래서 구역 이탈·ready 시간 초과로 투어가 멈춰도 본문은 끝까지 읽히고, 코스를 끄거나 바꾸면 Dart가 본문을 멈추고 돌려줄 때 세션이 내려간다.
- 한국어 음성이 없으면 버튼을 끄고 이유, 초기화 실패면 이유와 '다시 시도'. 앱은 그대로. 새 저장 키 없음, 좌표·기록 없음 (`debugPrint`에 멈춘 이유 이름만).
- Android 화면 엔진: `MainActivity.configureFlutterEngine`에서 붙이고 `cleanUpFlutterEngine`에서 떼며 본문 몫만 돌려준다. `TourLocationService.onDestroy`는 근접 안내 몫만 돌려준다.

### 크래시 리포트 (M6 D3, 기술 보완 18)

- 순수 Dart SDK `sentry` 10.9.0 (리더 확정 2026-12-23). 네이티브 SDK가 없어 모든 이벤트가 Dart 거르기를 지나고, 기기에 아무것도 남기지 않는다(디스크 캐시 없음). Android·iOS 네이티브 설정과 pod 변경이 없다.
- 보내는 것: 잡히지 않은 Dart 오류만 (`FlutterError.onError`, `PlatformDispatcher.onError`). catch해 처리하는 오류(카카오내비 실패 등)는 보내지 않는다. 받아들인 한계: Kotlin·Swift 네이티브 크래시, ANR, iOS 앱 멈춤, 오프라인일 때 난 오류(버린다)는 보내지 않는다.
- 엔진마다 따로 init한다: 화면 `main`(role=ui), 헤드리스 판정 `backgroundMain`(role=headless, Android FGS·iOS tour_background), `bootMain`(boot), `recordWakeMain`(wake). 옵션 함수 하나(`configureCrashOptions`)라 거르기가 같다. init은 `CrashPolicy.initTimeout`(2초)을 넘기면 크래시 리포트 없이 시작을 이어 간다(헤드리스 ready 시간 제한은 30초).
- 켜는 조건: `SENTRY_DSN`이 있고, 디버그 빌드면 `SENTRY_IN_DEBUG=true`도 있을 때. 아니면 `Sentry.init`도 오류 훅도 건드리지 않는다.
- 끄는 것: `sendDefaultPii`(IP·hostname), 성능 추적(`tracesSampleRate` 없음), print breadcrumb, client report, 스레드 첨부, SDK 디버그 로그. 화면 캡처·뷰 계층·세션 리플레이·세션 추적·기기 위치는 순수 Dart SDK에 없다. http breadcrumb은 `SentryHttpClient`를 쓰지 않아 생기지 않는다(ngrok URL이 들어가지 않는다).
- 좌표 거르기(`lib/crash/crash_scrub.dart`): 이벤트를 JSON 전체로 만들어 거르고 되돌린다. 지도·내비 URL의 쿼리, 퍼센트 인코딩(%XX)은 3번까지 풀고 거름(이중 인코딩 포함), 소수점 2자리 이상 숫자 쌍(36.52,126.60), lat/lng 키의 값, 홀로 있는 소수(3자리 이상, 절댓값 180 이하), 좌표 키(lat, lng, location, position, ep 등)의 값, 좌표 이름이 아닌 키의 소수 숫자 값(`<num>`), 경로선 쌍, stack frame vars. SDK가 double로 읽는 contexts 필드(device의 battery_level·screen_density·processor_frequency, app의 text_scale)는 문자열로 바꾸면 이벤트가 깨져 그대로 둔다(좌표 아님). 거르다 실패하면 보내지 않는다. 각 엔진의 이벤트에 `role` 태그를 붙인다.
- beforeSend를 지나지 않는 API(Sentry 로그·지표·피드백·트랜잭션·SentryHttpClient·envelope 직접 보내기)는 쓰지 않는다. 테스트가 lib/ 소스를 검사한다. 알려진 남은 형태: 소수점을 쉼표로 쓴 수(36,151511), 정수로 바꾼 좌표(36161611 같은 1e6배 값)는 거르지 않는다(우리 코드는 만들지 않는다).
- 시험: 디버그 빌드 + `SENTRY_IN_DEBUG=true` + DSN일 때만 디버그 화면에 '시험 오류 보내기 (화면)·(헤드리스)'. 헤드리스는 ui_bridge 요청 포트의 디버그 전용 요청(`debugTestError`)으로 던진다. 시험 오류 메시지에는 가짜 좌표(12.345678, 123.456789, 실제 위치 아님)가 들어 있어, Sentry 화면에 이 숫자가 보이면 거르기 실패다.
- Sentry 요청은 sentry.io로 직접 가서 ngrok을 거치지 않는다 (ngrok 헤더·한도와 상관없음).

Husky가 할 일:

1. sentry.io 계정과 프로젝트(플랫폼 Flutter 또는 Dart)를 만든다. 데이터 지역(US/EU)을 고른다.
2. 프로젝트 Settings → Security & Privacy: 'Prevent Storing of IP Addresses' 켬, Data Scrubber·Default Scrubbers 켬, Advanced Data Scrubbing에 `lat`, `lng`, `latitude`, `longitude` 키 지우기 규칙 (앱 거르기가 놓친 경우의 이중 방어).
3. Client Keys에서 DSN을 복사해 `env.json`(커밋하지 않음)에 넣거나 빌드 명령에 넣는다. 저장소·공개 저장소에 올리지 않는다.
4. 빌드 (`--obfuscate`는 처음에는 쓰지 않는다. 쓰면 `--split-debug-info`와 기호 올리기가 따로 필요하다):

```
# Android 릴리스
flutter build appbundle --release --dart-define-from-file=env.json \
  --dart-define=SENTRY_DSN=https://<key>@<org>.ingest.sentry.io/<project> \
  --dart-define=SENTRY_RELEASE=proximity_guide@1.0.0+1
# iOS 릴리스 (맥미니)
flutter build ipa --release --dart-define-from-file=env.json \
  --dart-define=SENTRY_DSN=https://<key>@<org>.ingest.sentry.io/<project> \
  --dart-define=SENTRY_RELEASE=proximity_guide@1.0.0+1
# 연결 시험 (디버그 빌드에서 보내기)
flutter run --dart-define-from-file=env.json --dart-define=SENTRY_DSN=... --dart-define=SENTRY_IN_DEBUG=true
```

### iOS 시간 민감 알림 (기술 보완 10, M4 C5)

코드(`InterruptionLevel.timeSensitive`)와 `ios/Runner/Runner.entitlements`(`com.apple.developer.usernotifications.time-sensitive`)는 준비돼 있다. 이 PC에서 서명·빌드를 확인할 수 없어 Xcode 프로젝트에는 아직 연결하지 않았다. 맥미니에서:

1. Xcode로 `ios/Runner.xcworkspace`를 열고 Runner 타깃 → Build Settings → Code Signing Entitlements에 `Runner/Runner.entitlements`를 넣는다 (Debug, Release, Profile 모두). 먼저 넣어야 다음 단계에서 Xcode가 새 파일을 따로 만들지 않는다.
2. Signing & Capabilities → + Capability → Time Sensitive Notifications. 자동 서명이면 App ID에 반영된다.
3. 실기기로 빌드해 서명 오류가 없는지, 집중 모드에서 주행 중 지점 알림이 보이는지 확인한다. 설정 → 알림 → 근접 안내에 '시간 민감 알림' 스위치가 생긴다.

### 맥미니 확인 목록 (iOS, 이 PC에서 컴파일할 수 없는 Swift)

- `AppDelegate.swift`가 빌드되는지 (`import flutter_tts`, `import AVFoundation`, `HeadlessPlugins`의 FlutterTtsPlugin 등록).
- 헤드리스로 깨웠을 때 음성이 나오고, 다 읽은 뒤 다른 앱 소리가 원래 크기로 돌아오는지.
- 시간 민감 알림 entitlement 연결 (위 절차).
- 음성을 읽는 중 코스를 끄거나(unregisterZone) 바꾸면(registerZone restart) `stopTracking()`이 엔진을 내린 뒤 오디오 세션을 내려(`setActive(false, .notifyOthersOnDeactivation)`, Busy면 `audioSessionRetryDelayS` 뒤 한 번 더) 음악·내비 소리가 줄어든 채로 남지 않는지. 콘솔에 '오디오 세션 내리기' 실패 로그가 뜨는지도 본다.
- (M6 D1) `SpeechAudioSession` 클래스가 빌드되는지: `private(set) var`, `@discardableResult func attach`, `detach(owner:channel:)`의 `===` 비교, `TourLocationManager`의 계산 속성 `audioSessionRetryDelayS`, 여러 줄로 나눈 `guard ... else { return }`.
- (M6 D1) 화면 엔진(`didInitializeImplicitFlutterEngine`)의 `registrar(forPlugin: "SpeechAudioSessionBody")`와 헤드리스 `startEngine`의 `attach(..., owner: .judge)`로 두 엔진 모두 `audio_focus` 채널이 붙는지. 붙지 않으면 Dart가 `MissingPluginException`을 잡고 포커스 없이 읽는다(디버그 기록 `tts_focus_error`가 생긴다).
- (M6 D1) 카드에서 본문을 듣다가 다 읽으면 음악 소리가 원래 크기로 돌아오는지 (본문 엔진은 `autoStopSharedSession(false)`, 돌려줄 때 `SpeechAudioSession.deactivateIfIdle`이 내린다). 덩어리 사이에 음악이 커졌다 작아지지 않는지.
- (M6 D1) 본문을 듣는 중 근접 안내가 뜨면 본문이 멈추고 근접 안내만 들리는지, 근접 안내가 끝난 뒤 음악이 원래 크기로 돌아오는지 (헤드리스 `autoStopSharedSession(true)`). 본문은 이어지지 않는다.
- (M6 D1) 본문을 듣는 중 투어 구역을 벗어나 `stopTracking`이 불리면 본문이 끝까지 읽히는지, 콘솔에 '설명 본문 재생 중이라 오디오 세션을 내리지 않음'이 뜨는지. 다 읽은 뒤 음악 소리가 돌아오는지.
- (M6 D1) 코스를 끈 직후(0.5초 안) 알림으로 카드를 열어 본문을 들어도 `deactivateAudioSession`의 다시 시도가 끊지 않는지 (다시 시도의 guard에 `!SpeechAudioSession.shared.bodyActive`).
- (M6 D1 검수 권고 4) 앱을 완전히 끈 뒤 음악을 틀고 앱을 열어 처음으로 본문을 들을 때, 그리고 헤드리스로 깨운 뒤 처음 근접 안내가 나올 때 음악이 멈추지 않고 작아지기만 하는지 (init이 종류를 먼저 정하고 세션은 읽기 직전에 올린다).
- (M6 D3) `sentry` 패키지를 더한 뒤에도 iOS 빌드가 되는지 (순수 Dart라 pod 변경 없음). `SENTRY_IN_DEBUG=true` 디버그 빌드에서 '시험 오류 보내기 (헤드리스)'가 tour_background 엔진에서도 이벤트를 보내는지 (README '크래시 리포트').
- (M6 D1 검수 R1) 음악을 틀어 둔 채 본문 듣기를 누르고 '준비 중'일 때 바로 다시 눌러 취소하면 음악 소리가 줄어들지 않는지(세션을 올리지 않는다). 한국어 음성을 지운 기기에서 눌러도 음악이 그대로인지.

### 상태 관리

Flutter에 들어 있는 ChangeNotifier 하나(AppState)를 InheritedNotifier로 내려 준다. 화면이 셋이고 공유 상태가 몇 개뿐이라 패키지를 더하지 않았다. 판정은 화면 상태와 상관없이 `lib/judge/`가 하고, 백그라운드 헤드리스 isolate(A3)는 화면 상태를 공유할 수 없어 LocalStore를 직접 읽는다.

## 지도·길 안내 (A4)

### 코스 지도

- 코스 상세 위에 지도를 둔다. 공개 지점 마커(코스 순서 번호, 지금 목적지는 주황), bundle `route_legs` 경로선.
- `status`가 `needs_check`이거나 `path`가 비면 두 지점을 잇는 회색 직선 미리보기 (contracts/api.md).
- 목적지(또는 목적지가 속한 묶음)로 들어가는 구간은 주황 굵은 선. 진입 원은 '진입 원' 스위치로 켠다 (반경 = 지점 enter_radius ?? 코스 프리셋, rules.json).
- 지도는 길 안내 용도만. 사용자 위치·궤적은 그리지도 저장하지도 않는다 (지금 위치 점도 이번에는 넣지 않았다).
- 플러그인 의존은 `lib/map/kakao_course_map.dart` 한 파일에만 있다. 바꾸게 되면 이 파일만 바꾼다.

### 길 안내

- '길 안내: n. 지점 이름' 버튼 (켠 코스이고 목적지가 있을 때). 누르기 직전에 저장소에서 목적지를 다시 읽는다 (헤드리스 판정이 넘겼을 수 있다).
- 카카오내비 설치됨 → Kakao SDK `NaviApi.navigate` (목적지 하나, `CoordType.wgs84`, `VehicleType.first`, 경유지 없음).
- 없으면 → `kakaomap://route?ep={위도},{경도}&by=CAR` (출발지 생략: 카카오맵이 지금 위치에서 출발. 우리 앱은 위치를 넘기지 않는다).
- 둘 다 없으면 → 설치 안내 대화상자, '카카오내비 설치'는 `NaviApi.webNaviInstall`.
- 설정: Android `<queries>` (com.locnall.KimGiSa, net.daum.android.map, kakaonavi-sdk·kakaomap·https 스킴), iOS `LSApplicationQueriesSchemes` (kakaonavi-sdk, kakaomap).
- 카카오 SDK 초기화는 `main.dart`의 `_initKakao()` (화면 쪽에서만, `KAKAO_NATIVE_APP_KEY`). 헤드리스 판정 엔진은 지도·내비를 쓰지 않는다.

### 사진 캐시

- 지점 페이지에서 사진을 처음 볼 때 `/media/<path>`를 한 번 받아 캐시 폴더에 둔다 (`NgrokClient`라 ngrok 헤더가 붙는다).
- 같은 경로는 다시 받지 않는다 (동시 요청도 한 번). 이미지가 아닌 응답(ngrok 경고 HTML 등)은 저장하지 않는다.
- 가정: 서버는 사진을 바꾸면 새 경로로 올린다. 오래된 파일 정리와 미리 받기는 아직 없다.

### 카카오 키 해시 (기술 보완 11번)

카카오 콘솔(이 프로젝트 전용 앱) → 플랫폼에 등록한다.

| 플랫폼 | 등록 값 |
| --- | --- |
| Android 패키지 이름 | `com.huskyworks.proximityguide` |
| Android 키 해시 | 디버그 키, 릴리스 키, Play 앱 서명 키 세 가지 |
| iOS 번들 ID | `com.huskyworks.proximityguide` |

디버그 키 해시 (Windows, Git Bash. 디버그 키 저장소 비밀번호는 `android`):

```
"C:/src/jdk-17/bin/keytool" -exportcert -alias androiddebugkey \
  -keystore "$USERPROFILE/.android/debug.keystore" -storepass android \
  | openssl sha1 -binary | openssl base64
```

openssl이 없으면 SHA1 지문을 Base64로 바꿔도 같다:

```
"C:/src/jdk-17/bin/keytool" -list -v -alias androiddebugkey -keystore "$USERPROFILE/.android/debug.keystore" -storepass android
# 'SHA1: AA:BB:...' 값을 콜론 없이 16진수 → 바이트 → Base64
```

- 확인용: 디버그 화면 '카카오 키 해시 (이 빌드)'가 설치된 빌드의 서명으로 계산한 해시를 보여 준다 (`KakaoMapSdk.instance.hashKey()`). 위 명령 결과와 같아야 한다.
- 릴리스 키: 같은 명령에 릴리스 keystore와 alias. Play 앱 서명 키: Play Console → 앱 무결성 → 앱 서명 키 인증서의 SHA-1을 Base64로.
- 빠지면 그 서명의 빌드에서만 지도가 인증 실패(지도 아래 '지도 오류')하고 내비 연결이 실패한다.

### 지도 플러그인 사용 여부 결정 근거 (A4 조사, 2026-12-13)

| 항목 | kakao_map_sdk 1.3.2 (pub.dev, 비공식) |
| --- | --- |
| 게시자 | yhs.kr (pub.dev 인증 게시자, 개인 개발자 gunyu1019) |
| 라이선스 | BSD-3-Clause |
| 감싸는 SDK | 카카오맵 Android SDK v2 `com.kakao.maps.open:android:2.15.2`, iOS `KakaoMapsSDK` 2.12.19 (CocoaPods·SPM 둘 다) |
| 최소 버전 | Android API 23, iOS 13 (우리 26 / 15) |
| 기능 | Poi(그림·글자 마커), Route(경로선), Polyline/Polygon(CirclePoint로 원), 카메라 fitMapPoints, 키 해시 조회 |
| 유지 | 1.3.2가 최근 게시(조사 시점 2일 전), CHANGELOG 활발, GitHub 별 12·이슈 2 (작은 사용자층) |
| 제약 | x86/x64 에뮬레이터 미지원 (arm 실기기·arm 에뮬레이터만), Android 플랫폼 뷰 |

길 안내: 공식 `kakao_flutter_sdk_navi` 2.1.0 (developers.kakao.com 인증 게시자, Apache-2.0, Android 21+ / iOS 13+, SPM 지원).
