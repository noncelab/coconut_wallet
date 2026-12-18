import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/services/notification/local_notification_service.dart';
import 'package:coconut_wallet/utils/app_settings_util.dart';
import 'package:coconut_wallet/utils/logger.dart';

/// 알림 권한 상태. [blocked]는 시스템 창을 다시 띄울 수 없어 앱 설정에서 켜야 함
enum ArkNotificationAccess { allowed, askable, blocked }

/// 서버 없이 출금의 다음 단계를 알리는 기기 로컬 알림
abstract interface class ArkExpiryReminder {
  /// 서버 없이 출금의 다음 단계를 [times]마다 알림. [claimable]이면 받기만 남음. 비어 있으면 지우기만 함
  Future<void> remindExitAt(List<DateTime> times, {required bool claimable});

  /// 다음 갱신 예약이 끊기기 전에 앱을 열라고 [at]에 한 번 알림. null이면 지우기만 함
  Future<void> remindToOpenAt(DateTime? at);

  Future<ArkNotificationAccess> access();

  /// 시스템 권한 창을 띄움
  Future<bool> askToAllow();

  Future<void> openSettings();
}

/// 기기 로컬 알림으로
class LocalArkExpiryReminder implements ArkExpiryReminder {
  LocalArkExpiryReminder([SharedPrefsRepository? prefs]) : _prefs = prefs ?? SharedPrefsRepository();

  final SharedPrefsRepository _prefs;

  static const _firstExitId = 7410;
  static const _openId = 7409;

  /// 앞서 잡은 알림을 지울 ID 범위
  static const slots = 8;
  static const exitPayload = 'ark-wallet-exit';
  static const openPayload = 'ark-wallet-open';

  @override
  Future<void> remindToOpenAt(DateTime? at) async {
    final notifications = LocalNotificationService.instance;
    try {
      await notifications.cancel(_openId);
      if (at == null) return;
      await notifications.schedule(
        id: _openId,
        channelId: 'ark_wallet',
        channelName: t.ark_wallet.notification_channel,
        channelDescription: t.ark_wallet.notification_channel,
        title: t.ark_wallet.notification_title,
        body: t.ark_wallet.notification_open,
        payload: openPayload,
        at: at,
      );
    } catch (error) {
      Logger.error('LocalArkExpiryReminder: failed to schedule the open reminder: $error');
    }
  }

  @override
  Future<void> remindExitAt(List<DateTime> times, {required bool claimable}) async {
    final notifications = LocalNotificationService.instance;
    final body = claimable ? t.ark_wallet.exit_notification_claim : t.ark_wallet.exit_notification_continue;
    try {
      assert(times.length <= slots, 'more reminders than slots');
      for (var i = 0; i < slots; i++) {
        await notifications.cancel(_firstExitId + i);
      }
      for (final (i, at) in times.take(slots).indexed) {
        await notifications.schedule(
          id: _firstExitId + i,
          channelId: 'ark_wallet',
          channelName: t.ark_wallet.notification_channel,
          channelDescription: t.ark_wallet.notification_channel,
          title: t.ark_wallet.notification_title,
          body: body,
          payload: exitPayload,
          at: at,
        );
      }
    } catch (error) {
      Logger.error('LocalArkExpiryReminder: failed to schedule: $error');
    }
  }

  @override
  Future<ArkNotificationAccess> access() async {
    if (await LocalNotificationService.instance.isAllowed()) return ArkNotificationAccess.allowed;
    return _prefs.getBool(SharedPrefKeys.kArkNotificationAsked)
        ? ArkNotificationAccess.blocked
        : ArkNotificationAccess.askable;
  }

  @override
  Future<bool> askToAllow() async {
    final allowed = await LocalNotificationService.instance.requestPermission();
    await _prefs.setBool(SharedPrefKeys.kArkNotificationAsked, true);
    return allowed;
  }

  @override
  Future<void> openSettings() => openAppSettings();
}
