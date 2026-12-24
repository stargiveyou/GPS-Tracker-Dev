// AppState의 목적지 고르기·본 지점 기록 초기화·설정 읽기 (M3 B4 후속).
//   - 안내 중(헤드리스 요청 포트가 있을 때)은 헤드리스에 요청하고, 없으면 직접 쓴다.
//   - 저장에 실패해도 던지지 않고 false + 안내 문구 (권고 2).
//   - 설정은 다른 값과 따로 읽는다. 설정을 읽지 못하면 기본값으로 동작하고, 다시 읽을 때까지 설정 바꾸기를 막는다 (권고 1).
import 'package:flutter_test/flutter_test.dart';
import 'package:proximity_guide/app_state.dart';
import 'package:proximity_guide/background/background_main.dart';
import 'package:proximity_guide/background/ui_bridge.dart';
import 'package:proximity_guide/config/rules_loader.dart';
import 'package:proximity_guide/data/local_store.dart';

import 'background/background_test.dart' show FakeNotifier, channel;
import 'judge/synth.dart';

/// [failKeys]의 읽기·쓰기가 실패하는 저장소. 테스트 도중 바꿀 수 있다.
class FlakyStore extends MemoryStore {
  Set<String> failReads = {};
  Set<String> failWrites = {};

  @override
  Future<String?> getString(String key) =>
      failReads.contains(key) ? Future.error(StateError('읽기 실패')) : super.getString(key);

  @override
  Future<void> setString(String key, String value) =>
      failWrites.contains(key) ? Future.error(StateError('쓰기 실패')) : super.setString(key, value);

  @override
  Future<void> remove(String key) =>
      failWrites.contains(key) ? Future.error(StateError('쓰기 실패')) : super.remove(key);
}

Future<(AppState, FlakyStore, LocalStore)> tourState({HeadlessRequester? requests, FlakyStore? kv}) async {
  final k = kv ?? FlakyStore();
  final store = LocalStore(k);
  await store.saveBundle(exampleBundle);
  await store.saveActiveCourseId(exampleCourse.id);
  await store.saveDestination(id('9'));
  final state =
      AppState(store: store, sync: null, loadRules: loadRules, appVersion: '1.0.0', tourRequests: requests);
  await state.init();
  return (state, k, store);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('목적지 고르기 (권고 2)', () {
    test('저장에 실패하면 던지지 않고 false, 목적지는 그대로, 안내 문구를 둔다', () async {
      final (state, kv, store) = await tourState();
      kv.failWrites = {LocalStore.keyDestination};
      var notified = 0;
      state.addListener(() => notified++);
      expect(await state.chooseDestination(id('4')), isFalse);
      expect(state.destinationSpotId, id('9'));
      expect(state.courseNotice, AppState.destinationSaveFailedNotice);
      expect(notified, greaterThan(0));
      kv.failWrites = {};
      expect(await state.chooseDestination(id('4')), isTrue);
      expect(await store.loadDestination(), id('4'));
    });

    test('켠 코스에 없는 지점은 고르지 않는다 (false)', () async {
      final (state, _, store) = await tourState();
      expect(await state.chooseDestination('no-such-spot'), isFalse);
      expect(await store.loadDestination(), id('9'));
    });
  });

  group('본 지점 기록 초기화', () {
    test('저장에 실패하면 던지지 않고 false (기록은 그대로)', () async {
      final kv = FlakyStore();
      await LocalStore(kv).saveLastShown({id('9'): DateTime.utc(2026, 12, 13)});
      final (state, _, _) = await tourState(kv: kv);
      kv.failWrites = {LocalStore.keyLastShown};
      expect(await state.clearLastShown(), isFalse);
      expect(state.lastShown.keys, [id('9')]);
    });
  });

  group('안내 중이면 헤드리스에 요청한다', () {
    tearDown(() =>
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

    test('목적지 고르기와 초기화가 헤드리스 판정기를 거쳐 저장된다 (화면은 직접 쓰지 않는다)', () async {
      final ports = MemoryPortDirectory();
      final kv = FlakyStore();
      final store = LocalStore(kv);
      await store.saveBundle(exampleBundle);
      await store.saveActiveCourseId(exampleCourse.id);
      await store.saveDestination(id('9'));
      await store.saveLastShown({id('9'): DateTime.utc(2026, 12, 13)});
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (c) async => null);
      var tourChanges = 0;
      final runner = await startBackground(
        channel: channel,
        kv: kv,
        notifier: FakeNotifier(),
        loadRules: () async => rules,
        onTourChangedForUi: () => tourChanges++,
        requestPorts: ports,
      );
      final requester = HeadlessRequester(ports: ports);
      final state = AppState(
          store: store, sync: null, loadRules: loadRules, appVersion: '1.0.0', tourRequests: requester);
      await state.init();

      expect(await state.chooseDestination(id('4')), isTrue);
      expect(state.destinationSpotId, id('4'));
      expect(await store.loadDestination(), id('4'));
      expect(tourChanges, 1, reason: '헤드리스가 반영하고 화면에 알렸다');

      expect(await state.clearLastShown(), isTrue);
      expect(await store.loadLastShown(), isEmpty);
      expect(tourChanges, 2);
      expect(requester.syncsSent, 0);
      runner!.requests?.stop();
    });
  });

  group('설정 읽기 (권고 1)', () {
    test('앞의 저장소 읽기가 실패해도 저장된 설정(알림 끔)을 따른다', () async {
      final kv = FlakyStore();
      await LocalStore(kv).saveSettings(const AppSettings(notifications: false, vibration: false));
      kv.failReads = {LocalStore.keyLastShown};
      final (state, _, _) = await tourState(kv: kv);
      expect(state.error, isNotNull, reason: '앞의 읽기는 실패했다');
      expect(state.settings, const AppSettings(notifications: false, vibration: false));
      expect(state.settingsUnread, isFalse);
    });

    test('설정을 읽지 못하면 기본값(동승자 모드 꺼짐)으로 동작하고, 다시 읽을 때까지 바꾸기를 막는다', () async {
      final kv = FlakyStore();
      await LocalStore(kv).saveSettings(const AppSettings(notifications: false));
      kv.failReads = {LocalStore.keyNotifications};
      final (state, _, store) = await tourState(kv: kv);
      expect(state.settingsUnread, isTrue);
      expect(state.settings, const AppSettings());
      expect(state.settings.passengerMode, isFalse, reason: '주행 중 자동 열기가 생기지 않는다');
      expect(state.error, isNull, reason: '다른 값은 읽었다');

      // 진동만 끄려 해도, 저장된 알림 끔을 기본값(켜짐)으로 덮지 않게 막는다.
      expect(await state.updateSettings(state.settings.copyWith(vibration: false)), isFalse);
      kv.failReads = {};
      expect((await store.loadSettings()).notifications, isFalse, reason: '저장된 값을 덮지 않았다');

      // 앞으로 올 때(reloadTourState) 다시 읽는다.
      await state.reloadTourState();
      expect(state.settingsUnread, isFalse);
      expect(state.settings.notifications, isFalse);
      expect(await state.updateSettings(state.settings.copyWith(vibration: false)), isTrue);
      expect(await store.loadSettings(), const AppSettings(notifications: false, vibration: false));
    });
  });
}
