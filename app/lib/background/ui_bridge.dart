// 화면 엔진 ↔ 헤드리스 판정 엔진 연결 (M3 B1). 두 엔진을 잇는 코드는 이 파일 하나에 모은다.
// (권장안 임시 결정 위의 구현이다. 실기기에서 권장안이 바뀌면 이 파일을 바꾼다.)
//
// 구조 (Android·iOS 같음):
//   네이티브가 같은 앱 프로세스 안에 헤드리스 FlutterEngine을 따로 띄워 판정한다 (Android TourLocationService,
//   iOS TourLocationManager). 화면 엔진(FlutterActivity / 앱 화면)과는 isolate가 다르지만 같은 Dart VM이라
//   IsolateNameServer에 이름을 붙인 포트로 메시지를 주고받는다. 판정 상태를 가진 Judge는 헤드리스 쪽 하나뿐이다.
//   화면 엔진은 판정하지 않고, 넘겨받은 표시를 보여 주기만 한다.
//
// 지점 표시 넘기기 (같은 이벤트로 토스트와 알림이 둘 다 뜨거나 둘 다 안 뜨지 않게):
//   1. 헤드리스: 화면 포트가 없으면 알림. 있으면 offer(id, 지점, 문구, 종류, 센서 속도, 답 포트)를 보내고 기다린다.
//   2. 화면: 앱이 앞(resumed)이면 claim(id, grant 포트), 아니면 decline.
//   3. 헤드리스: claim을 처리하는 순간 offer부터 흐른 시간을 Stopwatch로 직접 잰다. DisplayPolicy.uiHandoffTimeout
//      안이면 grant를 보내고 알림을 띄우지 않는다. 넘었거나 decline이면 알림을 띄운다. grant와 알림 중 하나를
//      헤드리스 isolate 한 곳에서 한 번만 정한다. (Timer는 이벤트 루프가 멈추면 늦게 돌아, claim이 먼저 처리될 수
//      있으므로 Timer만 믿지 않는다. Timer는 claim이 아예 오지 않을 때 기다림을 끝내는 용도다.)
//   4. 화면: grant를 받으면 표시한다. 그 사이 앱이 뒤로 갔으면 화면 쪽이 시스템 알림을 띄운다(UI 알림 객체).
//      grant가 오지 않으면 아무것도 하지 않는다 (헤드리스가 알림을 띄웠다).
//      화면이 grant를 기다리기를 그만둘 때(DisplayPolicy.uiGrantWait)는 포트를 바로 닫지 않고 grant 포트에 'expire'를
//      보낸다. 한 포트의 메시지는 보낸 순서대로 처리되므로, 그때까지 도착한 grant는 화면 isolate가 멈췄다 깨어나도
//      expire보다 먼저 처리된다 (grant를 버려서 둘 다 안 뜨는 일이 없다).
//   왜 둘 다 0이 안 되나: 헤드리스는 offer 뒤 uiHandoffTimeout 안에만 grant를 보낸다. claim은 offer 뒤에 나가고,
//   화면의 expire는 claim 뒤 uiGrantWait(더 길다)가 지나야 나간다. 그래서 보낸 grant는 언제나 expire보다 먼저
//   grant 포트에 들어간다. 헤드리스가 grant를 보내지 않으면 알림을 띄운다.
//   왜 둘 다 1이 안 되나: 알림은 헤드리스가 grant를 보내지 않았을 때만, 또는 grant를 받은 화면이 앞에 없을 때 화면이
//   대신 띄운다. grant는 한 번만 보내고 화면은 첫 grant 하나만 처리한다.
//   못 정하는 경우(화면 엔진이 죽었는데 포트 이름이 남음, 답이 늦음, 헤드리스가 멈춤)는 알림 쪽으로 간다.
//
// 위치: 헤드리스가 받은 위치를 화면 포트로 넘긴다 (카드의 현재 거리용). 화면은 메모리에서만 쓰고 저장하지 않는다.
//   센서 속도도 함께 넘긴다 (M6 D1: 본문 재생 버튼의 주행 판단, isDrivingForDisplay).
// 본문 재생(M6 D1)과 근접 안내: 화면은 offer를 받으면(claim이든 decline이든) 먼저 onOffer를 부르고 답한다. 화면은
//   여기서 읽던 설명 본문을 멈춘다 (새 지점 표시가 이긴다. 토스트·알림·음성 어느 쪽으로 나가든 offer가 먼저 온다).
//   헤드리스는 offer 뒤에 음성을 읽으므로, 화면이 offer를 제때 처리하면 본문은 근접 안내 음성보다 먼저 멈춘다.
//   화면이 늦어(claim이 시간을 넘김) 헤드리스가 먼저 읽기 시작하는 경우는 네이티브 오디오 포커스가 막는다 (speech.dart).
//   새 메시지를 더하지 않고 있는 offer를 다시 쓴다.
// 투어 상태(M3 B4): 헤드리스가 길 안내 목적지나 지점별 마지막 표시 시각을 저장소에 쓴 뒤 'tour'를 보낸다. 화면은 저장소를
//   다시 읽는다 (저장소가 기준. 메시지에는 값을 싣지 않는다). 길 안내 패널이 판정기 목적지를 따라간다.
// 알림 설정(M3 B4): 설정에서 알림을 끄면 화면이 맡지 않은 표시는 시스템 알림 없이 끝난다 (의도한 0건, suppressedCount).
//   그래서 '토스트와 알림 중 정확히 하나' 규칙은 알림이 켜져 있을 때의 규칙이다. 꺼져 있으면 토스트 하나 또는 0건이다.
// 화면 → 헤드리스 요청(M3 B4 후속): 안내 중에는 판정 상태(길 안내 목적지, 지점별 마지막 표시 시각)를 쓰는 쪽을
//   헤드리스 하나로 둔다. 화면은 저장소에 직접 쓰지 않고 헤드리스 포트(headlessPortName)로 요청을 보낸다.
//     setDestination(spotId): 사용자가 고른 목적지. 헤드리스가 판정기에 넣고 저장한다 (사용자 선택이 이긴다).
//     reset: 본 지점 기록 초기화. 헤드리스는 요청을 처리하는 순간까지의 표시 기록을 모두 지운다. 같은 줄의 처리 순서로
//       '요청 전 표시'(지움)와 '요청 뒤 표시'(남김)가 갈린다 (기기 시계를 쓰지 않는다).
//     sync: 헤드리스가 메모리의 목적지·표시 시각을 저장소에 다시 쓴다 (아래 늦은 ack 처리).
//   헤드리스는 요청을 위치 처리와 같은 줄(BackgroundRunner._serial)에서 처리하고 ack를 보낸다.
//   ack가 DisplayPolicy.headlessRequestTimeout 안에 오지 않으면(포트 없음, 헤드리스 멈춤·죽음) 화면이 직접 쓴다.
//   화면의 기다림 끝은 같은 답 포트로 보내는 'expire'라서, 그 전에 도착한 ack는 버리지 않는다 (B1 넘기기와 같은 방법).
//   직접 쓴 뒤에 ack가 오면(헤드리스가 살아 있었다) 화면이 쓴 값이 그 사이 헤드리스가 넘긴 목적지를 되돌렸을 수 있다.
//   그래서 직접 쓰기가 끝난 뒤 'sync'를 보내 헤드리스의 값으로 저장소를 맞춘다.
//   헤드리스는 안내 중 저장소의 목적지를 다시 읽지 않는다 (요청만 반영). 그래서 화면이 직접 쓴 값 때문에 판정기가
//   흔들리지 않고, 헤드리스가 다시 뜨면 저장소(직접 쓴 값 포함)에서 시작한다.
// 디버그 오버레이(M3 B3): 헤드리스가 위치마다 판정기 상태(DebugFrame: 정확도, 속도, 지점별 거리·반경·상태)를 넘긴다.
//   좌표는 담지 않는다. 화면은 오버레이가 꺼져 있으면 버린다. 판정과 반경 계산은 헤드리스(Judge.snapshot)가 한다.
// 이 파일은 기기 저장소를 쓰지 않는다. 메시지는 같은 프로세스 안에서만 오가고 밖으로 나가지 않는다.
import 'dart:async';
import 'dart:isolate';
import 'dart:ui' show IsolateNameServer;

import 'package:flutter/foundation.dart' show debugPrint;

import '../config/display_policy.dart';
import '../judge/judge.dart' show JudgeSnapshot, SpotSnapshot;
import '../judge/models.dart';
import 'notifications.dart';
import 'speech.dart' show SpeechStatus;

/// 화면 엔진이 받는 포트 이름.
const uiPortName = 'com.huskyworks.proximityguide/ui';

/// 헤드리스 엔진이 받는 포트 이름 (화면 → 헤드리스 요청).
const headlessPortName = 'com.huskyworks.proximityguide/headless';

/// 이름 붙인 포트 목록. 앱은 IsolateNameServer, 테스트는 메모리 구현.
abstract class PortDirectory {
  SendPort? lookup(String name);
  bool register(SendPort port, String name);
  bool remove(String name);
}

class IsolatePortDirectory implements PortDirectory {
  const IsolatePortDirectory();
  @override
  SendPort? lookup(String name) => IsolateNameServer.lookupPortByName(name);
  @override
  bool register(SendPort port, String name) => IsolateNameServer.registerPortWithName(port, name);
  @override
  bool remove(String name) => IsolateNameServer.removePortNameMapping(name);
}

class MemoryPortDirectory implements PortDirectory {
  final _ports = <String, SendPort>{};
  @override
  SendPort? lookup(String name) => _ports[name];
  @override
  bool register(SendPort port, String name) {
    if (_ports.containsKey(name)) return false;
    _ports[name] = port;
    return true;
  }

  @override
  bool remove(String name) => _ports.remove(name) != null;
}

/// 화면에 넘기는 지점 표시 하나. 좌표는 담지 않는다.
class SpotOffer {
  const SpotOffer({
    required this.spotIds,
    required this.title,
    required this.body,
    required this.kind,
    this.sensorSpeedMps,
  });

  /// 보여 줄 지점들. 묶음이면 여럿 (판정이 정한 순서: 지금 더 가까운 지점이 먼저).
  final List<String> spotIds;
  String get spotId => spotIds.first;
  final String title;
  final String body;
  final ShowKind kind;

  /// 이 표시를 낸 위치의 센서 속도(m/s). 센서가 속도를 주지 않았으면 null (화면은 주행 중으로 본다).
  final double? sensorSpeedMps;

  Map<String, Object?> toMap() => {
        'spotIds': spotIds,
        'title': title,
        'body': body,
        'kind': kind.name,
        'speed': sensorSpeedMps,
      };

  static SpotOffer? fromMap(Map<Object?, Object?> m) {
    final ids = m['spotIds'], kind = m['kind'], speed = m['speed'];
    if (ids is! List || ids.isEmpty) return null;
    final k = ShowKind.values.where((v) => v.name == kind).firstOrNull;
    if (k == null) return null;
    return SpotOffer(
      spotIds: [for (final i in ids) '$i'],
      title: '${m['title'] ?? ''}',
      body: '${m['body'] ?? ''}',
      kind: k,
      sensorSpeedMps: speed is num ? speed.toDouble() : null,
    );
  }
}

/// 추적 모드. 지금 구조(A3)에는 정밀 추적 한 단계(Android 고정밀 1초, iOS BestForNavigation)와 꺼짐만 있다.
/// 저정밀 단계는 없다.
enum TrackingMode {
  /// 헤드리스가 위치를 받아 판정하는 중 (구역 안, 고정밀).
  high,

  /// 헤드리스가 위치 서비스 중지를 요청했다 (구역 밖. OS 구역 감시만 남는다).
  stopped,
}

/// 헤드리스 → 화면 디버그 오버레이 한 장. 위치 하나를 판정한 직후의 상태. 좌표는 담지 않는다.
class DebugFrame {
  const DebugFrame({
    required this.mode,
    this.accuracyM,
    this.sensorSpeedMps,
    this.skipped,
    this.precise = true,
    this.judge,
    this.speech = SpeechStatus.idle,
  });

  final TrackingMode mode;

  /// 헤드리스의 음성(TTS) 상태 (M4 C4). 한국어 음성이 없거나 엔진이 실패하면 음성 없이 알림만 나간다.
  final SpeechStatus speech;

  /// 마지막 위치의 정확도(m)와 센서 속도(m/s, 없으면 null).
  final double? accuracyM;
  final double? sensorSpeedMps;

  /// 이 위치를 판정에 쓰지 않은 이유 (poorAccuracy면 '신호 약함'). 썼으면 null.
  final SkipReason? skipped;

  /// 정확한 위치였는지 (대략적 위치면 판정을 멈춘다).
  final bool precise;

  /// 판정기 상태. 켠 코스가 없으면 null.
  final JudgeSnapshot? judge;

  Map<String, Object?> toMap() {
    final j = judge;
    return {
      'mode': mode.name,
      'accuracy': accuracyM != null && accuracyM!.isFinite ? accuracyM : null,
      'sensorSpeed': sensorSpeedMps,
      'skipped': skipped?.name,
      'precise': precise,
      'speech': speech.name,
      if (j != null)
        'judge': {
          't': j.t,
          'speed': j.speedMps,
          'accuracyCut': j.accuracyCutM,
          'confirmCount': j.enterConfirmCount,
          'renotifyWait': j.renotifyWaitS,
          'paused': j.precisePaused,
          'spots': [
            for (final s in j.spots)
              {
                'id': s.spotId,
                'cluster': s.clusterKey,
                'distance': s.distanceM,
                'enter': s.enterRadiusM,
                'exit': s.exitRadiusM,
                'state': s.state.name,
                'confirm': s.confirm,
                'cooldown': s.cooldownLeftS,
              },
          ],
        },
    };
  }

  static DebugFrame? fromMap(Map<Object?, Object?> m) {
    double? num_(Object? v) => v is num ? v.toDouble() : null;
    final mode = TrackingMode.values.where((v) => v.name == m['mode']).firstOrNull;
    if (mode == null) return null;
    JudgeSnapshot? judge;
    final j = m['judge'];
    if (j is Map) {
      final spots = <SpotSnapshot>[];
      for (final s in j['spots'] is List ? j['spots'] as List : const []) {
        if (s is! Map) continue;
        final state = ZoneState.values.where((v) => v.name == s['state']).firstOrNull;
        final enter = num_(s['enter']), exit = num_(s['exit']);
        if (state == null || enter == null || exit == null || s['id'] == null) continue;
        spots.add(SpotSnapshot(
          spotId: '${s['id']}',
          clusterKey: s['cluster'] as String?,
          distanceM: num_(s['distance']),
          enterRadiusM: enter,
          exitRadiusM: exit,
          state: state,
          confirm: s['confirm'] is int ? s['confirm'] as int : 0,
          cooldownLeftS: num_(s['cooldown']),
        ));
      }
      judge = JudgeSnapshot(
        t: num_(j['t']),
        speedMps: num_(j['speed']),
        accuracyCutM: num_(j['accuracyCut']) ?? double.nan,
        enterConfirmCount: j['confirmCount'] is int ? j['confirmCount'] as int : 0,
        renotifyWaitS: num_(j['renotifyWait']) ?? double.nan,
        precisePaused: j['paused'] == true,
        spots: spots,
      );
    }
    return DebugFrame(
      mode: mode,
      accuracyM: num_(m['accuracy']),
      sensorSpeedMps: num_(m['sensorSpeed']),
      skipped: SkipReason.values.where((v) => v.name == m['skipped']).firstOrNull,
      precise: m['precise'] != false,
      judge: judge,
      speech: SpeechStatus.values.where((v) => v.name == m['speech']).firstOrNull ?? SpeechStatus.idle,
    );
  }
}

/// 화면이 받은 위치 (카드의 현재 거리 계산용). 메모리에만 있다.
class UiPosition {
  const UiPosition({required this.lat, required this.lng, this.accuracyM, this.speedMps});
  final double lat;
  final double lng;
  final double? accuracyM;

  /// 센서 속도(m/s). 센서가 주지 않았으면 null (본문 재생 버튼은 주행 중으로 본다).
  final double? speedMps;
}

/// 헤드리스 쪽: 지점 표시를 먼저 화면에 넘겨 보고, 화면이 맡지 않으면 [inner](시스템 알림)로 띄운다.
class UiHandoffNotifier implements SpotNotifier {
  UiHandoffNotifier({
    required this.inner,
    this.ports = const IsolatePortDirectory(),
    this.timeout = DisplayPolicy.uiHandoffTimeout,
  });

  final SpotNotifier inner;
  final PortDirectory ports;
  final Duration timeout;
  var _seq = 0;

  /// 화면이 맡지 않았는데 알림 설정이 꺼져 있어 띄우지 않은 표시 수 (의도한 0건. 테스트·디버그용).
  int suppressedCount = 0;

  @override
  Future<void> init() => inner.init();

  @override
  Future<SpotShowResult> showSpot({
    required String spotId,
    required String title,
    required String body,
    required ShowKind kind,
    List<String>? spotIds,
    double? sensorSpeedMps,
    bool notify = true,
    bool vibrate = true,
    String? nextDestination,
  }) async {
    final offer = SpotOffer(
      spotIds: spotIds == null || spotIds.isEmpty ? [spotId] : spotIds,
      title: title,
      body: body,
      kind: kind,
      sensorSpeedMps: sensorSpeedMps,
    );
    // 알림을 꺼도 화면에는 넘긴다 (앱이 앞에 있으면 토스트).
    final h = await handOff(offer);
    final result = SpotShowResult(appForeground: h.foreground);
    if (h.handled) return result;
    if (!notify) {
      suppressedCount++;
      return result;
    }
    await inner.showSpot(
      spotId: spotId,
      title: title,
      body: body,
      kind: kind,
      spotIds: spotIds,
      sensorSpeedMps: sensorSpeedMps,
      vibrate: vibrate,
      nextDestination: nextDestination,
    );
    return result;
  }

  /// 헤드리스가 저장소의 투어 상태(목적지, 마지막 표시 시각)를 바꿨다고 화면에 알린다. 화면이 없으면 버린다. 던지지 않는다.
  void forwardTourChanged() {
    final ui = ports.lookup(uiPortName);
    if (ui == null) return;
    try {
      ui.send(const {'type': 'tour'});
    } on Object {
      // 화면 엔진이 없어졌다. 화면은 앞으로 올 때 저장소를 다시 읽는다.
    }
  }

  /// 정확한 위치 필요 알림은 화면에 넘기지 않는다 (누르면 권한 화면으로 가야 하고, 자주 뜨지 않는다).
  @override
  Future<void> showPreciseRequired() => inner.showPreciseRequired();

  /// 화면이 맡았으면 true (알림을 띄우지 않는다). 던지지 않는다.
  Future<bool> handToUi(SpotOffer offer) async => (await handOff(offer)).handled;

  /// 화면에 넘겨 본다. handled: 화면이 맡았다(알림을 띄우지 않는다). foreground: 화면이 앞에 있다고 답했다(claim).
  /// claim이 늦게 와 맡기지 못한 경우는 handled=false, foreground=false (답이 없는 화면은 뒤에 있는 것으로 본다).
  /// 던지지 않는다.
  Future<({bool handled, bool foreground})> handOff(SpotOffer offer) async {
    final ui = ports.lookup(uiPortName);
    if (ui == null) return (handled: false, foreground: false);
    final id = ++_seq;
    final reply = ReceivePort();
    final elapsed = Stopwatch();
    final decided = Completer<bool>();
    // 결정은 여기 한 곳에서 한 번만: claim이 먼저면 grant(true), 시간·decline이 먼저면 알림(false).
    void decide(bool handled) {
      if (!decided.isCompleted) decided.complete(handled);
    }

    final timer = Timer(timeout, () => decide(false));
    reply.listen((m) {
      if (decided.isCompleted || m is! Map || m['id'] != id) return;
      switch (m['type']) {
        case 'claim':
          final grant = m['grant'];
          // 이벤트 루프가 멈췄다 깨어나 Timer보다 claim을 먼저 처리할 수 있다. 보내기 직전에 시간을 직접 잰다.
          // 재는 것과 보내는 것 사이에 await가 없어 그 사이에 멈추지 않는다.
          if (grant is SendPort && elapsed.elapsed <= timeout) {
            grant.send({'type': 'grant', 'id': id});
            decide(true);
          } else {
            decide(false);
          }
        case 'decline':
          decide(false);
      }
    });
    try {
      elapsed.start();
      ui.send({'type': 'offer', 'id': id, 'reply': reply.sendPort, ...offer.toMap()});
    } on Object {
      decide(false);
    }
    final handled = await decided.future;
    timer.cancel();
    reply.close();
    // 화면은 앞에 있을 때만 claim한다. 맡겼으면 앞에 있었던 것이다.
    return (handled: handled, foreground: handled);
  }

  /// 디버그 오버레이 한 장을 화면에 넘긴다. 화면이 없으면 버린다 (화면은 오버레이가 꺼져 있으면 버린다). 던지지 않는다.
  void forwardDebug(DebugFrame f) {
    final ui = ports.lookup(uiPortName);
    if (ui == null) return;
    try {
      ui.send({'type': 'debug', ...f.toMap()});
    } on Object {
      // 화면 엔진이 없어졌다.
    }
  }

  /// 받은 위치를 화면에 넘긴다 (카드의 현재 거리). 화면이 없으면 버린다. 던지지 않는다.
  void forwardLocation(LocationSample s) {
    final ui = ports.lookup(uiPortName);
    if (ui == null) return;
    try {
      ui.send({
        'type': 'location',
        'lat': s.lat,
        'lng': s.lng,
        'accuracy': s.accuracyM.isFinite ? s.accuracyM : null,
        'speed': s.speedMps,
      });
    } on Object {
      // 화면 엔진이 없어졌다. 다음 위치에서 다시 찾는다.
    }
  }
}

/// 화면 쪽: 헤드리스가 넘긴 지점 표시와 위치를 받는다. 앱 실행 동안 포트를 하나 등록해 둔다.
class UiSpotReceiver {
  UiSpotReceiver({
    required this.isForeground,
    required this.onGranted,
    required this.onPosition,
    this.onDebug,
    this.onTourChanged,
    this.onOffer,
    this.ports = const IsolatePortDirectory(),
    this.grantWait = DisplayPolicy.uiGrantWait,
    this.handoffTimeout = DisplayPolicy.uiHandoffTimeout,
  }) : assert(grantWait > handoffTimeout * 2, 'grant 기다림은 헤드리스 결정 시간보다 넉넉히 길어야 한다');

  /// 지금 앱이 화면 앞에 있는지 (AppLifecycleState.resumed).
  final bool Function() isForeground;

  /// 헤드리스가 이 표시를 화면에 맡겼다 (헤드리스는 알림을 띄우지 않는다). 받는 쪽이 꼭 한 번 보여 준다.
  final void Function(SpotOffer offer) onGranted;
  final void Function(UiPosition position) onPosition;

  /// 디버그 오버레이 한 장 (받는 쪽이 꺼져 있으면 버린다).
  final void Function(DebugFrame frame)? onDebug;

  /// 헤드리스가 저장소의 목적지·표시 시각을 바꿨다. 받는 쪽은 저장소를 다시 읽는다.
  final void Function()? onTourChanged;

  /// 헤드리스가 새 지점 표시를 넘겨 왔다 (claim·decline을 정하기 전, 앞뒤와 상관없이 offer마다 한 번).
  /// 받는 쪽은 설명 본문 재생을 멈춘다 (M6 D1). 던지면 무시하고 답은 그대로 보낸다.
  final void Function(SpotOffer offer)? onOffer;
  final PortDirectory ports;
  final Duration grantWait;

  /// 헤드리스 쪽 결정 시간 (grantWait가 이보다 넉넉히 긴지 확인하는 데만 쓴다).
  final Duration handoffTimeout;
  ReceivePort? _port;

  bool get started => _port != null;

  void start() {
    stop();
    final p = ReceivePort();
    _port = p;
    // 이전 화면 엔진이 죽으며 남긴 이름이 있으면 바꾼다.
    ports.remove(uiPortName);
    ports.register(p.sendPort, uiPortName);
    p.listen(_onMessage);
  }

  void stop() {
    final p = _port;
    if (p == null) return;
    if (ports.lookup(uiPortName) == p.sendPort) ports.remove(uiPortName);
    p.close();
    _port = null;
  }

  void _onMessage(Object? m) {
    if (m is! Map) return;
    switch (m['type']) {
      case 'location':
        final lat = m['lat'], lng = m['lng'], acc = m['accuracy'], speed = m['speed'];
        if (lat is num && lng is num) {
          onPosition(UiPosition(
            lat: lat.toDouble(),
            lng: lng.toDouble(),
            accuracyM: acc is num ? acc.toDouble() : null,
            speedMps: speed is num ? speed.toDouble() : null,
          ));
        }
      case 'tour':
        onTourChanged?.call();
      case 'debug':
        final f = onDebug == null ? null : DebugFrame.fromMap(m);
        if (f != null) onDebug!(f);
      case 'offer':
        final reply = m['reply'], id = m['id'];
        final offer = SpotOffer.fromMap(m);
        if (reply is! SendPort || offer == null) return;
        // 답하기 전에: 화면이 읽던 본문을 멈춘다 (헤드리스는 이 offer 뒤에 음성을 읽는다).
        try {
          onOffer?.call(offer);
        } on Object catch (e) {
          debugPrint('offer 알림 처리 실패: ${e.runtimeType}');
        }
        if (!isForeground()) {
          reply.send({'type': 'decline', 'id': id});
          return;
        }
        final grant = ReceivePort();
        // 기다림을 그만둘 때도 같은 포트로 expire를 보내 줄을 세운다. 그 전에 들어온 grant가 먼저 처리된다.
        final timer = Timer(grantWait, () => grant.sendPort.send(const {'type': 'expire'}));
        grant.listen((g) {
          if (g is! Map) return;
          if (g['type'] == 'grant' && g['id'] == id) {
            timer.cancel();
            grant.close();
            onGranted(offer);
          } else if (g['type'] == 'expire') {
            grant.close();
          }
        });
        reply.send({'type': 'claim', 'id': id, 'grant': grant.sendPort});
    }
  }
}

/// 화면 → 헤드리스 요청 결과.
enum TourRequestResult {
  /// 헤드리스가 저장하고 판정기에 넣었다.
  applied,

  /// 헤드리스가 없거나 답이 늦어 화면이 직접 썼다.
  wroteDirectly,
}

/// 화면 쪽: 안내 중 판정 상태 바꾸기를 헤드리스에 요청한다. 헤드리스가 없거나 답이 없으면 직접 쓴다.
class HeadlessRequester {
  HeadlessRequester({
    this.ports = const IsolatePortDirectory(),
    this.timeout = DisplayPolicy.headlessRequestTimeout,
    this.lateAckWait = DisplayPolicy.headlessLateAckWait,
  });

  final PortDirectory ports;
  final Duration timeout;

  /// 직접 쓴 뒤 늦은 ack를 기다리는 시간 (오면 sync를 보낸다). 지나면 답 포트를 닫는다.
  final Duration lateAckWait;
  var _seq = 0;

  /// 늦은 ack 때문에 sync를 보낸 횟수 (테스트·디버그용).
  int syncsSent = 0;

  /// 직접 쓴 뒤 새로 뜬 헤드리스에 요청을 다시 보낸 횟수 (테스트·디버그용).
  int resends = 0;

  /// 사용자가 고른 길 안내 목적지. [writeDirect]는 헤드리스가 받지 못할 때 화면이 직접 쓰는 함수.
  Future<TourRequestResult> setDestination(String? spotId, {required Future<void> Function() writeDirect}) =>
      _request({'type': 'setDestination', 'spotId': spotId}, writeDirect);

  /// 본 지점 기록 초기화. 헤드리스는 처리하는 순간까지의 표시 기록을 모두 지운다. 직접 쓸 때도 전부 지운다.
  Future<TourRequestResult> resetShown({required Future<void> Function() writeDirect}) =>
      _request(const {'type': 'reset'}, writeDirect);

  Future<TourRequestResult> _request(Map<String, Object?> body, Future<void> Function() writeDirect) async {
    final port = ports.lookup(headlessPortName);
    if (port == null) {
      await writeDirect();
      _resendIfNewHeadless(body, null);
      return TourRequestResult.wroteDirectly;
    }
    final id = ++_seq;
    final reply = ReceivePort();
    final result = Completer<TourRequestResult>();
    var expired = false, acked = false, wrote = false, lateAck = false, closed = false;
    void close() {
      if (closed) return;
      closed = true;
      reply.close();
    }

    void sendSync() {
      syncsSent++;
      try {
        port.send(const {'type': 'sync'});
      } on Object {
        // 헤드리스가 없어졌다. 다시 뜨면 저장소에서 시작한다.
      }
      close();
    }

    // 기다림 끝도 같은 포트로 줄 세운다: 그 전에 도착한 ack가 먼저 처리된다.
    final timer = Timer(timeout, () {
      if (!closed) reply.sendPort.send(const {'type': 'expire'});
    });
    Timer? lateTimer;
    reply.listen((m) async {
      if (m is! Map) return;
      switch (m['type']) {
        case 'ack' when m['id'] == id:
          if (!expired) {
            acked = true;
            timer.cancel();
            close();
            if (m['ok'] == true) {
              result.complete(TourRequestResult.applied);
            } else {
              // 헤드리스가 저장하지 못했다. 화면이 직접 써 본다 (실패하면 부른 쪽이 안내한다).
              try {
                await writeDirect();
                result.complete(TourRequestResult.wroteDirectly);
              } on Object catch (e, st) {
                result.completeError(e, st);
              }
            }
          } else {
            // 직접 쓴 뒤에 온 ack: 헤드리스 값으로 저장소를 맞춘다 (직접 쓰기가 끝난 뒤에).
            lateAck = true;
            lateTimer?.cancel();
            if (wrote) sendSync();
          }
        case 'expire':
          // 기다림이 끝나기 전에 ack가 먼저 왔으면 그것으로 끝났다.
          if (expired || acked) return;
          expired = true;
          try {
            await writeDirect();
          } on Object catch (e, st) {
            close();
            result.completeError(e, st);
            return;
          }
          wrote = true;
          result.complete(TourRequestResult.wroteDirectly);
          _resendIfNewHeadless(body, port);
          if (lateAck) {
            sendSync();
          } else {
            lateTimer = Timer(lateAckWait, close);
          }
      }
    });
    try {
      port.send({...body, 'id': id, 'reply': reply.sendPort});
    } on Object {
      timer.cancel();
      close();
      await writeDirect();
      return TourRequestResult.wroteDirectly;
    }
    return result.future;
  }

  /// 디버그 전용 (M6 D3): 헤드리스에 '시험 오류'를 던지게 한다 (크래시 리포트가 헤드리스 isolate에서도 잡는지 확인).
  /// 헤드리스가 받았다고 답하면 true. 헤드리스가 없거나, 시험을 켜지 않은 빌드(답이 ok: false)거나, [timeout] 안에
  /// 답이 없으면 false. 저장소는 건드리지 않는다.
  Future<bool> sendDebugTestError() async {
    final port = ports.lookup(headlessPortName);
    if (port == null) return false;
    final id = ++_seq;
    final reply = ReceivePort();
    try {
      final ack = reply.firstWhere((m) => m is Map && m['type'] == 'ack' && m['id'] == id).timeout(timeout);
      port.send({'type': 'debugTestError', 'id': id, 'reply': reply.sendPort});
      final m = await ack as Map;
      return m['ok'] == true;
    } on Object {
      return false;
    } finally {
      reply.close();
    }
  }

  /// 직접 쓰는 동안 헤드리스가 새로 떴으면(포트가 생겼거나 바뀌었으면) 같은 요청을 그쪽에도 보낸다 (답은 기다리지 않는다).
  /// 새 헤드리스가 직접 쓴 값보다 먼저 저장소를 읽었을 수 있어서다. 같은 값을 두 번 써도 결과가 같다.
  void _resendIfNewHeadless(Map<String, Object?> body, SendPort? sentTo) {
    final now = ports.lookup(headlessPortName);
    if (now == null || now == sentTo) return;
    resends++;
    try {
      now.send(body);
    } on Object {
      // 그 사이 없어졌다.
    }
  }
}

/// 헤드리스 쪽: 화면 요청을 받아 [handle]로 넘기고 ack를 보낸다. [handle]은 위치 처리와 같은 줄에서 돌아야 한다.
class HeadlessRequestReceiver {
  HeadlessRequestReceiver({
    required this.onSetDestination,
    required this.onReset,
    required this.onSync,
    this.onDebugTestError,
    this.ports = const IsolatePortDirectory(),
  });

  final Future<void> Function(String? spotId) onSetDestination;
  final Future<void> Function() onReset;
  final Future<void> Function() onSync;

  /// 디버그 전용 (M6 D3): 화면의 '시험 오류 보내기'. null이면(릴리스, 시험을 켜지 않은 빌드) ok: false로 답한다.
  final Future<void> Function()? onDebugTestError;
  final PortDirectory ports;
  ReceivePort? _port;

  void start() {
    stop();
    final p = ReceivePort();
    _port = p;
    // 이전 헤드리스 엔진이 남긴 이름이 있으면 바꾼다.
    ports.remove(headlessPortName);
    ports.register(p.sendPort, headlessPortName);
    p.listen(_onMessage);
  }

  void stop() {
    final p = _port;
    if (p == null) return;
    if (ports.lookup(headlessPortName) == p.sendPort) ports.remove(headlessPortName);
    p.close();
    _port = null;
  }

  Future<void> _onMessage(Object? m) async {
    if (m is! Map) return;
    final reply = m['reply'];
    var ok = true;
    try {
      switch (m['type']) {
        case 'setDestination':
          await onSetDestination(m['spotId'] as String?);
        case 'reset':
          await onReset();
        case 'sync':
          await onSync();
        case 'debugTestError':
          final f = onDebugTestError;
          if (f == null) {
            ok = false;
          } else {
            await f();
          }
        default:
          return;
      }
    } on Object {
      ok = false; // 저장 실패. 화면이 직접 써 본다.
    }
    if (reply is SendPort) {
      try {
        reply.send({'type': 'ack', 'id': m['id'], 'ok': ok});
      } on Object {
        // 화면 엔진이 없어졌다.
      }
    }
  }
}

