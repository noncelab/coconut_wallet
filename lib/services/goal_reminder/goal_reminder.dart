import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:coconut_wallet/constants/shared_pref_keys.dart';
import 'package:coconut_wallet/localization/strings.g.dart';
import 'package:coconut_wallet/repository/shared_preference/shared_prefs_repository.dart';
import 'package:coconut_wallet/utils/app_settings_util.dart' as app_settings;
import 'package:coconut_wallet/utils/logger.dart';
import 'package:coconut_wallet/services/home/goal_plan_math.dart' show GoalPlanCycle;
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

/// 모으기 알림 설정. 주기는 모으기 계획의 주기를 따른다.
@immutable
class GoalReminderSettings {
  final bool enabled;
  final int hour;
  final int minute;

  /// 매주일 때 요일. 1(월)~7(일)
  final int weekday;

  /// 매월일 때 날짜. 모든 달에 있는 1~28일만 고른다.
  final int dayOfMonth;

  /// 알림에 이번에 모을 수량을 보여 줄지. 잠금 화면에 금액이 보이므로 기본은 숨김.
  final bool showAmount;

  const GoalReminderSettings({
    this.enabled = false,
    this.hour = 21,
    this.minute = 0,
    this.weekday = DateTime.monday,
    this.dayOfMonth = 1,
    this.showAmount = false,
  });

  static const maxDayOfMonth = 28;

  GoalReminderSettings copyWith({
    bool? enabled,
    int? hour,
    int? minute,
    int? weekday,
    int? dayOfMonth,
    bool? showAmount,
  }) => GoalReminderSettings(
    enabled: enabled ?? this.enabled,
    hour: hour ?? this.hour,
    minute: minute ?? this.minute,
    weekday: weekday ?? this.weekday,
    dayOfMonth: dayOfMonth ?? this.dayOfMonth,
    showAmount: showAmount ?? this.showAmount,
  );

  Map<String, Object> toJson() => {
    'enabled': enabled,
    'hour': hour,
    'minute': minute,
    'weekday': weekday,
    'dayOfMonth': dayOfMonth,
    'showAmount': showAmount,
  };

  /// 저장값이 없거나 잘못됐으면 기본값을 쓴다.
  static GoalReminderSettings fromJsonString(String? raw) {
    if (raw == null || raw.isEmpty) return const GoalReminderSettings();
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      int clamp(Object? value, int fallback, int min, int max) =>
          value is int && value >= min && value <= max ? value : fallback;
      const defaults = GoalReminderSettings();
      return GoalReminderSettings(
        enabled: json['enabled'] == true,
        hour: clamp(json['hour'], defaults.hour, 0, 23),
        minute: clamp(json['minute'], defaults.minute, 0, 59),
        weekday: clamp(json['weekday'], defaults.weekday, DateTime.monday, DateTime.sunday),
        dayOfMonth: clamp(json['dayOfMonth'], defaults.dayOfMonth, 1, maxDayOfMonth),
        showAmount: json['showAmount'] == true,
      );
    } catch (_) {
      return const GoalReminderSettings();
    }
  }

  @override
  bool operator ==(Object other) =>
      other is GoalReminderSettings &&
      other.enabled == enabled &&
      other.hour == hour &&
      other.minute == minute &&
      other.weekday == weekday &&
      other.dayOfMonth == dayOfMonth &&
      other.showAmount == showAmount;

  @override
  int get hashCode => Object.hash(enabled, hour, minute, weekday, dayOfMonth, showAmount);
}

/// 알림 제목과 본문
@immutable
class GoalReminderContent {
  final String title;
  final String body;

  const GoalReminderContent(this.title, this.body);

  /// [amount]가 있으면 이번에 모을 수량을 넣는다.
  factory GoalReminderContent.of(GoalPlanCycle cycle, {String? amount}) {
    final copy = t.hodl_insights;
    final body =
        amount == null
            ? switch (cycle) {
              GoalPlanCycle.daily => copy.goal_reminder_body_daily,
              GoalPlanCycle.weekly => copy.goal_reminder_body_weekly,
              GoalPlanCycle.monthly => copy.goal_reminder_body_monthly,
            }
            : switch (cycle) {
              GoalPlanCycle.daily => copy.goal_reminder_body_daily_amount(amount: amount),
              GoalPlanCycle.weekly => copy.goal_reminder_body_weekly_amount(amount: amount),
              GoalPlanCycle.monthly => copy.goal_reminder_body_monthly_amount(amount: amount),
            };
    return GoalReminderContent(copy.goal_reminder_notification_title, body);
  }

  @override
  bool operator ==(Object other) => other is GoalReminderContent && other.title == title && other.body == body;

  @override
  int get hashCode => Object.hash(title, body);
}

/// 다음 알림 시각. [now] 이후 처음 오는 설정 시각.
abstract final class GoalReminderSchedule {
  static DateTime next(DateTime now, GoalReminderSettings settings, GoalPlanCycle cycle) {
    DateTime at(DateTime day) => DateTime(day.year, day.month, day.day, settings.hour, settings.minute);
    switch (cycle) {
      case GoalPlanCycle.daily:
        final today = at(now);
        return today.isAfter(now) ? today : at(DateTime(now.year, now.month, now.day + 1));
      case GoalPlanCycle.weekly:
        final shift = (settings.weekday - now.weekday) % 7;
        final candidate = at(DateTime(now.year, now.month, now.day + shift));
        return candidate.isAfter(now) ? candidate : at(DateTime(now.year, now.month, now.day + shift + 7));
      case GoalPlanCycle.monthly:
        final candidate = at(DateTime(now.year, now.month, settings.dayOfMonth));
        return candidate.isAfter(now) ? candidate : at(DateTime(now.year, now.month + 1, settings.dayOfMonth));
    }
  }
}

/// 기기 알림 예약. 테스트에서는 [instance]를 바꿔 끼운다.
/// 예약기가 OS에 이 모으기 알림 예약이 실제로 남아 있는지 물을 수 있을 때 구현한다.
/// 같은 내용이라 다시 예약하지 않으려는 컨트롤러가 앱 안의 기록이 아니라 OS의 실제 상태를 확인하는 데 쓴다.
/// 구현하지 않았거나 확인이 실패하면(null) 모호하므로 건너뛰지 않고 예약한다.
abstract interface class GoalReminderScheduleQuery {
  /// OS에 예약이 있으면 true, 없으면 false, 알 수 없으면 null
  Future<bool?> hasScheduled();
}

abstract class GoalReminderScheduler {
  static GoalReminderScheduler instance = LocalGoalReminderScheduler();

  /// 알림 권한이 있는지. 확인할 수 없으면 null
  Future<bool?> hasPermission();

  /// 권한을 요청한다. 이미 거절했으면 OS가 다시 묻지 않고 false를 돌려준다.
  Future<bool> requestPermission();

  /// 이전 예약을 지우고 다시 예약한다.
  Future<void> schedule(GoalReminderSettings settings, GoalPlanCycle cycle, GoalReminderContent content);

  Future<void> cancel();

  /// 기기 설정의 이 앱 알림 화면을 연다.
  Future<void> openSettings();

  /// 앱이 켜져 있는 동안 모으기 알림을 누르면 한 번씩 알린다.
  Stream<void> get taps;

  /// 모으기 알림을 눌러 앱이 처음 켜졌는지. 한 번만 true를 돌려준다.
  Future<bool> consumeLaunchTap();
}

/// flutter_local_notifications로 반복 알림을 예약한다.
/// Android는 정확한 알람 권한 없이 쓰도록 inexact 모드라 몇 분 늦게 올 수 있다.
class LocalGoalReminderScheduler implements GoalReminderScheduler, GoalReminderScheduleQuery {
  static const _notificationId = 7101;
  static const _channelId = 'goal_reminder';

  /// 알림을 눌렀을 때 모으기 알림인지 가려내는 표시
  static const payload = 'goal_reminder';

  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  final StreamController<void> _taps = StreamController<void>.broadcast();
  Future<void>? _ready;
  bool _launchTapConsumed = false;

  Future<void> _init() =>
      _ready ??= () async {
        tz_data.initializeTimeZones();
        try {
          final zone = await FlutterTimezone.getLocalTimezone();
          tz.setLocalLocation(tz.getLocation(zone.identifier));
        } catch (error) {
          // 시간대를 모르면 UTC 기준으로 예약돼 시각이 어긋난다. 로그만 남긴다.
          Logger.error('Failed to read the local time zone for goal reminders: $error');
        }
        await _plugin.initialize(
          settings: const InitializationSettings(
            android: AndroidInitializationSettings('ic_stat_goal_reminder'),
            iOS: DarwinInitializationSettings(
              requestAlertPermission: false,
              requestBadgePermission: false,
              requestSoundPermission: false,
            ),
          ),
          onDidReceiveNotificationResponse: (response) {
            if (response.payload == payload) _taps.add(null);
          },
        );
      }();

  @override
  Stream<void> get taps => _taps.stream;

  @override
  Future<bool> consumeLaunchTap() async {
    if (_launchTapConsumed) return false;
    _launchTapConsumed = true;
    await _init();
    final details = await _plugin.getNotificationAppLaunchDetails();
    return (details?.didNotificationLaunchApp ?? false) && details?.notificationResponse?.payload == payload;
  }

  @override
  Future<bool?> hasPermission() async {
    await _init();
    if (Platform.isAndroid) {
      return _plugin
          .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
          ?.areNotificationsEnabled();
    }
    if (Platform.isIOS) {
      final options =
          await _plugin.resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()?.checkPermissions();
      return options?.isEnabled;
    }
    return null;
  }

  @override
  Future<bool> requestPermission() async {
    await _init();
    if (Platform.isAndroid) {
      return await _plugin
              .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
              ?.requestNotificationsPermission() ??
          false;
    }
    if (Platform.isIOS) {
      return await _plugin
              .resolvePlatformSpecificImplementation<IOSFlutterLocalNotificationsPlugin>()
              ?.requestPermissions(alert: true, sound: true) ??
          false;
    }
    return false;
  }

  @override
  Future<void> schedule(GoalReminderSettings settings, GoalPlanCycle cycle, GoalReminderContent content) async {
    await _init();
    await _plugin.cancel(id: _notificationId);
    final next = GoalReminderSchedule.next(DateTime.now(), settings, cycle);
    await _plugin.zonedSchedule(
      id: _notificationId,
      title: content.title,
      body: content.body,
      payload: payload,
      scheduledDate: tz.TZDateTime(tz.local, next.year, next.month, next.day, next.hour, next.minute),
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          t.hodl_insights.goal_reminder_channel,
          channelDescription: t.hodl_insights.goal_reminder_channel_description,
        ),
        iOS: const DarwinNotificationDetails(),
      ),
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      matchDateTimeComponents: switch (cycle) {
        GoalPlanCycle.daily => DateTimeComponents.time,
        GoalPlanCycle.weekly => DateTimeComponents.dayOfWeekAndTime,
        GoalPlanCycle.monthly => DateTimeComponents.dayOfMonthAndTime,
      },
    );
  }

  @override
  Future<bool?> hasScheduled() async {
    try {
      await _init();
      final pending = await _plugin.pendingNotificationRequests();
      return pending.any((request) => request.id == _notificationId);
    } catch (error) {
      Logger.error('Failed to read pending goal reminder: $error');
      return null;
    }
  }

  @override
  Future<void> cancel() async {
    await _init();
    await _plugin.cancel(id: _notificationId);
  }

  /// 알림 설정 화면을 바로 여는 API(openAppNotificationSettings)는 flutter_local_notifications 22.3 부터라
  /// 이 버전에서는 앱 설정 화면을 연다. 사용자는 거기서 알림을 켠다.
  @override
  Future<void> openSettings() => app_settings.openAppSettings();
}

/// 목표 수량 화면의 모으기 알림 상태. 설정은 기기에 저장한다.
class GoalReminderController extends ChangeNotifier {
  final GoalReminderScheduler _scheduler;
  GoalReminderSettings _settings;

  /// 알림 권한. 아직 확인하지 않았으면 null
  bool? _permission;
  bool _busy = false;
  bool _disposed = false;

  /// 마지막으로 맞춘 내용. 같으면 다시 예약하지 않는다. 예약이 실패하면 비워 같은 요청을 다시 맞출 때 재시도한다.
  Object? _lastSync;

  /// 기기에 예약된 알림이 있을 수 있는지. 한 번도 켜지 않았으면 지울 것이 없으니 플러그인을 부르지 않는다.
  /// 앞 실행에서 지우지 못한 표시가 남았으면 꺼져 있어도 지운다.
  bool _mayHaveScheduled;

  /// 기기 예약(같은 알림 ID)을 다루는 모든 작업의 공통 줄. 컨트롤러가 여러 개이거나 이미 dispose됐어도
  /// 앞서 시작한 예약이 끝난 뒤에 나중 요청(특히 취소)이 적용되어, 늦게 끝난 옛 예약이 취소를 덮지 않는다.
  static Future<void> _osQueue = Future.value();

  /// OS에 마지막으로 예약한 (설정, 주기, 본문). 컨트롤러가 여러 개여도(앱 수준 갱신자·화면) 같은 내용을 다시 예약하지 않는다.
  /// 지우거나 예약이 실패하면 비운다.
  static Object? _appliedKey;

  static Future<void> _enqueue(Future<void> Function() job) {
    final run = _osQueue.then((_) => job());
    _osQueue = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  /// 앱 초기화 중이면 새 맞춤을 받지 않는다
  bool _resetting = false;

  /// 살아 있는 컨트롤러. 앱 초기화가 같은 줄에 태워 정리한다([resetForAppReset])
  static final Set<GoalReminderController> _live = {};

  GoalReminderController({GoalReminderScheduler? scheduler})
    : this._(scheduler ?? GoalReminderScheduler.instance, _loadSettings());

  GoalReminderController._(this._scheduler, this._settings)
    : _mayHaveScheduled = _settings.enabled || _cancelPending() {
    _live.add(this);
  }

  /// 테스트에서 앞 테스트가 정리하지 않은 컨트롤러가 초기화에 섞이지 않게 비운다.
  @visibleForTesting
  static void forgetLiveControllers() {
    _live.clear();
    _osQueue = Future.value();
    _appliedKey = null;
  }

  static bool _cancelPending() => _preferences?.getBool(SharedPrefKeys.kGoalReminderCancelPending) ?? false;

  /// '다음 실행에 다시 지움' 표시를 쓰거나 지운다. 저장소가 쓰기를 받아들였는지 돌려준다.
  static Future<bool> _setCancelPending(bool pending) async {
    final preferences = _preferences;
    if (preferences == null) return false;
    try {
      if (pending) return await preferences.setBoolAndConfirm(SharedPrefKeys.kGoalReminderCancelPending, true);
      await preferences.deleteSharedPrefsWithKey(SharedPrefKeys.kGoalReminderCancelPending);
      return true;
    } catch (error) {
      Logger.error('Failed to save the goal reminder cleanup mark: $error');
      return false;
    }
  }

  /// 앱 초기화(비밀번호 분실·이주 설치 정리)가 설정 키를 지우기 **전에** 부른다. 살아 있는 컨트롤러의 새 맞춤을 막고
  /// '다음 실행에 다시 지움' 표시를 먼저 남겨, 지우는 도중 앱이 꺼져도 다음 실행이 예약을 지운다.
  static Future<bool> beginAppReset() async {
    for (final controller in _live) {
      controller._resetting = true;
    }
    final saved = await _setCancelPending(true);
    if (!saved) Logger.error('The goal reminder cleanup mark was not saved before the app reset');
    return saved;
  }

  /// 앱 초기화에서 부른다. 진행 중인 예약이 끝난 뒤 마지막으로 기기 예약(알림)을 지우고, 지워진 저장값으로 설정을 다시 읽는다.
  /// 컨트롤러가 없으면 잠깐 하나 만들어 지운다. 지우지 못하면 표시가 남아 다음 실행에서 다시 지운다.
  static Future<void> resetForAppReset({GoalReminderScheduler? scheduler}) async {
    final live = _live.toList();
    if (live.isEmpty) {
      final controller = GoalReminderController(scheduler: scheduler);
      try {
        await controller._reset();
      } finally {
        controller.dispose();
      }
      return;
    }
    await Future.wait([for (final controller in live) controller._reset()]);
  }

  /// 목표가 없어졌을 때(지갑 삭제·목표 해제) 예약된 알림을 지운다. 남은 지갑 중 목표가 있는 지갑이 하나라도 있으면 두고,
  /// 없으면 계획이 없는 알림이 계속 오지 않게 지운다. 예약을 한 번도 켜지 않았으면 플러그인을 부르지 않는다.
  static Future<void> cancelIfNoGoal(Iterable<int> remainingWalletIds, {GoalReminderScheduler? scheduler}) async {
    final preferences = _preferences;
    if (preferences == null) return;
    if (remainingWalletIds.any((id) => (preferences.getWalletTargetSats(id) ?? 0) > 0)) return;
    if (!_loadSettings().enabled && !_cancelPending()) return;
    final controller = GoalReminderController(scheduler: scheduler);
    try {
      await controller._reset(turnOff: true);
    } finally {
      controller.dispose();
    }
  }

  /// 목표가 없어 예약을 지웠으니 설정도 꺼 둔다(열린 컨트롤러 포함). 그대로 두면 화면을 다시 열 때 목표 없는 알림이 다시 예약된다.
  /// 새 목표를 정한 뒤 사용자가 알림을 다시 켜야 한다. 시각·요일·수량 표시 같은 다른 설정은 그대로 둔다.
  static Future<void> _turnOffEverywhere({required bool cancelled}) async {
    final preferences = _preferences;
    if (preferences != null) {
      final off = _loadSettings().copyWith(enabled: false);
      try {
        final saved = await preferences.setStringAndConfirm(SharedPrefKeys.kGoalReminder, jsonEncode(off.toJson()));
        if (!saved) Logger.error('Failed to turn off goal reminder settings');
      } catch (error) {
        Logger.error('Failed to turn off goal reminder settings: $error');
      }
    }
    for (final controller in _live.toList()) {
      controller._settings = controller._settings.copyWith(enabled: false);
      controller._lastSync = null;
      if (cancelled) controller._mayHaveScheduled = false;
      controller._notify();
    }
  }

  /// 공통 줄에 태워: 진행 중인 예약이 끝나면 기기 예약을 모두 지우고, 지워진 저장값으로 설정을 다시 읽는다
  Future<void> _reset({bool turnOff = false}) {
    _resetting = true;
    return _enqueue(() async {
      final cancelled = await _cancelScheduled();
      if (turnOff) await _turnOffEverywhere(cancelled: cancelled);
      _settings = _loadSettings();
      _lastSync = null;
      _permission = null;
      _resetting = false;
      _notify();
    });
  }

  /// OS에 예약이 실제로 있는지. 예약기가 물을 수 없거나 확인이 실패하면 null(모호)
  Future<bool?> _osHasReservation() async {
    final scheduler = _scheduler;
    if (scheduler is! GoalReminderScheduleQuery) return null;
    try {
      return await (scheduler as GoalReminderScheduleQuery).hasScheduled();
    } catch (error) {
      Logger.error('Failed to check the goal reminder reservation: $error');
      return null;
    }
  }

  /// 기기 예약을 모두 지운다. 지우는 동안과 실패한 뒤에는 '다음 실행에 다시 지움' 표시를 남긴다.
  Future<bool> _cancelScheduled() async {
    _appliedKey = null;
    await _setCancelPending(true);
    try {
      await _scheduler.cancel();
    } catch (error) {
      Logger.error('Failed to cancel goal reminder: $error');
      return false;
    }
    _mayHaveScheduled = false;
    await _setCancelPending(false);
    return true;
  }

  /// 유효한 목표 범위가 사라졌을 때(목표 해제, 저장 범위를 목표 없는 지갑으로 변경, 지갑 삭제 등) 앱 수준 갱신자가 부른다.
  /// 이전 수량으로 예약된 알림을 지우고 설정도 꺼, 화면을 다시 열어도 목표 없는 알림을 다시 예약하지 않는다.
  /// 지울 것이 없으면(한 번도 켜지 않았고 취소 표식도 없으면) 플러그인을 부르지 않는다. 앞 실행에서 지우지 못해 남은
  /// 취소 표식도 이 길로 지운다.
  Future<void> cancelForNoGoal() async {
    if (_disposed || _resetting) return;
    if (!_settings.enabled && !_mayHaveScheduled && !_cancelPending()) return;
    await _reset(turnOff: true);
  }

  /// 저장된 설정을 다시 읽는다. 다른 곳(목표 수량 화면)에서 바꾼 설정을 앱 수준 갱신자가 따라가려고 쓴다.
  void reloadSettings() {
    if (_disposed || _resetting) return;
    final loaded = _loadSettings();
    if (loaded == _settings) return;
    _settings = loaded;
    if (loaded.enabled) _mayHaveScheduled = true;
    _notify();
  }

  static GoalReminderSettings _loadSettings() =>
      GoalReminderSettings.fromJsonString(_preferences?.getString(SharedPrefKeys.kGoalReminder));

  static SharedPrefsRepository? get _preferences {
    final preferences = SharedPrefsRepository();
    return preferences.isInitialized ? preferences : null;
  }

  GoalReminderSettings get settings => _settings;
  bool get isBusy => _busy;

  /// 켜 두었는데 기기 설정에서 알림을 끈 상태
  bool get permissionDenied => _permission == false;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> refreshPermission() async {
    if (!_settings.enabled) return;
    try {
      final permission = await _scheduler.hasPermission();
      if (permission != _permission) {
        _permission = permission;
        _notify();
      }
    } catch (error) {
      Logger.error('Failed to check goal reminder permission: $error');
    }
  }

  /// 켤 때 권한을 묻는다. 거절하면 꺼진 채로 두고 false를 돌려준다.
  Future<bool> setEnabled(bool enabled) async {
    if (_busy || enabled == _settings.enabled) return enabled == _settings.enabled;
    _busy = true;
    _notify();
    try {
      if (enabled) {
        final granted = await _scheduler.requestPermission();
        _permission = granted;
        if (!granted) return false;
      }
      _update(_settings.copyWith(enabled: enabled));
      return true;
    } catch (error) {
      Logger.error('Failed to change goal reminder: $error');
      return false;
    } finally {
      _busy = false;
      _notify();
    }
  }

  void update(GoalReminderSettings settings) => _update(settings.copyWith(enabled: _settings.enabled));

  void _update(GoalReminderSettings settings) {
    if (settings == _settings) return;
    _settings = settings;
    _notify();
    final preferences = _preferences;
    if (preferences == null) return;
    unawaited(
      preferences.setStringAndConfirm(SharedPrefKeys.kGoalReminder, jsonEncode(settings.toJson())).then((saved) {
        if (!saved) Logger.error('Failed to save goal reminder settings');
      }),
    );
  }

  /// 지금 설정과 계획으로 예약을 맞춘다. 꺼져 있으면 지운다.
  /// 같은 내용을 반복해 맞추는 호출(화면 다시 그리기 등)은 다시 예약하지 않는다. 다만 [verifyReservation]이면(앱 시작·재개)
  /// 같은 내용이어도 OS에 예약이 실제로 남아 있는지 확인하고, 없으면 다시 예약한다. 예약이 예외로 실패하면 적용한 것으로
  /// 남기지 않아 같은 요청을 다시 맞출 때 재시도한다.
  Future<void> sync(GoalPlanCycle cycle, GoalReminderContent content, {bool verifyReservation = false}) async {
    if (_resetting) return;
    final key = (_settings, cycle, content);
    if (key == _lastSync && !verifyReservation) return;
    _lastSync = key;
    if (!_settings.enabled && !_mayHaveScheduled) return;
    final settings = _settings;
    // 초기화 중이면 기다리던 것도 건너뛴다.
    await _enqueue(() async {
      // 초기화 중이거나 더 새 요청이 뒤에 있으면 건너뛴다(늦게 끝난 옛 예약이 최신 상태를 덮지 않게 마지막 요청만 적용).
      if (_resetting || _lastSync != key) return;
      try {
        if (settings.enabled) {
          _mayHaveScheduled = true;
          // 같은 내용을 이미 예약했어도 OS에 실제로 남아 있을 때만 건너뛴다. 확인이 안 되면(모호) 복구를 위해 예약한다.
          if (_appliedKey == key && await _osHasReservation() == true) return;
          _appliedKey = null;
          await _scheduler.schedule(settings, cycle, content);
          _appliedKey = key;
        } else {
          await _cancelScheduled();
        }
      } catch (error) {
        Logger.error('Failed to schedule goal reminder: $error');
        // 적용 완료로 남기지 않는다(더 새 요청이 이미 들어왔으면 그 요청의 기록을 건드리지 않는다)
        if (_lastSync == key) _lastSync = null;
      }
    });
  }

  void openSettings() => unawaited(
    _scheduler.openSettings().catchError((Object error) {
      Logger.error('Failed to open notification settings: $error');
    }),
  );

  @override
  void dispose() {
    _disposed = true;
    _live.remove(this);
    super.dispose();
  }
}
