import AVFoundation
import CoreLocation
import Flutter
import UIKit
import UserNotifications
import flutter_local_notifications
import flutter_tts
import shared_preferences_foundation

// 이 파일 하나에 iOS 네이티브 코드를 모두 둔다. 새 .swift 파일은 Xcode 프로젝트(project.pbxproj)에 추가해야
// 빌드되는데, 이 PC(Windows)에서는 Xcode로 추가할 수 없어 이미 타깃에 들어 있는 AppDelegate.swift에 넣었다.
// 맥미니에서 Xcode로 파일을 나눠도 된다.
//
// 네이티브는 깨우기와 위치 전달만 한다. 판정, 알림 여부, 구역 계산·이탈 판단은 모두 Dart가 한다.
// NSLog에 좌표를 남기지 않는다.
//
// [주의] 이 PC에서는 iOS를 빌드할 수 없어 이 파일은 컴파일 확인 없이 작성했다. 맥미니에서 처음 빌드할 때 확인한다.
//
// 채널에 넘기는 딕셔너리는 `let x: [String: Any] = [...]`로 타입을 적는다. 값 타입이 섞인 리터럴을 Any/Any? 인자에
// 바로 넘기면 "heterogeneous collection literal could only be inferred to '[String : Any]'" 컴파일 오류가 난다.

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // flutter_local_notifications: 알림 탭·포그라운드 표시를 플러그인이 받도록 앱 델리게이트를 알림 센터 델리게이트로 둔다.
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    // 앱이 강제 종료·정지된 뒤 영역 이벤트로 다시 깨어나면 launchOptions에 .location이 있다.
    // 이때 화면(scene)은 붙지 않으므로, 여기서 CLLocationManager를 다시 만들어야 영역 이벤트를 받는다.
    TourLocationManager.shared.activate(launchedForLocation: launchOptions?[.location] != nil)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    // 알림 액션용 백그라운드 isolate가 플러그인을 쓸 수 있게 (플러그인 README, UIScene 생명주기).
    FlutterLocalNotificationsPlugin.setPluginRegistrantCallback { registry in
      GeneratedPluginRegistrant.register(with: registry)
    }
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "TourLocationChannel") {
      LocationChannel.shared.attach(messenger: registrar.messenger())
    }
    // 설명 본문 재생(M6 D1)의 오디오 채널. 화면 엔진 = 본문 주인 (SpeechAudioSession).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "SpeechAudioSessionBody") {
      SpeechAudioSession.shared.attach(messenger: registrar.messenger(), owner: .body)
    }
  }
}

// MARK: - 채널 이름 (lib/background/channels.dart와 같게)

enum ChannelNames {
  static let location = "com.huskyworks.proximityguide/location"
  static let background = "com.huskyworks.proximityguide/background"
  /// 음성 오디오 채널 (Dart audioFocusChannelName, Android Channels.AUDIO_FOCUS). 두 엔진에 주인을 달리해 붙인다.
  static let audioFocus = "com.huskyworks.proximityguide/audio_focus"
  static let entryLibrary = "package:proximity_guide/background/background_main.dart"
  static let entryBackground = "backgroundMain"
  static let causeGeofenceEnter = "geofence_enter"
  static let causeGeofenceExit = "geofence_exit"
  /// requestTemporaryFullAccuracyAuthorization의 purpose 키 (Info.plist NSLocationTemporaryUsageDescriptionDictionary).
  static let temporaryAccuracyPurposeKey = "TourProximity"
}

// MARK: - 헤드리스 엔진 플러그인 (app/README.md '헤드리스 엔진 플러그인'과 같게 고친다)

/// 헤드리스 엔진에는 GeneratedPluginRegistrant 대신 헤드리스 Dart(background_main.dart)가 실제로 쓰는 플러그인만 붙인다.
/// 화면용 플러그인(카카오맵 플랫폼 뷰, 카카오 SDK, url_launcher 등)이 화면 없는 엔진에서 초기화되지 않게 하려는 것이다.
/// 화면 엔진은 didInitializeImplicitFlutterEngine에서 지금처럼 GeneratedPluginRegistrant를 쓴다.
///
/// - shared_preferences_foundation: LocalStore (SharedPreferencesAsync). 의존하는 objective_c는 FFI라 등록할 것이 없다.
/// - flutter_local_notifications: 지점 알림.
/// - flutter_tts: 음성 안내 (speech.dart FlutterTtsEngine, AVSpeechSynthesizer와 공유 오디오 세션).
///
/// [주의] 헤드리스 Dart가 쓰는 플러그인을 더하면 여기와 Android Channels.kt HeadlessPlugins, README 목록을 함께 고친다.
/// 빠지면 헤드리스 쪽에서만 MissingPluginException이 나고 화면에서는 멀쩡해 보인다.
enum HeadlessPlugins {
  static func register(with registry: FlutterPluginRegistry) {
    if let r = registry.registrar(forPlugin: "SharedPreferencesPlugin") {
      SharedPreferencesPlugin.register(with: r)
    }
    if let r = registry.registrar(forPlugin: "FlutterLocalNotificationsPlugin") {
      FlutterLocalNotificationsPlugin.register(with: r)
    }
    // 음성 안내 (M4 C4). 맥미니에서 빌드로 확인한다.
    if let r = registry.registrar(forPlugin: "FlutterTtsPlugin") {
      FlutterTtsPlugin.register(with: r)
    }
  }
}

// MARK: - 음성 오디오 세션의 주인 (M6 D1)

/// 같은 프로세스의 두 엔진이 공유 오디오 세션(AVAudioSession.sharedInstance)으로 소리를 낸다.
///   - judge: 헤드리스 판정 엔진의 근접 안내 음성 (speech.dart SpeechQueue).
///   - body: 화면 엔진의 설명 본문 재생 (ui/body_reader.dart BodyReader).
/// 두 엔진 모두 같은 이름의 채널(audio_focus)로 request/abandon을 보내고, 붙인 엔진으로 주인을 가른다 (Android
/// SpeechAudioFocus.kt와 같은 약속). 덕킹 자체는 flutter_tts가 세션 카테고리(playback + duckOthers)로 한다.
/// 여기서는 누가 소리를 내도 되는지와, 세션을 언제 내려도 되는지만 정한다:
///   - 근접 안내가 이긴다: judge가 잡을 때 body가 잡고 있으면 body를 먼저 풀고 화면에 onFocusLost("preempted")를 보낸다.
///     judge가 잡고 있는 동안 body의 요청은 거절한다. judge의 요청은 거절하지 않는다.
///   - 세션은 주인이 아무도 없을 때만 내린다 (notifyOthersOnDeactivation: 다른 앱 소리를 되돌린다). 한쪽이 돌려줄 때
///     다른 쪽이 소리를 내는 중이면 내리지 않는다. 본문은 세션을 직접 내리지 않는다 (BodySpeechEngine.stopSpeaking).
///   - 내리기가 실패하면(Busy: 합성기가 아직 소리를 냄) audioSessionRetryDelayS 뒤 한 번만 다시 한다. 그 사이 누가
///     다시 잡았거나 더 새로운 내리기가 있었으면 하지 않는다.
/// 채널 콜백은 메인 스레드로 온다. 좌표는 다루지 않는다.
final class SpeechAudioSession {
  static let shared = SpeechAudioSession()

  enum Owner { case judge, body }

  private(set) var judgeActive = false
  private(set) var bodyActive = false
  private var judgeChannel: FlutterMethodChannel?
  private var bodyChannel: FlutterMethodChannel?
  /// 내리기를 시도할 때마다 1 늘린다. 이전 시도의 다시 시도가 그 뒤 상태를 건드리지 않게 한다.
  private var deactivateSeq = 0
  /// 세션 내리기가 실패했을 때 한 번만 다시 시도하기까지 기다리는 시간(초). 실행 정책 값이다 (판정 상수 아님).
  /// 엔진을 내린 직후 AVSpeechSynthesizer가 아직 소리를 내고 있으면 setActive(false)가 Busy로 실패할 수 있어,
  /// 합성기가 멈출 틈을 짧게 준다.
  let audioSessionRetryDelayS: TimeInterval = 0.5

  private init() {}

  /// [owner] 엔진의 메신저에 채널을 붙인다. 돌려준 채널은 엔진을 내릴 때 [detach]에 넘긴다.
  @discardableResult
  func attach(messenger: FlutterBinaryMessenger, owner: Owner) -> FlutterMethodChannel {
    let ch = FlutterMethodChannel(name: ChannelNames.audioFocus, binaryMessenger: messenger)
    ch.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return result(nil) }
      switch call.method {
      case "request":
        result(self.request(owner))
      case "abandon":
        self.abandon(owner)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    switch owner {
    case .judge: judgeChannel = ch
    case .body: bodyChannel = ch
    }
    return ch
  }

  /// 엔진을 내릴 때. [ch]가 지금 붙어 있는 채널일 때만 뗀다.
  func detach(owner: Owner, channel ch: FlutterMethodChannel?) {
    ch?.setMethodCallHandler(nil)
    switch owner {
    case .judge: if ch == nil || judgeChannel === ch { judgeChannel = nil }
    case .body: if ch == nil || bodyChannel === ch { bodyChannel = nil }
    }
  }

  func request(_ owner: Owner) -> Bool {
    switch owner {
    case .body:
      if judgeActive {
        NSLog("[SpeechAudio] 근접 안내 음성 중이라 본문 재생 거절")
        return false
      }
      bodyActive = true
      return true
    case .judge:
      if bodyActive {
        // 근접 안내가 이긴다: 본문을 먼저 풀고 화면에 알린다 (화면은 읽기를 멈추고 이어 읽지 않는다).
        bodyActive = false
        NSLog("[SpeechAudio] 근접 안내가 본문 재생을 끊음")
        bodyChannel?.invokeMethod("onFocusLost", arguments: "preempted")
      }
      judgeActive = true
      return true
    }
  }

  /// [owner]가 돌려준다. 잡고 있지 않았으면 아무것도 하지 않는다 (끊긴 본문의 늦은 abandon이 근접 안내 세션을 내리지 않게).
  func abandon(_ owner: Owner) {
    switch owner {
    case .judge:
      guard judgeActive else { return }
      judgeActive = false
    case .body:
      guard bodyActive else { return }
      bodyActive = false
    }
    deactivateIfIdle()
  }

  /// 판정 엔진을 내렸다 (stopTracking). 근접 안내 몫을 푼다. 세션 내리기는 TourLocationManager가 한다.
  func judgeEngineStopped() {
    judgeActive = false
  }

  /// 주인이 아무도 없으면 세션을 내린다. 실패하면 한 번만 다시 시도한다.
  func deactivateIfIdle() {
    guard !judgeActive, !bodyActive else { return }
    deactivateSeq += 1
    let seq = deactivateSeq
    do {
      try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    } catch {
      NSLog("[SpeechAudio] 오디오 세션 내리기 실패, 한 번 더 시도: %@", error.localizedDescription)
      DispatchQueue.main.asyncAfter(deadline: .now() + audioSessionRetryDelayS) { [weak self] in
        guard let self = self, self.deactivateSeq == seq, !self.judgeActive, !self.bodyActive else { return }
        do {
          try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
          NSLog("[SpeechAudio] 오디오 세션 내리기 다시 실패: %@", error.localizedDescription)
        }
      }
    }
  }
}

// MARK: - 투어 구역 영역 모니터링 + 백그라운드 위치 + 헤드리스 엔진

/// 투어 구역(CLCircularRegion 하나)을 모니터링하고, 구역 안에 들어오면 표준 위치 갱신을 켜고 헤드리스 Flutter 엔진에
/// 위치를 넘긴다. 영역은 OS가 보관한다(monitoredRegions). 앱 업데이트·강제 종료 뒤에도 남는다고 보지만, 재부팅 뒤 유지는
/// Apple 문서 표현이 불명확해(CLMonitor 문서: "until the device reboots", "only after the user unlocks the device after a reboot")
/// 실기기로 확인한다 (M4 C2). 앱을 켜면 AppState.init이 다시 등록한다. 앱은 구역 좌표를 저장하지 않는다.
final class TourLocationManager: NSObject, CLLocationManagerDelegate {
  static let shared = TourLocationManager()
  static let zoneId = "tour_zone"

  let manager = CLLocationManager()
  private var engine: FlutterEngine?
  private var channel: FlutterMethodChannel?
  private var dartReady = false
  private var pending: [(String, Any?)] = []
  private var tracking = false
  /// 판정 엔진의 음성 오디오 채널 (SpeechAudioSession 주인 judge, M6 D1).
  private var audioChannel: FlutterMethodChannel?
  /// 엔진을 새로 띄울 때마다 1 늘린다. 이전 엔진의 ready 대기 타이머가 새 엔진을 멈추지 않게 한다.
  private var engineGeneration = 0
  /// Dart가 준비되기 전 쌓아 둘 최대 메시지 수.
  private let maxPending = 600
  /// 헤드리스 Dart가 ready를 보내야 하는 시간(초). 판정 상수가 아니라 실행 안전장치라 rules.json에 두지 않는다.
  /// 보통 엔진 시작은 1~3초다. 저사양 기기·콜드 스타트를 넉넉히 보고 30초로 둔다(Android READY_TIMEOUT_MS와 같게).
  /// 지나도 ready가 없으면 Dart 시작 실패로 보고 위치 갱신을 멈춘다(판정 없이 백그라운드 위치만 켜져 배터리를 쓰지 않게).
  private let readyTimeoutS: TimeInterval = 30
  /// 엔진을 내린 뒤 오디오 세션 내리기가 실패했을 때 한 번만 다시 시도하기까지 기다리는 시간(초). SpeechAudioSession과
  /// 같은 값을 쓴다 (실행 정책 값, 판정 상수 아님).
  private var audioSessionRetryDelayS: TimeInterval { SpeechAudioSession.shared.audioSessionRetryDelayS }

  /// 권한 변경을 기다리는 화면 채널 요청들.
  var authorizationWaiters: [() -> Void] = []

  private override init() {
    super.init()
    manager.delegate = self
  }

  /// 앱 시작 때 부른다. 만드는 것만으로 delegate가 붙어 영역 이벤트를 받는다.
  func activate(launchedForLocation: Bool) {
    if launchedForLocation {
      NSLog("[TourLocation] 위치 이벤트로 실행됨")
      // 진입 이벤트가 곧 didDetermineState로 온다. 혹시 놓쳤을 때를 위해 상태를 한 번 더 묻는다.
      if let region = currentRegion { manager.requestState(for: region) }
    }
  }

  var currentRegion: CLRegion? {
    manager.monitoredRegions.first { $0.identifier == Self.zoneId }
  }

  /// 구역 등록. restart면 돌고 있는 위치 갱신을 멈춘다(코스를 바꿨을 때). 실패하면 오류 코드.
  func registerZone(lat: Double, lng: Double, radiusM: Double, restart: Bool) -> String? {
    guard CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else { return "unavailable" }
    if manager.authorizationStatus != .authorizedAlways { return "permission" }
    if restart { stopTracking() }
    if let old = currentRegion { manager.stopMonitoring(for: old) }
    let radius = min(radiusM, manager.maximumRegionMonitoringDistance)
    let region = CLCircularRegion(
      center: CLLocationCoordinate2D(latitude: lat, longitude: lng), radius: radius, identifier: Self.zoneId)
    region.notifyOnEntry = true
    region.notifyOnExit = true
    manager.startMonitoring(for: region)  // 시작되면 didStartMonitoringFor에서 지금 안에 있는지 묻는다.
    NSLog("[TourLocation] 구역 등록 (반경 %ld m)", Int(radius))
    return nil
  }

  func unregisterZone() {
    stopTracking()
    if let old = currentRegion { manager.stopMonitoring(for: old) }
  }

  // MARK: CLLocationManagerDelegate

  func locationManager(_ manager: CLLocationManager, didStartMonitoringFor region: CLRegion) {
    // 이미 구역 안에서 등록했으면 진입 이벤트가 따로 오지 않으므로 상태를 묻는다 (Android INITIAL_TRIGGER_ENTER와 같은 효과).
    manager.requestState(for: region)
  }

  /// 진입·이탈과 requestState 결과가 모두 여기로 온다 (didEnterRegion/didExitRegion 대신 한 곳에서 처리).
  func locationManager(_ manager: CLLocationManager, didDetermineState state: CLRegionState, for region: CLRegion) {
    guard region.identifier == Self.zoneId, let circle = region as? CLCircularRegion else { return }
    switch state {
    case .inside:
      startTracking(cause: ChannelNames.causeGeofenceEnter, zone: circle)
    case .outside:
      guard tracking else { break }
      if dartReady {
        // 멈출지는 Dart가 정한다 (마지막 정확한 위치가 구역 안이면 무시).
        let wake: [String: Any] = ["cause": ChannelNames.causeGeofenceExit, "zone": zoneMap(circle)]
        send("onWake", wake)
      } else {
        // Dart가 아직 준비되지 않았다(시작 중이거나 시작 실패). 판단해 줄 쪽이 없으므로 여기서 멈춘다.
        NSLog("[TourLocation] Dart 준비 전 구역 이탈: 위치 갱신 중지")
        stopTracking()
      }
    default:
      break
    }
  }

  func locationManager(_ manager: CLLocationManager, monitoringDidFailFor region: CLRegion?, withError error: Error) {
    NSLog("[TourLocation] 영역 모니터링 실패: %@", error.localizedDescription)
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    NSLog("[TourLocation] 위치 오류: %@", error.localizedDescription)
  }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    let precise = manager.accuracyAuthorization == .fullAccuracy
    for loc in locations where loc.horizontalAccuracy >= 0 {
      let sample: [String: Any] = [
        "t": loc.timestamp.timeIntervalSince1970,
        "lat": loc.coordinate.latitude,
        "lng": loc.coordinate.longitude,
        "accuracy": loc.horizontalAccuracy,
        "speed": loc.speed >= 0 ? loc.speed as Any : NSNull() as Any,
        "heading": loc.course >= 0 ? loc.course as Any : NSNull() as Any,
        // 정확한 위치가 꺼져 있으면(reducedAccuracy) precise=false. Dart가 판정을 멈추고 '정확한 위치 필요' 알림을 띄운다.
        "precise": precise,
      ]
      send("onLocation", sample)
    }
  }

  func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    let waiters = authorizationWaiters
    authorizationWaiters.removeAll()
    waiters.forEach { $0() }
  }

  // MARK: 위치 갱신과 헤드리스 엔진

  private func startTracking(cause: String, zone: CLCircularRegion) {
    if !tracking {
      tracking = true
      // 기술 보완 3번: 자동차 내비게이션, 자동 일시정지 끔, 최고 정확도.
      manager.activityType = .automotiveNavigation
      manager.pausesLocationUpdatesAutomatically = false
      // Info.plist UIBackgroundModes에 location이 없으면 여기서 예외가 난다.
      manager.allowsBackgroundLocationUpdates = true
      manager.showsBackgroundLocationIndicator = true
      manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
      manager.distanceFilter = kCLDistanceFilterNone
      manager.startUpdatingLocation()
      guard startEngine() else {
        // 엔진이 없으면 판정할 쪽이 없다. 위치만 켜 두지 않는다.
        stopTracking()
        return
      }
      NSLog("[TourLocation] 위치 갱신 시작 (%@)", cause)
    }
    let wake: [String: Any] = ["cause": cause, "zone": zoneMap(zone)]
    send("onWake", wake)
  }

  func stopTracking() {
    guard tracking else { return }
    tracking = false
    manager.stopUpdatingLocation()
    manager.allowsBackgroundLocationUpdates = false
    channel?.setMethodCallHandler(nil)
    channel = nil
    SpeechAudioSession.shared.detach(owner: .judge, channel: audioChannel)
    audioChannel = nil
    engine?.destroyContext()
    engine = nil
    dartReady = false
    pending.removeAll()
    // 엔진이 사라졌으니 근접 안내 몫의 오디오 주인을 푼다 (Dart가 돌려주지 못했어도).
    SpeechAudioSession.shared.judgeEngineStopped()
    deactivateAudioSession(generation: engineGeneration)
    NSLog("[TourLocation] 위치 갱신 중지")
  }

  /// 헤드리스 음성(flutter_tts: playback + duckOthers)을 읽는 중에 네이티브가 엔진을 바로 내리면(코스 끄기
  /// unregisterZone, 코스 바꾸기 registerZone(restart: true), Dart 준비 전 이탈, ready 시간 초과 등) 세션이 켜진 채
  /// 남아 음악·내비 소리가 줄어든 채로 남을 수 있다. flutter_tts 4.2.5 iOS는 엔진이 풀릴 때 세션을 내리지 않고,
  /// Dart FlutterTtsEngine.stop()은 엔진이 먼저 사라지면 불리지 못한다. 그래서 엔진을 내린 뒤 여기서 내린다.
  /// Android는 TourLocationService.onDestroy의 SpeechAudioFocus.release가 같은 일을 한다.
  /// 화면 엔진의 설명 본문 재생(M6 D1, SpeechAudioSession 주인 body)이 소리를 내는 중이면 내리지 않는다 (첫 시도와
  /// 다시 시도 모두). 공유 세션이라 내리면 본문이 끊긴다. 그러면:
  ///   - 구역 이탈·ready 시간 초과처럼 사용자가 하지 않은 멈춤에서는 본문이 끊기지 않고 끝까지 읽힌다.
  ///   - 코스를 끄거나 바꾸면(리더 결정 2026-12-14: 재생도 멈춤) Dart가 켠 코스가 바뀐 것을 보고 본문을 멈춘 뒤
  ///     abandon한다. 그때 주인이 아무도 없으면 SpeechAudioSession이 세션을 내린다.
  ///   - 0.5초 다시 시도 사이에 본문 재생이 새로 시작했으면(request) 다시 시도는 세션을 내리지 않는다.
  ///   - 다음 본문 재생은 Dart가 포커스를 받은 뒤 세션을 다시 올린다 (BodySpeechEngine.activateSession).
  private func deactivateAudioSession(generation: Int) {
    if SpeechAudioSession.shared.bodyActive {
      NSLog("[TourLocation] 설명 본문 재생 중이라 오디오 세션을 내리지 않음")
      return
    }
    do {
      try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    } catch {
      NSLog("[TourLocation] 오디오 세션 내리기 실패, 한 번 더 시도: %@", error.localizedDescription)
      DispatchQueue.main.asyncAfter(deadline: .now() + audioSessionRetryDelayS) { [weak self] in
        // 그 사이 새 투어가 시작됐으면(엔진을 다시 띄움) 새 엔진이 읽는 중일 수 있으니 내리지 않는다.
        guard let self = self, !self.tracking, self.engineGeneration == generation,
          !SpeechAudioSession.shared.bodyActive
        else { return }
        do {
          try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        } catch {
          NSLog("[TourLocation] 오디오 세션 내리기 다시 실패: %@", error.localizedDescription)
        }
      }
    }
  }

  /// 헤드리스 엔진을 띄운다. 실패하면 false (부르는 쪽이 위치 갱신을 멈춘다).
  private func startEngine() -> Bool {
    let e = FlutterEngine(name: "tour_background", project: nil, allowHeadlessExecution: true)
    guard e.run(withEntrypoint: ChannelNames.entryBackground, libraryURI: ChannelNames.entryLibrary) else {
      NSLog("[TourLocation] 헤드리스 엔진 시작 실패")
      return false
    }
    // 헤드리스 isolate에는 판정에 필요한 플러그인(shared_preferences, flutter_local_notifications)만 붙인다.
    HeadlessPlugins.register(with: e)
    // 근접 안내 음성의 오디오 채널 (주인 judge, M6 D1). 화면의 설명 본문과 누가 소리를 낼지 가린다.
    audioChannel = SpeechAudioSession.shared.attach(messenger: e.binaryMessenger, owner: .judge)
    let ch = FlutterMethodChannel(name: ChannelNames.background, binaryMessenger: e.binaryMessenger)
    ch.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return result(nil) }
      switch call.method {
      case "ready":
        result(nil)
        self.dartReady = true
        self.flush()
      case "stopLocationService":
        result(nil)
        // 투어 구역 이탈, 또는 Dart 시작 실패(startBackground). ready 전에도 올 수 있다.
        NSLog("[TourLocation] Dart 요청으로 위치 갱신 중지")
        DispatchQueue.main.async { self.stopTracking() }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    engine = e
    channel = ch
    engineGeneration += 1
    let generation = engineGeneration
    // 위치 갱신이 켜져 있는 동안은 백그라운드에서도 앱이 돌아 이 타이머가 울린다.
    DispatchQueue.main.asyncAfter(deadline: .now() + readyTimeoutS) { [weak self] in
      guard let self = self, self.engineGeneration == generation, self.tracking, !self.dartReady else { return }
      NSLog("[TourLocation] Dart가 %ld초 안에 준비되지 않음: 위치 갱신 중지", Int(self.readyTimeoutS))
      self.stopTracking()
    }
    return true
  }

  private func send(_ method: String, _ args: Any?) {
    guard let ch = channel, dartReady else {
      if pending.count >= maxPending { pending.removeFirst() }
      pending.append((method, args))
      return
    }
    ch.invokeMethod(method, arguments: args)
  }

  private func flush() {
    guard let ch = channel else { return }
    let items = pending
    pending.removeAll()
    for (m, a) in items { ch.invokeMethod(m, arguments: a) }
  }

  private func zoneMap(_ r: CLCircularRegion) -> [String: Any] {
    ["lat": r.center.latitude, "lng": r.center.longitude, "radiusM": r.radius]
  }

  // MARK: 권한 상태 (Dart PermissionInfo.fromMap 형식)

  func permissionStatus() -> [String: Any] {
    let location: String
    switch manager.authorizationStatus {
    case .authorizedAlways: location = "always"
    case .authorizedWhenInUse: location = "whenInUse"
    case .notDetermined: location = "notDetermined"
    default: location = "denied"
    }
    return [
      "location": location,
      "precise": manager.accuracyAuthorization == .fullAccuracy,
      // 위치 서비스가 꺼지면 권한도 denied로 보인다. 그때만 locationServicesEnabled()로 확인한다
      // (메인 스레드에서 부르면 느릴 수 있다는 경고가 있어 꼭 필요할 때만).
      "serviceEnabled": manager.authorizationStatus != .denied || CLLocationManager.locationServicesEnabled(),
    ]
  }
}

// MARK: - 화면 채널 (권한, 구역 등록)

final class LocationChannel: NSObject {
  static let shared = LocationChannel()
  private var channel: FlutterMethodChannel?
  private var oneShot: OneShotLocator?
  private var resignedSinceRequest = false
  /// 진행 중인 권한 요청을 끝내는 함수 (창을 닫고 앱으로 돌아왔는데 권한이 그대로인 경우용).
  private var pendingAuthorizationFinish: (() -> Void)?

  private var tour: TourLocationManager { TourLocationManager.shared }

  func attach(messenger: FlutterBinaryMessenger) {
    let ch = FlutterMethodChannel(name: ChannelNames.location, binaryMessenger: messenger)
    ch.setMethodCallHandler { [weak self] call, result in self?.handle(call, result) }
    channel = ch
    NotificationCenter.default.addObserver(
      self, selector: #selector(willResignActive), name: UIApplication.willResignActiveNotification, object: nil)
    NotificationCenter.default.addObserver(
      self, selector: #selector(didBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)
  }

  @objc private func willResignActive() { resignedSinceRequest = true }

  /// 권한 창을 닫았는데 상태가 바뀌지 않았으면('사용하는 동안 유지' 등) 권한 변경 콜백이 오지 않는다. 돌아오면 끝낸다.
  @objc private func didBecomeActive() {
    guard let finish = pendingAuthorizationFinish else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { finish() }
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "getPermissionStatus":
      result(tour.permissionStatus())
    case "requestWhenInUse":
      requestAuthorization(result) { $0.requestWhenInUseAuthorization() }
    case "requestAlways":
      requestAuthorization(result) { $0.requestAlwaysAuthorization() }
    case "requestPrecise":
      // 임시 정확한 위치 (iOS 14+). 앱이 앞에 있을 때만 창이 뜬다. Info.plist에 purpose 키가 있어야 한다.
      tour.manager.requestTemporaryFullAccuracyAuthorization(
        withPurposeKey: ChannelNames.temporaryAccuracyPurposeKey
      ) { [weak self] _ in
        result(self?.tour.permissionStatus())
      }
    case "openAppSettings":
      if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
      result(nil)
    case "openBatteryOptimizationSettings":
      result(false)  // iOS에는 해당 설정이 없다.
    case "registerZone":
      guard let lat = args["lat"] as? Double, let lng = args["lng"] as? Double, let r = args["radiusM"] as? Double
      else { return result(FlutterError(code: "args", message: "lat, lng, radiusM", details: nil)) }
      let restart = args["restart"] as? Bool ?? false
      if let err = tour.registerZone(lat: lat, lng: lng, radiusM: r, restart: restart) {
        result(FlutterError(code: err, message: err == "permission" ? "always_authorization" : nil, details: nil))
      } else {
        result(nil)
      }
    case "unregisterZone":
      tour.unregisterZone()
      result(nil)
    case "getCurrentPosition":
      #if DEBUG
        // 디버그 빌드 전용: 시험 구역 등록용 지금 위치 한 번. 저장하지 않는다.
        let locator = OneShotLocator { [weak self] loc in
          self?.oneShot = nil
          guard let loc = loc else { return result(nil) }
          let pos: [String: Any] = [
            "lat": loc.coordinate.latitude, "lng": loc.coordinate.longitude, "accuracy": loc.horizontalAccuracy,
          ]
          result(pos)
        }
        oneShot = locator
        locator.start()
      #else
        result(FlutterMethodNotImplemented)
      #endif
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// 권한 요청 뒤 상태를 돌려준다. 묻는 창이 뜨면 결정 뒤 locationManagerDidChangeAuthorization이 온다.
  /// iOS가 창을 띄우지 않으면(이미 한 번 물었음) 아무 콜백도 없으므로, 앱이 앞에 그대로 있으면 잠시 뒤 지금 상태를 돌려준다.
  private func requestAuthorization(_ result: @escaping FlutterResult, _ request: (CLLocationManager) -> Void) {
    var done = false
    let finish: () -> Void = { [weak self] in
      guard !done, let self = self else { return }
      done = true
      self.pendingAuthorizationFinish = nil
      result(self.tour.permissionStatus())
    }
    resignedSinceRequest = false
    pendingAuthorizationFinish = finish
    tour.authorizationWaiters.append(finish)
    request(tour.manager)
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
      guard let self = self else { return }
      if !self.resignedSinceRequest { finish() }  // 창이 뜨지 않았다
    }
  }
}

/// 디버그 화면의 시험 구역 등록에만 쓰는 위치 한 번 받기.
final class OneShotLocator: NSObject, CLLocationManagerDelegate {
  private let manager = CLLocationManager()
  private var completion: ((CLLocation?) -> Void)?

  init(completion: @escaping (CLLocation?) -> Void) {
    self.completion = completion
    super.init()
    manager.delegate = self
    manager.desiredAccuracy = kCLLocationAccuracyBest
  }

  func start() { manager.requestLocation() }

  func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    completion?(locations.last)
    completion = nil
  }

  func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    completion?(nil)
    completion = nil
  }
}
