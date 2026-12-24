// 알림 설정: 헤드업은 Android 중요도 높은 채널, iOS time-sensitive. payload는 지점 id.
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:proximity_guide/background/notifications.dart';
import 'package:proximity_guide/judge/models.dart';

void main() {
  test('헤드업: Android 중요도 높음 채널, iOS time-sensitive', () {
    final d = spotNotificationDetails(ShowKind.headsUp);
    expect(d.android!.channelId, headsUpChannelId);
    expect(d.android!.importance, Importance.high);
    expect(d.android!.priority, Priority.high);
    expect(d.iOS!.interruptionLevel, InterruptionLevel.timeSensitive);
  });

  test('정지·저속: 일반 채널, 헤드업 아님', () {
    final d = spotNotificationDetails(ShowKind.toastAndPage);
    expect(d.android!.channelId, infoChannelId);
    expect(d.android!.importance, isNot(Importance.high));
    expect(d.iOS!.interruptionLevel, InterruptionLevel.active);
  });

  test('payload ↔ 지점 id', () {
    expect(spotIdFromPayload(spotPayload('spot-9')), 'spot-9');
    expect(spotIdFromPayload(permissionPayload), isNull);
    expect(spotIdFromPayload(null), isNull);
  });

  test('지점별 알림 id는 실행과 무관하게 같고 양수다', () {
    expect(notificationIdFor('spot-9'), notificationIdFor('spot-9'));
    expect(notificationIdFor('spot-9'), isNot(notificationIdFor('spot-8')));
    expect(notificationIdFor('spot-9'), greaterThan(0));
  });
}
