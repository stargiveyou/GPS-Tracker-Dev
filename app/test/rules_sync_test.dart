// assets/rules.json(앱 번들 사본)이 contracts/rules.json(원본)과 바이트 단위로 같은지 확인한다.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:proximity_guide/judge/rules.dart';

void main() {
  test('assets/rules.json은 contracts/rules.json과 바이트 단위로 같다', () {
    final source = File('../contracts/rules.json');
    final copy = File('assets/rules.json');
    expect(source.existsSync(), isTrue, reason: '원본 ../contracts/rules.json이 없습니다 (app/ 에서 테스트를 돌리세요)');
    expect(copy.existsSync(), isTrue, reason: '사본이 없습니다. app/ 에서 실행: dart run tool/sync_rules.dart');
    final a = source.readAsBytesSync();
    final b = copy.readAsBytesSync();
    var same = a.length == b.length;
    for (var i = 0; same && i < a.length; i++) {
      same = a[i] == b[i];
    }
    expect(same, isTrue,
        reason: 'assets/rules.json이 contracts/rules.json과 다릅니다. '
            'app/ 에서 실행: dart run tool/sync_rules.dart');
  });

  test('rules.json을 타입이 있는 Rules로 읽는다', () {
    final r = Rules.parse(File('assets/rules.json').readAsStringSync());
    expect(r.roadProfiles.keys, containsAll(['city', 'national', 'highway']));
    expect(r.roadProfiles.containsKey(r.defaultRoadProfile), isTrue);
    expect(r.profile('모르는 값').key, r.defaultRoadProfile);
    expect(r.enterConfirmCount, greaterThanOrEqualTo(1));
    expect(r.exitRadiusRatio, greaterThanOrEqualTo(1));
    expect(r.drivingSpeedMps * 3.6, closeTo(r.drivingSpeedKmh, 1e-9));
  });

  test('필수 값이 빠지면 FormatException', () {
    expect(() => Rules.parse('{"road_profiles": {}}'), throwsFormatException);
  });
}
