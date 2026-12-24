// 헤드리스 엔진 플러그인 목록 확인 (W5).
//
// 헤드리스 엔진은 자동 등록을 끄고 필요한 플러그인만 직접 등록한다 (Android Channels.kt HeadlessPlugins,
// iOS AppDelegate.swift HeadlessPlugins). 목록이 빠지면 헤드리스 쪽에서만 MissingPluginException이 나고 화면에서는
// 멀쩡해 보여 놓치기 쉽다. 그래서 다음을 확인한다:
//   1. 헤드리스 Dart(background_main.dart에서 닿는 lib 파일)가 import하는 패키지가 알려진 목록 안에 있다.
//      새 패키지를 import하면 이 테스트가 실패한다 → 플러그인이면 네이티브 목록과 README를 고치고, 순수 Dart면
//      pureDartPackages에 더한다.
//   2. Kotlin 목록의 클래스가 GeneratedPluginRegistrant.java에 있다 (패키지·클래스 이름이 바뀌면 실패).
//   3. shared_preferences_android가 jni에 의존하면(GeneratedPluginRegistrant에 jni가 있으면) jni, jni_flutter도 등록한다.
//   4. Swift 목록이 GeneratedPluginRegistrant.m의 클래스·키와 맞는다.
//   5. README에 같은 목록이 적혀 있다.
// GeneratedPluginRegistrant는 flutter pub get이 만든다 (flutter test가 먼저 pub get을 한다).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 헤드리스 Dart가 쓰는 플러그인 패키지 (Dart import 이름) → 네이티브 등록 클래스.
const headlessPluginPackages = {
  'shared_preferences': (android: 'io.flutter.plugins.sharedpreferences.SharedPreferencesPlugin', ios: 'SharedPreferencesPlugin'),
  'flutter_local_notifications': (
    android: 'com.dexterous.flutterlocalnotifications.FlutterLocalNotificationsPlugin',
    ios: 'FlutterLocalNotificationsPlugin'
  ),
  'flutter_tts': (android: 'com.eyedeadevelopment.fluttertts.FlutterTtsPlugin', ios: 'FlutterTtsPlugin'),
};

/// shared_preferences_android가 JNI로 Kotlin API를 찾을 때 필요한 플러그인 (iOS 해당 없음).
const androidJniPlugins = [
  'com.github.dart_lang.jni.JniPlugin',
  'com.github.dart_lang.jni_flutter.JniFlutterPlugin',
];

/// 헤드리스 Dart가 import해도 되는 플러그인 아닌 패키지 (네이티브 등록이 필요 없다).
const pureDartPackages = {'flutter', 'meta', 'collection', 'sentry'};

const kotlinChannels = 'android/app/src/main/kotlin/com/huskyworks/proximityguide/Channels.kt';
const androidRegistrant = 'android/app/src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java';
const swiftAppDelegate = 'ios/Runner/AppDelegate.swift';
const iosRegistrant = 'ios/Runner/GeneratedPluginRegistrant.m';

/// background_main.dart에서 상대 import로 닿는 lib 파일들의 package: import (proximity_guide 제외).
Set<String> headlessDartPackages() {
  final seen = <String>{};
  final packages = <String>{};
  final queue = ['lib/background/background_main.dart'];
  final importRe = RegExp(r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''', multiLine: true);
  while (queue.isNotEmpty) {
    final path = File(queue.removeLast()).absolute.path;
    if (!seen.add(path)) continue;
    final src = File(path).readAsStringSync();
    for (final m in importRe.allMatches(src)) {
      final uri = m.group(1)!;
      if (uri.startsWith('dart:')) continue;
      if (uri.startsWith('package:')) {
        final pkg = uri.substring('package:'.length).split('/').first;
        if (pkg == 'proximity_guide') {
          queue.add('lib/${uri.substring('package:proximity_guide/'.length)}');
        } else {
          packages.add(pkg);
        }
      } else {
        queue.add(File(path).parent.uri.resolve(uri).toFilePath());
      }
    }
  }
  return packages;
}

/// Kotlin HeadlessPlugins 안의 `engine.plugins.add(X())` → import로 찾은 전체 이름.
Set<String> kotlinHeadlessClasses() {
  final src = File(kotlinChannels).readAsStringSync();
  final imports = {
    for (final m in RegExp(r'^import\s+([\w.]+)$', multiLine: true).allMatches(src))
      m.group(1)!.split('.').last: m.group(1)!,
  };
  final body = src.substring(src.indexOf('object HeadlessPlugins'));
  return {
    for (final m in RegExp(r'engine\.plugins\.add\((\w+)\(\)\)').allMatches(body)) imports[m.group(1)!] ?? m.group(1)!,
  };
}

void main() {
  test('헤드리스 Dart가 import하는 패키지는 등록한 플러그인이거나 순수 Dart 패키지다', () {
    final pkgs = headlessDartPackages();
    final unknown = pkgs.difference({...headlessPluginPackages.keys, ...pureDartPackages});
    expect(unknown, isEmpty,
        reason: '헤드리스 Dart가 새 패키지를 씁니다: $unknown. 플러그인이면 Channels.kt·AppDelegate.swift의 HeadlessPlugins와 '
            'README "헤드리스 엔진 플러그인"을 고치고 이 테스트의 headlessPluginPackages에 더하세요. '
            '순수 Dart 패키지면 pureDartPackages에 더하세요.');
    // 목록에 있는데 더는 쓰지 않는 플러그인도 알린다 (불필요한 등록).
    expect(headlessPluginPackages.keys.toSet().difference(pkgs), isEmpty);
  });

  test('Android: HeadlessPlugins 클래스가 모두 GeneratedPluginRegistrant에 있고, 필요한 플러그인이 빠지지 않았다', () {
    final registrant = File(androidRegistrant);
    expect(registrant.existsSync(), isTrue, reason: '$androidRegistrant 없음. flutter pub get을 먼저 실행하세요.');
    final generated = registrant.readAsStringSync();
    final headless = kotlinHeadlessClasses();
    for (final c in headless) {
      expect(generated, contains('new $c()'), reason: '$c가 GeneratedPluginRegistrant에 없습니다 (이름이 바뀌었나?)');
    }
    for (final p in headlessPluginPackages.values) {
      expect(headless, contains(p.android));
    }
    if (generated.contains('com.github.dart_lang.jni.JniPlugin')) {
      expect(headless, containsAll(androidJniPlugins),
          reason: 'shared_preferences_android가 jni를 쓰므로 jni·jni_flutter도 헤드리스 엔진에 등록해야 합니다');
    }
    // 자동 등록을 끈 엔진만 쓴다.
    for (final f in ['TourLocationService.kt', 'HeadlessTask.kt']) {
      final src = File('android/app/src/main/kotlin/com/huskyworks/proximityguide/$f').readAsStringSync();
      expect(src, contains('FlutterEngine(applicationContext, null, false)').or(contains('FlutterEngine(app, null, false)')));
      expect(src, isNot(contains('GeneratedPluginRegistrant.registerWith')));
    }
  });

  test('iOS: 헤드리스 엔진은 HeadlessPlugins만 등록하고, 클래스·키가 GeneratedPluginRegistrant.m과 같다', () {
    final swift = File(swiftAppDelegate).readAsStringSync();
    final body = swift.substring(swift.indexOf('enum HeadlessPlugins'), swift.indexOf('// MARK: - 투어 구역'));
    final registered = {
      for (final m in RegExp(r'registrar\(forPlugin: "(\w+)"\)\s*\{\s*(\w+)\.register\(with: r\)').allMatches(body))
        (key: m.group(1)!, cls: m.group(2)!),
    };
    expect(registered.map((e) => e.cls).toSet(), {for (final p in headlessPluginPackages.values) p.ios});
    final generated = File(iosRegistrant);
    if (generated.existsSync()) {
      final m = generated.readAsStringSync();
      for (final r in registered) {
        expect(m, contains('[${r.cls} registerWithRegistrar:[registry registrarForPlugin:@"${r.key}"]]'));
      }
    }
    // startEngine은 GeneratedPluginRegistrant가 아니라 HeadlessPlugins를 쓴다.
    final start = swift.substring(swift.indexOf('private func startEngine()'), swift.indexOf('private func send('));
    expect(start, contains('HeadlessPlugins.register(with: e)'));
    expect(start, isNot(contains('GeneratedPluginRegistrant.register(')));
  });

  test('README에 헤드리스 엔진 플러그인 목록이 있다', () {
    final readme = File('README.md').readAsStringSync();
    final i = readme.indexOf('### 헤드리스 엔진 플러그인');
    expect(i, isNot(-1), reason: "README에 '### 헤드리스 엔진 플러그인' 절이 없습니다");
    final section = readme.substring(i, readme.indexOf('\n## ', i) == -1 ? readme.length : readme.indexOf('\n## ', i));
    for (final name in ['shared_preferences', 'flutter_local_notifications', 'jni', 'jni_flutter']) {
      expect(section, contains('`$name'), reason: 'README 목록에 $name이 없습니다');
    }
  });
}

extension on Matcher {
  Matcher or(Matcher other) => anyOf(this, other);
}
