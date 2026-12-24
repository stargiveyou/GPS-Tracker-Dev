// 기기 저장소. 여기에 두는 것은 다음 여덟 키뿐이다 (CLAUDE.md, docs/plan.md '그룹(코스)').
//   1. bundle 캐시 (공개 코스·지점 내용, 서버 버전 포함)
//   2. 지점별 마지막 표시 시각
//   3. 길 안내 목적지
//   4. 켠 코스 id
//   5. 코스를 켠 시각 (Husky 승인 2026-12-13. 켠 코스와 함께 쓰고 함께 지운다)
//   6~8. 앱 설정: 알림, 진동, 동승자 모드 켜짐 여부 (Husky 결정 2026-12-13, M3 B4). 켜짐/꺼짐 값 하나씩이다.
// 진행 기록, 이동 경로, 위치 로그는 저장하지 않는다. 새 키를 더하려면 리더와 먼저 정한다.
// (사진 파일 캐시는 이 저장소가 아니라 앱 캐시 폴더에 둔다: lib/net/media_cache.dart. bundle 내용의 사본이다.)
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'bundle.dart';

/// 앱 설정 (설정 화면). 화면과 헤드리스가 같은 저장소에서 읽는다. 기본값: 알림 켜짐, 진동 켜짐, 동승자 모드 꺼짐.
class AppSettings {
  const AppSettings({this.notifications = true, this.vibration = true, this.passengerMode = false});

  /// 끄면 지점 시스템 알림을 띄우지 않는다 (앱이 화면에 있을 때의 토스트는 그대로).
  final bool notifications;

  /// 끄면 토스트 진동과 지점 알림 진동을 함께 끈다.
  final bool vibration;

  /// 켜면 주행 중에도 지점 카드를 자동으로 연다 (plan.md 202줄).
  final bool passengerMode;

  AppSettings copyWith({bool? notifications, bool? vibration, bool? passengerMode}) => AppSettings(
        notifications: notifications ?? this.notifications,
        vibration: vibration ?? this.vibration,
        passengerMode: passengerMode ?? this.passengerMode,
      );

  @override
  bool operator ==(Object other) =>
      other is AppSettings &&
      other.notifications == notifications &&
      other.vibration == vibration &&
      other.passengerMode == passengerMode;

  @override
  int get hashCode => Object.hash(notifications, vibration, passengerMode);
}

/// 문자열 키-값 저장소. 앱은 SharedPreferencesAsync, 테스트는 메모리 구현을 쓴다.
abstract class KeyValueStore {
  Future<String?> getString(String key);
  Future<void> setString(String key, String value);
  Future<void> remove(String key);
}

/// SharedPreferencesAsync는 메모리 캐시가 없어, 화면 쪽 isolate와 헤드리스(백그라운드) isolate가
/// 같은 값을 본다 (A3에서 헤드리스 엔진이 함께 쓴다).
class SharedPrefsStore implements KeyValueStore {
  SharedPrefsStore([SharedPreferencesAsync? prefs]) : _prefs = prefs ?? SharedPreferencesAsync();
  final SharedPreferencesAsync _prefs;

  @override
  Future<String?> getString(String key) => _prefs.getString(key);
  @override
  Future<void> setString(String key, String value) => _prefs.setString(key, value);
  @override
  Future<void> remove(String key) => _prefs.remove(key);
}

class MemoryStore implements KeyValueStore {
  final Map<String, String> values = {};
  @override
  Future<String?> getString(String key) async => values[key];
  @override
  Future<void> setString(String key, String value) async => values[key] = value;
  @override
  Future<void> remove(String key) async => values.remove(key);
}

class LocalStore {
  LocalStore(this._kv);
  final KeyValueStore _kv;

  /// 같은 저장소를 쓰는 다른 기록(디버그 깨우기 기록)이 같은 키-값 저장소를 쓰게 할 때.
  KeyValueStore get keyValueStore => _kv;

  static const keyBundle = 'bundle_cache';
  static const keyLastShown = 'spot_last_shown';
  static const keyDestination = 'nav_destination_spot';
  static const keyActiveCourse = 'active_course_id';

  /// 코스를 켠 시각 (epoch ms). JudgeSetup.sessionStartT로 넘겨, 헤드리스 엔진이 다시 떠도 이번 투어에서 이미
  /// 표시한 지점(spot_last_shown >= 이 시각)을 길 안내 목적지 후보에서 뺀다. 시각 하나뿐이고 위치는 없다.
  static const keyCourseStartedAt = 'active_course_started_at';

  /// 앱 설정 세 가지 ('1' 켜짐, '0' 꺼짐). 없으면 기본값.
  static const keyNotifications = 'setting_notifications';
  static const keyVibration = 'setting_vibration';
  static const keyPassengerMode = 'setting_passenger_mode';

  // 디버그 빌드 전용 예외: lib/background/wake_log.dart의 WakeLog.debugKey (깨우기 기록, 좌표 없음).

  /// 이 저장소가 쓰는 키 전부. 테스트가 이 밖의 키를 쓰지 않는지 확인한다.
  static const allowedKeys = {
    keyBundle,
    keyLastShown,
    keyDestination,
    keyActiveCourse,
    keyCourseStartedAt,
    keyNotifications,
    keyVibration,
    keyPassengerMode,
  };

  /// 앱 설정. 읽지 못한 값(없음, 깨짐)은 기본값이다.
  Future<AppSettings> loadSettings() async {
    const d = AppSettings();
    Future<bool> flag(String key, bool fallback) async => switch (await _kv.getString(key)) {
          '1' => true,
          '0' => false,
          _ => fallback,
        };
    return AppSettings(
      notifications: await flag(keyNotifications, d.notifications),
      vibration: await flag(keyVibration, d.vibration),
      passengerMode: await flag(keyPassengerMode, d.passengerMode),
    );
  }

  Future<void> saveSettings(AppSettings s) async {
    await _kv.setString(keyNotifications, s.notifications ? '1' : '0');
    await _kv.setString(keyVibration, s.vibration ? '1' : '0');
    await _kv.setString(keyPassengerMode, s.passengerMode ? '1' : '0');
  }

  Future<Bundle?> loadBundle() async {
    final s = await _kv.getString(keyBundle);
    if (s == null) return null;
    try {
      return Bundle.fromJson(jsonDecode(s) as Map<String, dynamic>);
    } on Object {
      // 캐시가 깨졌으면 버리고 다음 동기화에서 새로 받는다.
      await _kv.remove(keyBundle);
      return null;
    }
  }

  Future<void> saveBundle(Bundle b) => _kv.setString(keyBundle, jsonEncode(b.toJson()));

  /// spotId → 마지막 표시 시각.
  Future<Map<String, DateTime>> loadLastShown() async {
    final s = await _kv.getString(keyLastShown);
    if (s == null) return {};
    try {
      final m = jsonDecode(s) as Map<String, dynamic>;
      return {
        for (final e in m.entries)
          if (e.value is int) e.key: DateTime.fromMillisecondsSinceEpoch(e.value as int, isUtc: true),
      };
    } on Object {
      // 깨졌으면 버리고 빈 값으로 둔다 (loadBundle과 같게). 헤드리스 판정이 이 값 때문에 시작을 못 하면 안 된다.
      // 잃는 것은 재알림 대기와 '이번 투어에서 이미 표시'뿐이다.
      await _kv.remove(keyLastShown);
      return {};
    }
  }

  Future<void> saveLastShown(Map<String, DateTime> m) => _kv.setString(
        keyLastShown,
        jsonEncode({for (final e in m.entries) e.key: e.value.millisecondsSinceEpoch}),
      );

  Future<String?> loadDestination() => _kv.getString(keyDestination);

  Future<void> saveDestination(String? spotId) =>
      spotId == null ? _kv.remove(keyDestination) : _kv.setString(keyDestination, spotId);

  Future<String?> loadActiveCourseId() => _kv.getString(keyActiveCourse);

  Future<void> saveActiveCourseId(String? courseId) =>
      courseId == null ? _kv.remove(keyActiveCourse) : _kv.setString(keyActiveCourse, courseId);

  Future<DateTime?> loadCourseStartedAt() async {
    final ms = int.tryParse(await _kv.getString(keyCourseStartedAt) ?? '');
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  }

  Future<void> saveCourseStartedAt(DateTime? at) => at == null
      ? _kv.remove(keyCourseStartedAt)
      : _kv.setString(keyCourseStartedAt, '${at.millisecondsSinceEpoch}');
}
