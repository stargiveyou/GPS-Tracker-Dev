// 깨우기 기록 (M2 검증용, 디버그 빌드에서만).
//
// 남기는 것: 시각, 깨운 원인, 정확도, 속도, 투어(시험) 구역 중심까지 거리(m), Judge 이벤트 종류,
// 지점 이벤트(SpotShown·ZoneStateChanged·ShowSuppressed)의 지점 번호(code)와 그 지점까지 거리(m, M6 D4, CLAUDE.md
// 2026-12-14 Husky 승인: 반경 조정 분석용). 좌표(lat, lng)는 넣지 않는다. 항목 타입에 좌표 필드 자체가 없다.
// 디버그 화면에서 CSV로 공유 시트에 내보낼 수 있다 (wake_log_csv.dart, ui/wake_log_export.dart). 서버로 보내지 않는다.
//
// 릴리스 빌드: 기록 객체는 debugWakeLog()로만 만들고, 이 함수는 kDebugMode가 false면 null을 돌려준다.
// kDebugMode는 컴파일 상수라 릴리스에서는 WakeLog를 만드는 코드가 트리 셰이킹으로 빠진다.
// 부르는 쪽은 모두 wakeLog?.add(...) 형태다.
//
// 저장: 화면 isolate와 헤드리스 isolate가 함께 봐야 해서 메모리로는 안 된다. 디버그 전용 키 하나
// (debugKey)를 쓰고 최근 DebugLogPolicy.wakeLogMaxEntries개만 남긴다. LocalStore가 정한 키(allowedKeys)에 들지 않는
// 디버그 예외다.
//
// 동시 쓰기 (M4에서 '기록만'으로 남긴 문제, M6 D4에서 고침): 읽고-더하고-쓰기 사이에 다른 엔진(헤드리스 판정, 부팅
// 재등록, 깨우기 기록, 화면의 지우기)이 끼면 한쪽 기록이 사라진다. 같은 프로세스의 isolate들이 함께 보는
// IsolateNameServer 이름(lockName)을 잠금으로 쓴다: 이름 등록은 원자적이라 먼저 등록한 쪽만 쓴다. 엔진이 잠금을 쥔 채
// 지워지면 이름이 남으므로, DebugLogPolicy.wakeLogLockTimeout을 넘겨 기다리면 남은 잠금으로 보고 가져온다 (그때만
// 겹칠 수 있다).
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../config/debug_log_policy.dart';
import '../data/local_store.dart';
import 'channels.dart';
import 'ui_bridge.dart' show IsolatePortDirectory, PortDirectory;

/// 지점 이벤트 하나 (M6 D4). 좌표 없음.
class WakeSpotEvent {
  const WakeSpotEvent({required this.event, required this.codes, this.distanceM});

  /// 이벤트 이름 (예: SpotShown(toast), ZoneStateChanged(inside), ShowSuppressed).
  final String event;

  /// 지점 번호 (묶음이면 묶음 전체, 첫 번째가 거리를 잰 지점). 모르는 지점은 '?'.
  final List<String> codes;

  /// 첫 번째 지점까지 거리(m, 필터 위치 기준). ShowSuppressed처럼 거리가 없는 이벤트는 null.
  final double? distanceM;

  Map<String, Object?> toJson() => {
        'e': event,
        'c': codes,
        if (distanceM != null && distanceM!.isFinite) 'd': distanceM!.round(),
      };

  static WakeSpotEvent? fromJson(Object? j) {
    if (j is! Map || j['e'] is! String) return null;
    final d = j['d'];
    return WakeSpotEvent(
      event: j['e'] as String,
      codes: [for (final c in (j['c'] is List ? j['c'] as List : const [])) '$c'],
      distanceM: d is num ? d.toDouble() : null,
    );
  }
}

class WakeLogEntry {
  const WakeLogEntry({
    required this.at,
    required this.cause,
    this.accuracyM,
    this.speedMps,
    this.zoneDistanceM,
    this.precise,
    this.events = const [],
    this.spots = const [],
    this.note,
  });

  final DateTime at;
  final WakeCause cause;
  final double? accuracyM;
  final double? speedMps;

  /// 투어(시험) 구역 중심까지 거리(m). 구역을 모르면 null.
  final double? zoneDistanceM;
  final bool? precise;

  /// Judge 이벤트 종류 (예: SpotShown, DestinationChanged, ZoneStateChanged).
  final List<String> events;

  /// 지점 이벤트의 지점 번호와 거리 (M6 D4).
  final List<WakeSpotEvent> spots;

  /// stop_requested, zone_registered 같은 짧은 메모. 좌표를 넣지 않는다.
  final String? note;

  Map<String, Object?> toJson() => {
        'at': at.millisecondsSinceEpoch,
        'cause': cause.wire,
        if (accuracyM != null && accuracyM!.isFinite) 'acc': _round1(accuracyM!),
        if (speedMps != null && speedMps!.isFinite) 'spd': _round1(speedMps!),
        if (zoneDistanceM != null && zoneDistanceM!.isFinite) 'dist': zoneDistanceM!.round(),
        if (precise != null) 'precise': precise,
        if (events.isNotEmpty) 'ev': events,
        if (spots.isNotEmpty) 'sp': [for (final s in spots) s.toJson()],
        if (note != null) 'note': note,
      };

  static WakeLogEntry? fromJson(Object? j) {
    if (j is! Map) return null;
    final cause = WakeCause.fromWire(j['cause']);
    final at = j['at'];
    if (cause == null || at is! int) return null;
    double? d(Object? v) => v is num ? v.toDouble() : null;
    return WakeLogEntry(
      at: DateTime.fromMillisecondsSinceEpoch(at),
      cause: cause,
      accuracyM: d(j['acc']),
      speedMps: d(j['spd']),
      zoneDistanceM: d(j['dist']),
      precise: j['precise'] is bool ? j['precise'] as bool : null,
      events: [for (final e in (j['ev'] as List? ?? const [])) '$e'],
      spots: [for (final s in (j['sp'] is List ? j['sp'] as List : const [])) ?WakeSpotEvent.fromJson(s)],
      note: j['note'] is String ? j['note'] as String : null,
    );
  }

  static double _round1(double v) => (v * 10).round() / 10;
}

class WakeLog {
  WakeLog(
    this._kv, {
    PortDirectory ports = const IsolatePortDirectory(),
    Duration lockTimeout = DebugLogPolicy.wakeLogLockTimeout,
    Duration lockRetry = DebugLogPolicy.wakeLogLockRetry,
  })  : _ports = ports, // ignore: prefer_initializing_formals
        _lockTimeout = lockTimeout, // ignore: prefer_initializing_formals
        _lockRetry = lockRetry; // ignore: prefer_initializing_formals
  final KeyValueStore _kv;
  final PortDirectory _ports;
  final Duration _lockTimeout;
  final Duration _lockRetry;

  /// 디버그 전용 저장 키. LocalStore.allowedKeys(정한 키)의 예외이고 디버그 빌드에서만 쓴다.
  static const debugKey = 'debug_wake_log';

  /// isolate 사이 쓰기 잠금 이름 (IsolateNameServer). 저장하지 않는다.
  static const lockName = 'proximity_guide.debug_wake_log.lock';

  /// 남길 최대 개수 ([DebugLogPolicy.wakeLogMaxEntries]).
  static const maxEntries = DebugLogPolicy.wakeLogMaxEntries;

  /// 잠금을 기다리다 남은 잠금으로 보고 가져온 횟수 (테스트·디버그용).
  int lockSteals = 0;

  Future<List<WakeLogEntry>> load() async {
    final s = await _kv.getString(debugKey);
    if (s == null) return [];
    try {
      return [
        for (final j in jsonDecode(s) as List) ?WakeLogEntry.fromJson(j),
      ];
    } on Object {
      await _kv.remove(debugKey);
      return [];
    }
  }

  /// 같은 인스턴스의 add를 차례로 한다. 읽고-더하고-쓰는 사이에 다른 add가 끼면(음성 상태처럼 기다리지 않고 남기는
  /// 기록) 한쪽이 덮여 사라진다.
  Future<void> _adding = Future<void>.value();

  Future<void> add(WakeLogEntry e) => _serial(() async {
        final list = await load();
        list.add(e);
        final keep = list.length > maxEntries ? list.sublist(list.length - maxEntries) : list;
        await _kv.setString(debugKey, jsonEncode([for (final x in keep) x.toJson()]));
      });

  /// 지운다. 다른 엔진이 쓰는 중이면 끝난 뒤에 지운다.
  Future<void> clear() => _serial(() => _kv.remove(debugKey));

  /// 이 인스턴스 안에서는 차례로, isolate 사이에서는 잠금을 쥐고 [body]를 돈다.
  Future<void> _serial(Future<void> Function() body) {
    final next = _adding.then((_) => _locked(body));
    _adding = next.catchError((Object _) {});
    return next;
  }

  Future<void> _locked(Future<void> Function() body) async {
    final token = ReceivePort();
    try {
      final waited = Stopwatch()..start(); // 기기 시계가 바뀌어도 상한이 그대로다
      while (!_ports.register(token.sendPort, lockName)) {
        if (waited.elapsed > _lockTimeout) {
          // 잠금을 쥔 엔진이 지워져 이름이 남았다고 본다. 가져온다.
          lockSteals++;
          _ports.remove(lockName);
          if (_ports.register(token.sendPort, lockName)) break;
          waited.reset(); // 그 사이 다른 쪽이 가져갔다. 다시 기다린다.
        }
        await Future<void>.delayed(_lockRetry);
      }
      await body();
    } finally {
      if (_ports.lookup(lockName) == token.sendPort) _ports.remove(lockName);
      token.close();
    }
  }
}

/// 디버그 빌드면 기록 객체, 릴리스면 null.
WakeLog? debugWakeLog(KeyValueStore kv) => kDebugMode ? WakeLog(kv) : null;
