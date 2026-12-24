# A6 실기기·맥미니 확인 체크리스트 (Husky)

M2 완료 기준: Android·iOS 실기기에서 화면을 끈 채 네이티브 지오펜스가 앱을 깨우고, 헤드리스 Dart가 위치를 받아 기록함. kakao_map_sdk 지도에 경로선이 그려지고, 카카오내비가 WGS84 목적지로 열림.
끝나면 아래 '결정 2건'을 적고 docs/milestones.md의 M2를 완료로 바꾼다.

깨우기 기록은 디버그 빌드에만 있다. 보는 곳: 앱 디버그 화면 > 깨우기 기록 > '기록 새로 읽기'. 기록에는 좌표가 없고 시각·원인·정확도·속도·구역 중심까지 거리만 있다.
시험 구역(디버그 버튼)은 저장하지 않으므로 재부팅하면 사라진다. 코스를 끈 상태에서 시험한다.

## 0. 준비

- [ ] 카카오 콘솔: 이 프로젝트 전용 앱의 네이티브 앱 키 → `app/env.json`의 `KAKAO_NATIVE_APP_KEY` (커밋 금지). `API_BASE_URL`에는 ngrok 도메인
- [ ] 카카오 콘솔 플랫폼 등록: Android 패키지 `com.huskyworks.proximityguide` + 디버그 키 해시(app/README.md '카카오 키 해시'의 keytool 명령), iOS 번들 ID `com.huskyworks.proximityguide`
- [ ] Android: `flutter run --debug --dart-define-from-file=env.json` (arm 실기기, 에뮬레이터는 지도가 안 뜸)
- [ ] 디버그 화면 '카카오 키 해시 (이 빌드)'가 콘솔에 등록한 값과 같은지

## 1. 맥미니 iOS 빌드

- [ ] `flutter build ios --debug --dart-define-from-file=env.json` 통과 (Swift는 Windows에서 컴파일하지 못했다. 오류가 나면 로그를 리더에게)
- [ ] Xcode Signing & Capabilities: 서명, **Time Sensitive Notifications 추가**, Background Modes에 Location updates·Audio 확인
- [ ] KakaoMapsSDK가 SPM 또는 CocoaPods로 받아지는지

## 2. Android 백그라운드 (화면 끈 채, Android 12·14·15 중 가진 기기)

- [ ] 권한: 위치(앱 사용 중, 정확한 위치) → 알림 → 설정에서 '항상 허용'. 배터리는 처음엔 기본값
- [ ] 디버그 화면 '시험 구역을 지금 위치 근처로 등록' → 몇 초 안에 '근접 안내 중' 고정 알림, 기록에 `geofence_enter`, `location`
- [ ] 화면 끄고 구역 반경의 두 배 이상 멀어짐 → 고정 알림 사라짐, 기록에 `stop_requested`
- [ ] 화면 끈 채 몇 분 뒤 돌아옴 → 화면을 켜지 않았는데 새 `geofence_enter`, 고정 알림 다시 뜸 (수십 초~2·3분 지연은 정상)
- [ ] 최근 앱에서 밀어 종료한 뒤 위 항목 반복 → 같은 결과
- [ ] 실제 코스를 켠 상태로 `adb reboot`, 앱을 열지 않음 → `adb logcat -s BootReceiver ZoneManager`에 구역 등록, 기록에 `boot zone_registered`
- [ ] 투어 중 서비스가 죽었을 때(설정에서 프로세스만 종료, `force-stop`은 지오펜스까지 지우므로 쓰지 않음) 다시 뜨는지 기록
- [ ] 삼성 기기라면 절전 모드·배터리 최적화를 켠 상태에서도 위 항목이 되는지 (M5 체크리스트와 같음)

## 3. 지점 알림 (Android·iOS 공통)

관리자 웹에서 집 근처 시험 지점 2곳 이상인 코스를 만들어 공개 → 앱 동기화 → 코스 켜기.

- [ ] 카카오내비를 앞에 띄우고 10km/h 이상으로 지점을 지남 → 내비 위에 헤드업 알림, 페이지가 저절로 열리지 않음
- [ ] 알림 탭 → 그 지점 페이지. 앱을 밀어 종료한 상태에서 받은 알림을 눌러도 같은 페이지
- [ ] 같은 지점에서 신호 대기하듯 머물러도 알림이 반복되지 않음
- [ ] 정확한 위치를 끔 → 메인 화면 경고, 구역 안에서 '정확한 위치가 필요합니다' 알림
- [ ] '항상 허용'을 거둠 → 메인 화면 '내비를 쓰는 동안 알림이 오지 않습니다'

## 4. iOS 백그라운드 (잠금 화면)

- [ ] 권한: 앱 사용 중(정확한 위치) → 알림 → '항상 허용으로 변경'
- [ ] 시험 구역 등록 → 기록에 `geofence_enter`, `location`, 앱을 내리면 상단 위치 표시
- [ ] 잠근 채 멀어짐 → `stop_requested`, 위치 표시 사라짐
- [ ] 잠근 채 돌아옴 → 새 `geofence_enter` (경계를 100~200m 넘고 몇 분 걸릴 수 있음)
- [ ] 앱을 위로 밀어 종료한 뒤 나갔다 들어옴 → 앱을 켜지 않았는데 `geofence_enter`. iOS 버전을 적는다
- [ ] 집중 모드(시간 민감 알림 허용)에서 지점 알림 배너가 보이는지
- [ ] 정확한 위치를 끄고 '정확한 위치 켜기' → 임시 허용 창에 우리 문구

## 4-1. 검수 수정 뒤 더한 항목 (A5 1차 반려 수정)

- [ ] 콜드 프로세스 깨우기(Android): 앱을 강제 종료 → 시험 구역 등록 → 화면 끈 채 구역 안으로. 깨우기 기록이 남고 `adb logcat | grep -E "MissingPlugin|TourLocationService|JNI"`에 MissingPluginException, 'No SharedPreferencesAsyncApi instance', '헤드리스 판정 시작 실패'가 없는지. 재부팅 뒤 '부팅 재등록 끝: bootDone'
- [ ] 서비스 재생성(START_STICKY): 투어 중 `adb shell am kill com.huskyworks.proximityguide`(force-stop 아님) → logcat '시스템이 서비스를 다시 만듦', 깨우기 기록 원인 `service_restart`. 코스를 끈 상태에서는 곧 `stop_requested:restart_no_course`. Android 12+에서 'ForegroundServiceStartNotAllowedException'이 나오면 그대로 기록 (조용히 멈추는 것이 설계)
- [ ] 엔진 시작 → ready까지 걸린 시간이 30초보다 충분히 짧은지(보통 1~3초), 가장 느린 기기로. iOS는 Console.app '[TourLocation]'
- [ ] iOS 첫 빌드: `import shared_preferences_foundation`이 SPM 구성에서 보이는지, 헤드리스 플러그인 등록 코드가 컴파일되는지, 영역 진입으로 깨어났을 때 알림이 오는지

- [ ] 켠 코스를 관리자 웹에서 해제한 뒤 앱 동기화 → '켠 코스가 더 이상 공개되지 않아 안내를 껐습니다' 안내, 고정 알림·구역 해제
- [ ] sticky 재시작은 Android 11 이하와 12 이상을 나눠 기록 (12 이상은 바로 멈출 수 있음, 해롭지 않음). 구역 밖에서 재시작되면 `restart_outside`로 멈추는지

## 5. 지도와 내비

- [ ] 코스 상세에 카카오맵 타일. '지도 오류'가 뜨면 키 해시·번들 ID 확인
- [ ] 마커에 순서 번호, 처음 화면에 코스 전체
- [ ] 정상 구간은 청록 경로선, needs_check 구간은 회색 직선 (서버 실제 묶음으로 확인)
- [ ] 안내를 켜면 목적지 마커와 그 구간이 주황, 목록에서 다른 지점을 누르면 강조가 옮겨 감
- [ ] 안내 중(백그라운드 서비스가 도는 중)에 앱을 완전히 닫았다 다시 열어도 지도가 뜸
- [ ] 카카오내비 설치 상태: '길 안내'가 그 지점 하나를 목적지로, 자동차, 경유지 없이 엶
- [ ] 카카오내비를 지우고 카카오맵만: 카카오맵 자동차 길찾기가 현재 위치 → 목적지로 열림 (iOS도)
- [ ] 둘 다 없을 때 설치 안내
- [ ] 지점을 지나 목적지가 넘어간 뒤 앱으로 돌아오면 버튼과 지도 강조가 다음 지점으로 바뀜
- [ ] 사진 있는 지점 페이지를 두 번 열었을 때 ngrok 대시보드의 /media 요청이 한 번

## 결정 2건 (M2 산출물)

| 결정 | 선택지 | 결과 | 근거(위 체크 결과) |
| --- | --- | --- | --- |
| 백그라운드 실행 구조 | 권장안 유지(네이티브 깨우기 + 헤드리스 Dart) / 판정까지 네이티브 / 상용 플러그인 | | |
| 지도 플러그인 | kakao_map_sdk 사용 / 카카오맵 네이티브 SDK를 플랫폼 채널로 감싸기 | | |

## 문제가 생기면

단계 번호, 기기·OS 버전, 깨우기 기록 화면(좌표 없음), logcat이나 Xcode 콘솔의 오류 줄을 리더 세션에 알려 준다.
