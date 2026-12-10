import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/services/notification/local_notification_service.dart';
import 'package:coconut_wallet/utils/app_settings_util.dart';
import 'package:coconut_wallet/utils/logger.dart';

/// 앱이 꺼져 있어 자동 갱신을 못 할 때를 대비한 갱신 알림
abstract interface class ArkExpiryReminder {
  /// [times]마다 갱신하라고 알림. 앞서 잡은 알림은 지움, 비어 있으면 지우기만 함
  Future<void> remindAt(List<DateTime> times);

  /// 서버 없이 출금의 다음 단계를 [times]마다 알림. [claimable]이면 받기만 남음. 비어 있으면 지우기만 함
  Future<void> remindExitAt(List<DateTime> times, {required bool claimable});

  /// 기기에서 알림을 띄울 수 있음
  Future<bool> isAllowed();

  /// 알림 허용을 물음. 이미 거절했으면 앱 설정을 염
  Future<bool> askToAllow();
}

/// 기기 로컬 알림으로
class LocalArkExpiryReminder implements ArkExpiryReminder {
  const LocalArkExpiryReminder();

  static const _firstId = 7401;
  static const _firstExitId = 7410;

  /// 앞서 잡은 알림을 지울 ID 범위
  static const slots = 8;
  static const payload = 'ark-wallet-expiry';
  static const exitPayload = 'ark-wallet-exit';

  @override
  Future<void> remindAt(List<DateTime> times) =>
      _schedule(_firstId, times, body: t.ark_wallet.notification_body, payload: payload);

  @override
  Future<void> remindExitAt(List<DateTime> times, {required bool claimable}) => _schedule(
    _firstExitId,
    times,
    body: claimable ? t.ark_wallet.exit_notification_claim : t.ark_wallet.exit_notification_continue,
    payload: exitPayload,
  );

  Future<void> _schedule(int firstId, List<DateTime> times, {required String body, required String payload}) async {
    final notifications = LocalNotificationService.instance;
    try {
      assert(times.length <= slots, 'more reminders than slots');
      for (var i = 0; i < slots; i++) {
        await notifications.cancel(firstId + i);
      }
      for (final (i, at) in times.take(slots).indexed) {
        await notifications.schedule(
          id: firstId + i,
          channelId: 'ark_wallet_expiry',
          channelName: t.ark_wallet.notification_channel,
          channelDescription: t.ark_wallet.notification_channel,
          title: t.ark_wallet.notification_title,
          body: body,
          payload: payload,
          at: at,
        );
      }
    } catch (error) {
      Logger.error('LocalArkExpiryReminder: failed to schedule: $error');
    }
  }

  @override
  Future<bool> isAllowed() => LocalNotificationService.instance.isAllowed();

  @override
  Future<bool> askToAllow() async {
    if (await LocalNotificationService.instance.requestPermission()) return true;
    await openAppSettings();
    return false;
  }
}
