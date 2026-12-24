// 기기 저장소: bundle 캐시, 지점별 마지막 표시 시각, 길 안내 목적지, 켠 코스 id, 코스를 켠 시각, 앱 설정 세 가지
// (알림·진동·동승자 모드, M3 B4) 말고는 저장하지 않는다.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:proximity_guide/data/bundle.dart';
import 'package:proximity_guide/data/local_store.dart';

void main() {
  test('정해진 여덟 가지 키만 쓴다', () async {
    final kv = MemoryStore();
    final store = LocalStore(kv);
    final bundle = Bundle.fromJson(
        jsonDecode(File('test/fixtures/hongseong_bundle.json').readAsStringSync()) as Map<String, dynamic>);
    await store.saveBundle(bundle);
    await store.saveLastShown({'spot-9': DateTime.utc(2026, 12, 13, 10)});
    await store.saveDestination('spot-8');
    await store.saveActiveCourseId('course-hongseong');
    await store.saveCourseStartedAt(DateTime.utc(2026, 12, 13, 9, 30));
    await store.saveSettings(const AppSettings(notifications: false, vibration: false, passengerMode: true));
    expect(kv.values.keys.toSet(), LocalStore.allowedKeys);
    expect(LocalStore.allowedKeys, hasLength(8));
    expect(await store.loadSettings(), const AppSettings(notifications: false, vibration: false, passengerMode: true));

    expect((await store.loadBundle())!.version, bundle.version);
    expect((await store.loadLastShown())['spot-9'], DateTime.utc(2026, 12, 13, 10));
    expect(await store.loadDestination(), 'spot-8');
    expect(await store.loadActiveCourseId(), 'course-hongseong');
    expect(await store.loadCourseStartedAt(), DateTime.utc(2026, 12, 13, 9, 30));

    await store.saveDestination(null);
    await store.saveActiveCourseId(null);
    await store.saveCourseStartedAt(null);
    expect(await store.loadCourseStartedAt(), isNull);
    expect(kv.values.keys.toSet(), {
      LocalStore.keyBundle,
      LocalStore.keyLastShown,
      LocalStore.keyNotifications,
      LocalStore.keyVibration,
      LocalStore.keyPassengerMode,
    });
  });

  test('설정은 없거나 깨졌으면 기본값 (알림 켜짐, 진동 켜짐, 동승자 모드 꺼짐), 값은 켜짐/꺼짐 하나씩', () async {
    final kv = MemoryStore();
    final store = LocalStore(kv);
    expect(await store.loadSettings(), const AppSettings(notifications: true, vibration: true, passengerMode: false));
    kv.values[LocalStore.keyVibration] = 'garbage';
    expect((await store.loadSettings()).vibration, isTrue);
    await store.saveSettings(const AppSettings(passengerMode: true));
    expect(kv.values[LocalStore.keyPassengerMode], '1');
    expect(kv.values[LocalStore.keyNotifications], '1');
    expect(kv.values.values.every((v) => v == '0' || v == '1'), isTrue);
  });

  test('마지막 표시 시각에는 시각만 있다 (좌표 없음)', () async {
    final kv = MemoryStore();
    await LocalStore(kv).saveLastShown({'spot-9': DateTime.utc(2026, 12, 13)});
    final raw = jsonDecode(kv.values[LocalStore.keyLastShown]!) as Map<String, dynamic>;
    expect(raw.values.every((v) => v is int), isTrue);
  });

  test('코스를 켠 시각에는 시각(epoch ms) 하나만 있다', () async {
    final kv = MemoryStore();
    await LocalStore(kv).saveCourseStartedAt(DateTime.utc(2026, 12, 13));
    expect(int.tryParse(kv.values[LocalStore.keyCourseStartedAt]!), DateTime.utc(2026, 12, 13).millisecondsSinceEpoch);
  });

  test('깨진 bundle 캐시는 버린다', () async {
    final kv = MemoryStore()..values[LocalStore.keyBundle] = '{깨짐';
    expect(await LocalStore(kv).loadBundle(), isNull);
    expect(kv.values.containsKey(LocalStore.keyBundle), isFalse);
  });
}
