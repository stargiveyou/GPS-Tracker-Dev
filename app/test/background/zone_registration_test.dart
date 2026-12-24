// 화면 쪽 구역 등록: 코스를 켜면 등록(restart), 끄면 해제, 앱을 다시 켜면 재등록(restart 없이).
// 화면 채널(com.huskyworks.proximityguide/location)을 모킹한다.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:proximity_guide/app_state.dart';
import 'package:proximity_guide/background/channels.dart';
import 'package:proximity_guide/background/tour_zone.dart';
import 'package:proximity_guide/config/rules_loader.dart';
import 'package:proximity_guide/data/bundle.dart';
import 'package:proximity_guide/data/local_store.dart';
import 'package:proximity_guide/judge/from_bundle.dart';
import 'package:proximity_guide/judge/rules.dart';
import 'package:proximity_guide/main.dart';
import 'package:proximity_guide/ui/permission_screen.dart';

const channel = MethodChannel(locationChannelName);

final bundle = Bundle.fromJson(
    jsonDecode(File('test/fixtures/hongseong_bundle.json').readAsStringSync()) as Map<String, dynamic>);
final rules = Rules.parse(File('assets/rules.json').readAsStringSync());

class NativeMock {
  NativeMock({this.location = 'always', this.precise = true});
  String location;
  bool precise;
  final calls = <MethodCall>[];

  void install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'getPermissionStatus':
        case 'requestAlways':
          return {'location': location, 'precise': precise, 'serviceEnabled': true};
        case 'getCurrentPosition':
          return {'lat': 36.6012345, 'lng': 126.6612345, 'accuracy': 8.0};
        default:
          return null;
      }
    });
  }

  List<MethodCall> named(String m) => calls.where((c) => c.method == m).toList();
}

AppState newState(LocalStore store) => AppState(
      store: store,
      sync: null,
      loadRules: loadRules,
      appVersion: '1.0.0',
      platform: MethodChannelLocationPlatform(channel),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));

  test('코스를 켜면 그 코스의 투어 구역을 restart로 등록하고, 끄면 해제한다', () async {
    final native = NativeMock()..install();
    final store = LocalStore(MemoryStore());
    await store.saveBundle(bundle);
    final state = newState(store);
    await state.init();
    expect(native.named('registerZone'), isEmpty); // 켠 코스가 없다

    await state.enableCourse('course-hongseong');
    final reg = native.named('registerZone').single.arguments as Map;
    final expected = tourZoneForCourse(judgeCourseFromGroup(bundle.groups.single), rules)!;
    expect(reg['lat'], expected.lat);
    expect(reg['lng'], expected.lng);
    expect(reg['radiusM'], expected.radiusM);
    expect(reg['restart'], true);

    await state.disableCourse();
    expect(native.named('unregisterZone'), hasLength(1));
  });

  test('앱을 다시 켜면 켠 코스의 구역을 restart 없이 다시 등록한다 (돌고 있는 판정을 끊지 않음)', () async {
    final native = NativeMock()..install();
    final store = LocalStore(MemoryStore());
    await store.saveBundle(bundle);
    await store.saveActiveCourseId('course-hongseong');
    await newState(store).init();
    expect((native.named('registerZone').single.arguments as Map)['restart'], false);
  });

  test('권한 거부로 등록이 실패하면 오류를 보여 줄 수 있게 남긴다', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'registerZone') throw PlatformException(code: 'permission', message: 'background_location');
      if (call.method == 'getPermissionStatus') return {'location': 'whenInUse', 'precise': true};
      return null;
    });
    final store = LocalStore(MemoryStore());
    await store.saveBundle(bundle);
    final state = newState(store);
    await state.init();
    await state.enableCourse('course-hongseong');
    expect(state.zoneError, contains('permission'));
    expect(state.permissions!.hasAlways, isFalse);
  });

  test("'항상 허용'을 새로 얻으면 켠 코스 구역을 다시 등록한다", () async {
    final native = NativeMock(location: 'whenInUse')..install();
    final store = LocalStore(MemoryStore());
    await store.saveBundle(bundle);
    await store.saveActiveCourseId('course-hongseong');
    final state = newState(store);
    await state.init();
    expect(native.named('registerZone'), hasLength(1));
    native.location = 'always';
    await state.runPermissionStep(() => state.platform!.requestAlways());
    expect(native.named('registerZone'), hasLength(2));
  });

  test('디버그 시험 구역: 지금 위치 중심, 반경은 tour_zone_margin_m, 좌표는 저장하지 않는다', () async {
    final native = NativeMock()..install();
    final kv = MemoryStore();
    final store = LocalStore(kv);
    await store.saveBundle(bundle);
    final state = newState(store);
    await state.init();
    await state.registerTestZoneHere();
    final reg = native.named('registerZone').single.arguments as Map;
    expect(reg['radiusM'], rules.tourZoneMarginM);
    expect(reg['restart'], true);
    for (final v in kv.values.values) {
      expect(v.contains('36.6012'), isFalse);
      expect(v.contains('126.6612'), isFalse);
    }
    expect(LocalStore.allowedKeys.containsAll(kv.values.keys), isTrue);
  });

  testWidgets("'항상 허용'이 없으면 메인 화면에 '내비를 쓰는 동안 알림이 오지 않습니다'를 보여 준다", (tester) async {
    NativeMock(location: 'whenInUse').install();
    final store = LocalStore(MemoryStore());
    final state = newState(store);
    await tester.pumpWidget(ProximityGuideApp(state: state));
    await tester.runAsync(state.init);
    await tester.pump();
    expect(find.text(PermissionBanner.noAlwaysText), findsOneWidget);

    await tester.tap(find.text(PermissionBanner.noAlwaysText));
    await tester.pumpAndSettle();
    expect(find.text('권한 설정'), findsOneWidget);
    expect(find.byType(FilledButton), findsWidgets);
  });

  testWidgets('권한이 모두 있으면 경고가 없다', (tester) async {
    NativeMock().install();
    final state = newState(LocalStore(MemoryStore()));
    await tester.pumpWidget(ProximityGuideApp(state: state));
    await tester.runAsync(state.init);
    await tester.pump();
    expect(find.text(PermissionBanner.noAlwaysText), findsNothing);
  });
}
